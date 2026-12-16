import 'dart:typed_data';

import 'package:image/image.dart' as img;

enum CompressionFormat {
  jpeg('image/jpeg', 'jpg'),
  png('image/png', 'png'),
  webp('image/webp', 'webp');

  const CompressionFormat(this.mimeType, this.extension);
  final String mimeType, extension;
}

enum CompressionError {
  invalidOptions,
  inputTooLarge,
  tooManyPixels,
  unsupportedFormat,
  unsupportedImage,
  corruptInput,
  outputVerificationFailed,
}

final class CompressionException implements Exception {
  const CompressionException(this.code);
  final CompressionError code;
  @override
  String toString() => 'CompressionException(${code.name})';
}

final class CompressionOptions {
  const CompressionOptions({this.quality = 80, this.targetBytes});

  /// Upper quality for lossy formats; PNG stays lossless.
  final int quality;
  final int? targetBytes;
}

final class CompressionResult {
  const CompressionResult({
    required this.bytes,
    required this.originalBytes,
    required this.width,
    required this.height,
    required this.format,
    required this.qualityUsed,
    required this.targetMet,
    required this.colorProfileRemoved,
  });

  final Uint8List bytes;
  final int originalBytes, width, height;
  final CompressionFormat format;
  final int? qualityUsed;
  final bool? targetMet;
  final bool colorProfileRemoved;

  int get outputBytes => bytes.lengthInBytes;
  String get extension => format.extension;
  String get mimeType => format.mimeType;
}

const compressorMaxInputBytes = 32 * 1024 * 1024;
const compressorMaxPixels = 12 * 1024 * 1024;
const _maxEdge = 8192;

Never _fail(CompressionError code) => throw CompressionException(code);

String _four(Uint8List data, int offset) =>
    String.fromCharCodes(Uint8List.sublistView(data, offset, offset + 4));

CompressionFormat _sniff(Uint8List data) {
  if (data.length >= 2 && data[0] == 255 && data[1] == 216) {
    return CompressionFormat.jpeg;
  }
  if (data.length >= 8 &&
      ByteData.sublistView(data).getUint64(0) == 0x89504e470d0a1a0a) {
    return CompressionFormat.png;
  }
  if (data.length >= 12 &&
      _four(data, 0) == 'RIFF' &&
      _four(data, 8) == 'WEBP') {
    return CompressionFormat.webp;
  }
  _fail(CompressionError.unsupportedFormat);
}

void _checkDimensions(int width, int height) {
  if (width <= 0 || height <= 0) _fail(CompressionError.corruptInput);
  if (width > _maxEdge ||
      height > _maxEdge ||
      width * height > compressorMaxPixels) {
    _fail(CompressionError.tooManyPixels);
  }
}

// Prevent unsupported modes from silently losing frames, color or orientation.
bool _inspect(Uint8List data, CompressionFormat format) {
  final view = ByteData.sublistView(data);
  var profile = false;
  if (format == CompressionFormat.jpeg) {
    if (data.length < 4 || view.getUint16(data.length - 2) != 0xffd9) {
      _fail(CompressionError.corruptInput);
    }
    return false;
  }
  if (format == CompressionFormat.png) {
    if (data.length < 33 ||
        view.getUint32(8) != 13 ||
        _four(data, 12) != 'IHDR') {
      _fail(CompressionError.corruptInput);
    }
    _checkDimensions(view.getUint32(16), view.getUint32(20));
    if (data[24] > 8) _fail(CompressionError.unsupportedImage);
    var offset = 8;
    var pixels = false;
    for (var count = 0; offset <= data.length - 12 && count < 8192; count++) {
      final size = view.getUint32(offset);
      if (size > data.length - offset - 12) break;
      final type = _four(data, offset + 4);
      if (const {'acTL', 'fcTL', 'fdAT', 'eXIf'}.contains(type)) {
        _fail(CompressionError.unsupportedImage);
      }
      if (const {'cICP', 'iCCP', 'gAMA', 'cHRM'}.contains(type)) profile = true;
      if (type == 'IDAT') pixels = true;
      offset += 12 + size;
      if (type == 'IEND') {
        if (!pixels || size != 0 || offset != data.length) break;
        return profile;
      }
    }
    _fail(CompressionError.corruptInput);
  }
  if (view.getUint32(4, Endian.little) != data.length - 8) {
    _fail(CompressionError.corruptInput);
  }
  var offset = 12;
  var pixels = false;
  for (var count = 0; offset <= data.length - 8 && count < 8192; count++) {
    final type = _four(data, offset);
    final size = view.getUint32(offset + 4, Endian.little);
    final padded = size + (size & 1);
    if (padded > data.length - offset - 8) break;
    if (type == 'ANIM' ||
        type == 'ANMF' ||
        (type == 'VP8X' && size > 0 && (data[offset + 8] & 2) != 0)) {
      _fail(CompressionError.unsupportedImage);
    }
    if (type == 'ICCP') profile = true;
    if (type == 'VP8 ' || type == 'VP8L') {
      if (pixels) _fail(CompressionError.corruptInput);
      pixels = true;
    }
    offset += 8 + padded;
  }
  if (!pixels || offset != data.length) _fail(CompressionError.corruptInput);
  return profile;
}

