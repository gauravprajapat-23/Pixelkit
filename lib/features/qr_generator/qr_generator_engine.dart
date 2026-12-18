import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:qr_gen/qr_encoder.dart' as qr;

const qrMaxPayloadBytes = 1024;
const qrMinSizePx = 128;
const qrMaxSizePx = 2048;
const qrQuietZoneModules = 4;
const qrMinModulePx = 2;

enum QrGeneratorError {
  blank,
  invalidSize,
  tooLong,
  unsupportedText,
  outputVerificationFailed,
}

final class QrGeneratorException implements Exception {
  const QrGeneratorException(this.code, {this.minimumSizePx});

  final QrGeneratorError code;

  /// Set if the chosen size is generally valid but is too small to render
  /// this symbol with the minimum readable integer module width.
  final int? minimumSizePx;

  @override
  String toString() => 'QrGeneratorException(${code.name})';
}

final class QrGeneratorOptions {
  const QrGeneratorOptions({this.sizePx = 512});

  final int sizePx;
}

final class QrGeneratorResult {
  const QrGeneratorResult({
    required this.bytes,
    required this.width,
    required this.height,
    required this.version,
    required this.moduleCount,
    required this.modulePixels,
    required this.quietZonePixels,
    required this.payloadBytes,
  });

  final Uint8List bytes;
  final int width, height, version, moduleCount, modulePixels, payloadBytes;

  /// Minimum quiet border, in whole output pixels. Opposite edges can be
  /// one pixel wider when the spare space is odd.
  final int quietZonePixels;

  int get sizePx => width;
  int get outputBytes => bytes.lengthInBytes;
  String get mimeType => 'image/png';
  String get extension => 'png';
}

Never _fail(QrGeneratorError code, {int? minimumSizePx}) =>
    throw QrGeneratorException(code, minimumSizePx: minimumSizePx);

List<int> _payload(String input) {
  if (input.length > qrMaxPayloadBytes) _fail(QrGeneratorError.tooLong);
  if (input.trim().isEmpty) _fail(QrGeneratorError.blank);
  // Dart's UTF-8 encoder can substitute an unpaired surrogate. Reject
  // malformed UTF-16 instead of making a code that scans to something else.
  for (var i = 0; i < input.length; i++) {
    final unit = input.codeUnitAt(i);
    if (unit >= 0xd800 && unit <= 0xdbff) {
      if (++i >= input.length) _fail(QrGeneratorError.unsupportedText);
      final low = input.codeUnitAt(i);
      if (low < 0xdc00 || low > 0xdfff) {
        _fail(QrGeneratorError.unsupportedText);
      }
    } else if ((unit >= 0xdc00 && unit <= 0xdfff) ||
        (unit < 0x20 && unit != 0x09 && unit != 0x0a && unit != 0x0d) ||
        unit == 0x7f) {
      _fail(QrGeneratorError.unsupportedText);
    }
  }
  final bytes = utf8.encode(input);
  if (bytes.length > qrMaxPayloadBytes) _fail(QrGeneratorError.tooLong);
  return bytes;
}

Uint8List _render(qr.QrMatrix symbol, int side, int scale, int border) {
  // One monochrome byte per pixel, filled by contiguous dark runs. The result
  // uses whole modules, no anti-aliasing, no clipping and no alpha.
  final canvas = img.Image(width: side, height: side, numChannels: 1);
  final pixels = canvas.toUint8List()..fillRange(0, side * side, 255);
  for (var r = 0; r < symbol.size; r++) {
    var c = 0;
    while (c < symbol.size) {
      if (!symbol.isDark(r, c)) {
        c++;
        continue;
      }
      final start = c;
      while (c < symbol.size && symbol.isDark(r, c)) {
        c++;
      }
      final x = border + start * scale;
      final width = (c - start) * scale;
      final y = border + r * scale;
      for (var dy = 0; dy < scale; dy++) {
        final off = (y + dy) * side + x;
        pixels.fillRange(off, off + width, 0);
      }
    }
  }
  return img.encodePng(canvas, level: 6, singleFrame: true);
}

