import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../compressor/compressor_engine.dart'
    show compressorMaxInputBytes, compressorMaxPixels;
import '../converter/converter_engine.dart'
    show ConversionError, ConversionException, decodeCheckedRaster;
import '../resizer/resize_engine.dart' show resizeMaxEdge;

const passportDpi = 300;
const passportPixelsPerMeter = 11811;
const passportMaxCopies = 64;
const passportMaxOutputBytes = 32 * 1024 * 1024;
const passportMarginMm = 4.0;
const passportGapMm = 2.0;

enum PassportSheet {
  fourBySix(101.6, 152.4),
  a4(210, 297);

  const PassportSheet(this.widthMm, this.heightMm);
  final double widthMm, heightMm;
}

enum PassportError {
  invalidDimensions,
  invalidCopies,
  copiesDoNotFit,
  inputTooLarge,
  tooManyPixels,
  unsupportedFormat,
  unsupportedImage,
  corruptInput,
  outputVerificationFailed,
}

final class PassportException implements Exception {
  const PassportException(this.code, {this.capacity});
  final PassportError code;
  final int? capacity;

  @override
  String toString() => 'PassportException(${code.name})';
}

final class PassportOptions {
  const PassportOptions({
    required this.photoWidthMm,
    required this.photoHeightMm,
    this.sheet = PassportSheet.fourBySix,
    this.copies = 1,
  });

  final double photoWidthMm, photoHeightMm;
  final PassportSheet sheet;
  final int copies;
}

final class PassportTile {
  const PassportTile(this.x, this.y, this.width, this.height);
  final int x, y, width, height;
}

final class PassportPlan {
  const PassportPlan({
    required this.width,
    required this.height,
    required this.photoWidth,
    required this.photoHeight,
    required this.capacity,
    required this.placements,
    required this.sheet,
  });

  final int width, height, photoWidth, photoHeight, capacity;
  final List<PassportTile> placements;
  final PassportSheet sheet;

  int get copies => placements.length;
}

final class PassportResult {
  const PassportResult({
    required this.bytes,
    required this.plan,
    required this.sourceUpscaled,
    required this.colorProfileRemoved,
    required this.originalBytes,
  });

  final Uint8List bytes;
  final PassportPlan plan;
  final bool sourceUpscaled, colorProfileRemoved;
  final int originalBytes;

  int get outputBytes => bytes.lengthInBytes;
  int get dpi => passportDpi;
  int get pixelsPerMeter => passportPixelsPerMeter;
  int get width => plan.width;
  int get height => plan.height;
  int get photoWidth => plan.photoWidth;
  int get photoHeight => plan.photoHeight;
  String get mimeType => 'image/png';
  String get extension => 'png';
}

Never _fail(PassportError code, {int? capacity}) =>
    throw PassportException(code, capacity: capacity);

int _pixels(double mm) => (mm * passportDpi / 25.4).round();

/// Pixel-rounded at 300 DPI. Tile groups are centered; a short last row is
/// centered independently. The margins and gap are fixed, not filled or
/// stretched after layout, and all geometry is in output PNG pixels.
PassportPlan planPassportSheet(PassportOptions options) {
  bool valid(double value) => value.isFinite && value > 0;
  if (!valid(options.photoWidthMm) || !valid(options.photoHeightMm)) {
    _fail(PassportError.invalidDimensions);
  }
  if (options.copies < 1 || options.copies > passportMaxCopies) {
    _fail(PassportError.invalidCopies);
  }
  final width = _pixels(options.sheet.widthMm);
  final height = _pixels(options.sheet.heightMm);
  if (width > resizeMaxEdge ||
      height > resizeMaxEdge ||
      width * height > compressorMaxPixels) {
    _fail(PassportError.tooManyPixels);
  }
  if (options.photoWidthMm > options.sheet.widthMm ||
      options.photoHeightMm > options.sheet.heightMm) {
    _fail(PassportError.copiesDoNotFit, capacity: 0);
  }
  final photoWidth = _pixels(options.photoWidthMm);
  final photoHeight = _pixels(options.photoHeightMm);
  if (photoWidth < 1 || photoHeight < 1) {
    _fail(PassportError.invalidDimensions);
  }
  final margin = _pixels(passportMarginMm);
  final gap = _pixels(passportGapMm);
  final columns = (width - 2 * margin + gap) ~/ (photoWidth + gap);
  final rows = (height - 2 * margin + gap) ~/ (photoHeight + gap);
  final capacity = math.min(columns * rows, passportMaxCopies);
  if (options.copies > capacity) {
    _fail(PassportError.copiesDoNotFit, capacity: capacity);
  }
  final usedRows = (options.copies + columns - 1) ~/ columns;
  final groupHeight = photoHeight * usedRows + gap * (usedRows - 1);
  final top = (height - groupHeight) ~/ 2;
  final tiles = <PassportTile>[];
  for (var row = 0; row < usedRows; row++) {
    final inRow = math.min(columns, options.copies - row * columns);
    final rowWidth = photoWidth * inRow + gap * (inRow - 1);
    final left = (width - rowWidth) ~/ 2;
    final y = top + row * (photoHeight + gap);
    for (var col = 0; col < inRow; col++) {
      tiles.add(
        PassportTile(
          left + col * (photoWidth + gap),
          y,
          photoWidth,
          photoHeight,
        ),
      );
    }
  }
  return PassportPlan(
    width: width,
    height: height,
    photoWidth: photoWidth,
    photoHeight: photoHeight,
    capacity: capacity,
    placements: List.unmodifiable(tiles),
    sheet: options.sheet,
  );
}