img.Image _decode(Uint8List data, CompressionFormat format) {
  final decoder = switch (format) {
    CompressionFormat.jpeg => img.JpegDecoder(maxPixels: compressorMaxPixels),
    CompressionFormat.png => img.PngDecoder(maxPixels: compressorMaxPixels),
    CompressionFormat.webp =>
      img.WebPDecoder()..maxPixels = compressorMaxPixels,
  };
  try {
    final info = decoder.startDecode(data);
    if (info == null) _fail(CompressionError.corruptInput);
    _checkDimensions(info.width, info.height);
    final result = decoder.decodeFrame(0);
    if (result == null) _fail(CompressionError.corruptInput);
    _checkDimensions(result.width, result.height);
    return result;
  } on img.ImageException {
    _fail(CompressionError.corruptInput);
  } on RangeError {
    _fail(CompressionError.corruptInput);
  }
}

/// Synchronous offline codec. Run in a worker isolate, never on the UI isolate.
CompressionResult compressImage(Uint8List input, CompressionOptions options) {
  final target = options.targetBytes;
  if (options.quality < 1 ||
      options.quality > 100 ||
      (target != null && target < 1)) {
    _fail(CompressionError.invalidOptions);
  }
  if (input.length > compressorMaxInputBytes) {
    _fail(CompressionError.inputTooLarge);
  }
  final format = _sniff(input);
  final declaredProfile = _inspect(input, format);
  var raster = _decode(input, format);
  final orientation = raster.exif.imageIfd.orientation;
  // The JPEG decoder already applies and removes orientation.
  if (format != CompressionFormat.jpeg &&
      orientation != null &&
      orientation >= 2 &&
      orientation <= 8) {
    raster = img.bakeOrientation(raster);
  }
  final profile = declaredProfile || raster.iccProfile != null;
  raster
    ..exif = img.ExifData()
    ..iccProfile = null
    ..textData = null;
  Uint8List encode(int q) => switch (format) {
    CompressionFormat.jpeg => img.encodeJpg(raster, quality: q),
    CompressionFormat.png => img.encodePng(raster, level: 6, singleFrame: true),
    CompressionFormat.webp => img.encodeWebP(
      raster,
      lossless: false,
      quality: q,
      method: 0,
      alphaQuality: 100,
      singleFrame: true,
    ),
  };
  late Uint8List output;
  int? quality = format == CompressionFormat.png ? null : options.quality;
  try {
    output = encode(options.quality);
    if (quality != null && target != null && output.length > target) {
      final trials = <int>{options.quality * 3 ~/ 4, options.quality ~/ 2, 1}
        ..removeWhere((q) => q < 1 || q >= options.quality);
      for (final q in trials) {
        final candidate = encode(q);
        final fits = candidate.length <= target;
        if (fits || candidate.length < output.length) {
          output = candidate;
          quality = q;
        }
        if (fits) break;
      }
    }
    if (_sniff(output) != format) {
      _fail(CompressionError.outputVerificationFailed);
    }
    _inspect(output, format);
    final reopened = _decode(output, format);
    if (reopened.width != raster.width || reopened.height != raster.height) {
      _fail(CompressionError.outputVerificationFailed);
    }
  } on Exception {
    _fail(CompressionError.outputVerificationFailed);
  } on RangeError {
    _fail(CompressionError.outputVerificationFailed);
  }
  return CompressionResult(
    bytes: output,
    originalBytes: input.length,
    width: raster.width,
    height: raster.height,
    format: format,
    qualityUsed: quality,
    targetMet: target == null ? null : output.length <= target,
    colorProfileRemoved: profile,
  );
}