void _verify(
  Uint8List png,
  qr.QrMatrix symbol,
  int side,
  int scale,
  int border,
) {
  final opened = img.PngDecoder(maxPixels: qrMaxSizePx * qrMaxSizePx)
      .decode(png);
  if (opened == null ||
      opened.width != side ||
      opened.height != side ||
      opened.numChannels != 1 ||
      opened.numFrames != 1 ||
      border < qrQuietZoneModules * scale) {
    _fail(QrGeneratorError.outputVerificationFailed);
  }
  final raster = opened.toUint8List();
  final end = border + symbol.size * scale;
  // Verify every decoded pixel, including all edges and module boundaries.
  for (var y = 0; y < side; y++) {
    final offset = y * side;
    if (y < border || y >= end) {
      for (var x = 0; x < side; x++) {
        if (raster[offset + x] != 255) {
          _fail(QrGeneratorError.outputVerificationFailed);
        }
      }
      continue;
    }
    final row = (y - border) ~/ scale;
    for (var x = 0; x < border; x++) {
      if (raster[offset + x] != 255) {
        _fail(QrGeneratorError.outputVerificationFailed);
      }
    }
    for (var c = 0; c < symbol.size; c++) {
      final expected = symbol.isDark(row, c) ? 0 : 255;
      final start = offset + border + c * scale;
      for (var i = start; i < start + scale; i++) {
        if (raster[i] != expected) {
          _fail(QrGeneratorError.outputVerificationFailed);
        }
      }
    }
    for (var x = end; x < side; x++) {
      if (raster[offset + x] != 255) {
        _fail(QrGeneratorError.outputVerificationFailed);
      }
    }
  }
}

/// Worker-only, offline. Text is encoded exactly as entered with a UTF-8 ECI
/// designator, including valid Unicode and intentional whitespace. URLs are
/// treated solely as text and are not opened, fetched, or stored.
QrGeneratorResult generateQrCode(String input, QrGeneratorOptions options) {
  final side = options.sizePx;
  if (side < qrMinSizePx || side > qrMaxSizePx) {
    _fail(QrGeneratorError.invalidSize);
  }
  final data = _payload(input);
  final qr.QrMatrix matrix;
  try {
    matrix = qr.QrEncoder.encodeSegments([
      qr.QrSegment.eci(26),
      qr.QrSegment.bytes(data),
    ], ecLevel: qr.QrEcLevel.medium);
  } on qr.QrDataTooLongException {
    _fail(QrGeneratorError.tooLong);
  } on Exception {
    _fail(QrGeneratorError.outputVerificationFailed);
  } on RangeError {
    _fail(QrGeneratorError.outputVerificationFailed);
  }
  final sideWithQuietZone = matrix.size + qrQuietZoneModules * 2;
  final modulePx = side ~/ sideWithQuietZone;
  if (modulePx < qrMinModulePx) {
    _fail(
      QrGeneratorError.invalidSize,
      minimumSizePx: sideWithQuietZone * qrMinModulePx,
    );
  }
  final border = (side - matrix.size * modulePx) ~/ 2;
  final Uint8List output;
  try {
    output = _render(matrix, side, modulePx, border);
    _verify(output, matrix, side, modulePx, border);
  } on Exception {
    _fail(QrGeneratorError.outputVerificationFailed);
  } on RangeError {
    _fail(QrGeneratorError.outputVerificationFailed);
  }
  return QrGeneratorResult(
    bytes: output,
    width: side,
    height: side,
    version: matrix.version,
    moduleCount: matrix.size,
    modulePixels: modulePx,
    quietZonePixels: border,
    payloadBytes: data.length,
  );
}

QrGeneratorResult generateQrPng(String data, {required int sizePx}) =>
    generateQrCode(data, QrGeneratorOptions(sizePx: sizePx));