PassportError _codec(ConversionError code) => switch (code) {
  ConversionError.inputTooLarge => PassportError.inputTooLarge,
  ConversionError.tooManyPixels => PassportError.tooManyPixels,
  ConversionError.unsupportedFormat => PassportError.unsupportedFormat,
  ConversionError.unsupportedImage => PassportError.unsupportedImage,
  ConversionError.corruptInput => PassportError.corruptInput,
  _ => PassportError.outputVerificationFailed,
};

({img.Image photo, bool upscaled}) _centerPhoto(
  img.Image input,
  int width,
  int height,
) {
  final cropWidth = math.min(
    input.width.toDouble(),
    input.height * width / height,
  );
  final cropHeight = math.min(
    input.height.toDouble(),
    input.width * height / width,
  );
  final offsetX = (input.width - cropWidth) / 2;
  final offsetY = (input.height - cropHeight) / 2;
  final xs = Int32List(width);
  final fx = Float64List(width);
  // Sample continuous, centered crop bounds at destination pixel centers.
  // This avoids an extra quantized crop, stretch, or full-size crop buffer.
  for (var x = 0; x < width; x++) {
    final px = (offsetX + (x + .5) * cropWidth / width - .5).clamp(
      0.0,
      input.width - 1.0,
    );
    xs[x] = px.floor();
    fx[x] = px - xs[x];
  }
  final photo = img.Image(width: width, height: height, numChannels: 3);
  final gray = input.numChannels == 1 && !input.hasPalette;
  final alpha = input.hasAlpha;
  final tl = input.getPixel(0, 0);
  final tr = input.getPixel(0, 0);
  final bl = input.getPixel(0, 0);
  final br = input.getPixel(0, 0);
  for (var y = 0; y < height; y++) {
    final py = (offsetY + (y + .5) * cropHeight / height - .5).clamp(
      0.0,
      input.height - 1.0,
    );
    final y0 = py.floor();
    final y1 = math.min(y0 + 1, input.height - 1);
    final fy = py - y0;
    for (var x = 0; x < width; x++) {
      final x0 = xs[x];
      final x1 = math.min(x0 + 1, input.width - 1);
      input
        ..getPixel(x0, y0, tl)
        ..getPixel(x1, y0, tr)
        ..getPixel(x0, y1, bl)
        ..getPixel(x1, y1, br);
      // Interpolate pixels already composited over white, so invisible RGB
      // cannot leave a fringe. Photo sheet output is opaque by design.
      final a0 = (1 - fx[x]) * (1 - fy) * (alpha ? tl.aNormalized : 1);
      final a1 = fx[x] * (1 - fy) * (alpha ? tr.aNormalized : 1);
      final a2 = (1 - fx[x]) * fy * (alpha ? bl.aNormalized : 1);
      final a3 = fx[x] * fy * (alpha ? br.aNormalized : 1);
      final white = 1 - a0 - a1 - a2 - a3;
      int blended(num p0, num p1, num p2, num p3) =>
          ((p0 * a0 + p1 * a1 + p2 * a2 + p3 * a3 + white) * 255).round().clamp(
            0,
            255,
          );
      final r = blended(
        tl.rNormalized,
        tr.rNormalized,
        bl.rNormalized,
        br.rNormalized,
      );
      photo.setPixelRgb(
        x,
        y,
        r,
        gray
            ? r
            : blended(
                tl.gNormalized,
                tr.gNormalized,
                bl.gNormalized,
                br.gNormalized,
              ),
        gray
            ? r
            : blended(
                tl.bNormalized,
                tr.bNormalized,
                bl.bNormalized,
                br.bNormalized,
              ),
      );
    }
  }
  return (
    photo: photo,
    upscaled: width > cropWidth + 1e-9 || height > cropHeight + 1e-9,
  );
}

({Uint8List bytes, bool upscaled, bool profile}) _encode(
  Uint8List input,
  PassportPlan plan,
) {
  final decoded = decodeCheckedRaster(input);
  final normalized = _centerPhoto(
    decoded.image,
    plan.photoWidth,
    plan.photoHeight,
  );
  final page = img.Image(width: plan.width, height: plan.height, numChannels: 3)
    ..clear(img.ColorRgb8(255, 255, 255));
  final target = page.toUint8List();
  final tile = normalized.photo.toUint8List();
  // Reuse a single flattened RGB tile and copy its rows, not its per-pixel
  // objects, to each placement. This handles large A4 sheets efficiently.
  final pageStride = page.data!.rowStride;
  final tileStride = normalized.photo.data!.rowStride;
  final rowBytes = plan.photoWidth * 3;
  for (final spot in plan.placements) {
    for (var row = 0; row < spot.height; row++) {
      final start = (spot.y + row) * pageStride + spot.x * 3;
      target.setRange(start, start + rowBytes, tile, row * tileStride);
    }
  }
  final encoded = img.PngEncoder(
    level: 6,
    pixelDimensions: const img.PngPhysicalPixelDimensions(
      xPxPerUnit: passportPixelsPerMeter,
      yPxPerUnit: passportPixelsPerMeter,
      unitSpecifier: img.PngPhysicalPixelDimensions.unitMeter,
    ),
  ).encode(page, singleFrame: true);
  return (
    bytes: encoded,
    upscaled: normalized.upscaled,
    profile: decoded.hasProfile,
  );
}

void _verify(Uint8List encoded, PassportPlan plan) {
  if (encoded.isEmpty || encoded.lengthInBytes > passportMaxOutputBytes) {
    _fail(PassportError.outputVerificationFailed);
  }
  final decoder = img.PngDecoder(maxPixels: compressorMaxPixels);
  final info = decoder.startDecode(encoded);
  if (info is! img.PngInfo ||
      info.width != plan.width ||
      info.height != plan.height) {
    _fail(PassportError.outputVerificationFailed);
  }
  final density = info.pixelDimensions;
  if (density == null ||
      density.xPxPerUnit != passportPixelsPerMeter ||
      density.yPxPerUnit != passportPixelsPerMeter ||
      density.unitSpecifier != img.PngPhysicalPixelDimensions.unitMeter) {
    _fail(PassportError.outputVerificationFailed);
  }
  final raster = decoder.decodeFrame(0);
  if (raster == null ||
      raster.width != plan.width ||
      raster.height != plan.height ||
      raster.hasAlpha ||
      raster.numFrames != 1) {
    _fail(PassportError.outputVerificationFailed);
  }
}

/// Worker-only. Generates a verified lossless PNG sheet with approximate 300
/// DPI physical metadata. It does not infer country rules or guarantee
/// acceptance. Page setup must use actual size/100% and the selected paper.
PassportResult renderPassportSheet(Uint8List source, PassportOptions options) {
  final plan = planPassportSheet(options);
  if (source.lengthInBytes > compressorMaxInputBytes) {
    _fail(PassportError.inputTooLarge);
  }
  try {
    final made = _encode(source, plan);
    _verify(made.bytes, plan);
    return PassportResult(
      bytes: made.bytes,
      plan: plan,
      sourceUpscaled: made.upscaled,
      colorProfileRemoved: made.profile,
      originalBytes: source.lengthInBytes,
    );
  } on ConversionException catch (error) {
    _fail(_codec(error.code));
  } on img.ImageException {
    _fail(PassportError.outputVerificationFailed);
  } on RangeError {
    _fail(PassportError.outputVerificationFailed);
  }
}
