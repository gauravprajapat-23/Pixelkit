import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../compressor/compressor_engine.dart' show CompressionFormat;
import '../converter/converter_engine.dart'
    show
        ConversionError,
        ConversionException,
        ConversionOptions,
        decodeCheckedRaster,
        transformCheckedRaster;

enum WatermarkPosition {
  topLeft,
  topCenter,
  topRight,
  centerLeft,
  center,
  centerRight,
  bottomLeft,
  bottomCenter,
  bottomRight,
}

enum WatermarkError {
  invalidOptions,
  invalidPreviewBounds,
  invalidOverlay,
  overlayTooLarge,
  invisibleOverlay,
  inputTooLarge,
  tooManyPixels,
  unsupportedFormat,
  unsupportedImage,
  corruptInput,
  outputVerificationFailed,
}

final class WatermarkException implements Exception {
  const WatermarkException(this.code, {this.overlay = false});

  final WatermarkError code;
  final bool overlay;

  @override
  String toString() =>
      'WatermarkException(${code.name}${overlay ? ', overlay' : ''})';
}

final class WatermarkOptions {
  const WatermarkOptions({
    this.position = WatermarkPosition.bottomRight,
    this.opacity = 0.75,
    this.widthFraction = 0.3,
    this.marginFraction = 0.05,
    this.quality = 92,
  });

  final WatermarkPosition position;

  /// Opacity applied to the overlay's existing alpha, greater than 0 to 1.
  final double opacity;

  /// Desired width relative to source width, from .02 to 1. It will be reduced
  /// to keep the whole overlay within the available area and preserve aspect.
  final double widthFraction;

  /// Insets relative to the shorter source side, from 0 to .25.
  final double marginFraction;

  /// JPEG/WebP encoding quality. PNG and previews are lossless.
  final int quality;
}

typedef WatermarkPlacement = ({int x, int y, int width, int height});

final class WatermarkResult {
  const WatermarkResult({
    required this.bytes,
    required this.width,
    required this.height,
    required this.sourceWidth,
    required this.sourceHeight,
    required this.placement,
    required this.format,
    required this.originalBytes,
    required this.colorProfileRemoved,
  });

  final Uint8List bytes;
  final int width, height, sourceWidth, sourceHeight, originalBytes;
  final WatermarkPlacement placement;
  final CompressionFormat format;
  final bool colorProfileRemoved;

  /// All overlay coordinates refer to the original orientation-correct size,
  /// including when [width]/[height] describe a thumbnail.
  int get overlayX => placement.x;
  int get overlayY => placement.y;
  int get overlayWidth => placement.width;
  int get overlayHeight => placement.height;
  String get mimeType => format.mimeType;
  String get extension => format.extension;
  int get outputBytes => bytes.lengthInBytes;
}

const watermarkMaxOverlayBytes = 12 * 1024 * 1024;
const watermarkMaxOverlayPixels = 4 * 1024 * 1024;

Never _fail(WatermarkError code, {bool overlay = false}) =>
    throw WatermarkException(code, overlay: overlay);

void _validateOptions(WatermarkOptions options) {
  bool inRange(double value, double low, double high) =>
      value.isFinite && value >= low && value <= high;
  if (!inRange(options.opacity, 0, 1) ||
      options.opacity == 0 ||
      !inRange(options.widthFraction, .02, 1) ||
      !inRange(options.marginFraction, 0, .25) ||
      options.quality < 1 ||
      options.quality > 100) {
    _fail(WatermarkError.invalidOptions);
  }
}

WatermarkPlacement _place(
  img.Image image,
  img.Image overlay,
  WatermarkOptions options,
) {
  final shortSide = math.min(image.width, image.height);
  final inset = math.min(
    (shortSide * options.marginFraction).round(),
    (shortSide - 1) ~/ 2,
  );
  final availableWidth = image.width - 2 * inset;
  final availableHeight = image.height - 2 * inset;
  int scale(int side, int target, int edge) =>
      math.max(1, (side * target * 2 + edge) ~/ (2 * edge));
  var width = (image.width * options.widthFraction).round().clamp(
    1,
    availableWidth,
  );
  var height = scale(overlay.height, width, overlay.width);
  if (height > availableHeight) {
    height = availableHeight;
    width = scale(
      overlay.width,
      height,
      overlay.height,
    ).clamp(1, availableWidth);
  }
  final row = options.position.index ~/ 3;
  final column = options.position.index % 3;
  return (
    x: inset + (availableWidth - width) * column ~/ 2,
    y: inset + (availableHeight - height) * row ~/ 2,
    width: width,
    height: height,
  );
}

img.Image _composite(
  img.Image source,
  img.Image overlay,
  WatermarkPlacement box,
  double opacity,
) {
  final channels = source.hasAlpha ? 4 : 3;
  final image =
      source.hasPalette ||
          source.format != img.Format.uint8 ||
          source.numChannels != channels
      ? source.convert(
          format: img.Format.uint8,
          numChannels: channels,
          noAnimation: true,
        )
      : source;
  final xIndices = Int32List(box.width);
  final xFractions = Float64List(box.width);
  for (var x = 0; x < box.width; x++) {
    final ux = ((x + .5) * overlay.width / box.width - .5).clamp(
      0.0,
      overlay.width - 1.0,
    );
    xIndices[x] = ux.floor();
    xFractions[x] = ux - xIndices[x];
  }
  final tl = overlay.getPixel(0, 0);
  final tr = overlay.getPixel(0, 0);
  final bl = overlay.getPixel(0, 0);
  final br = overlay.getPixel(0, 0);
  final under = image.getPixel(0, 0);
  final gray = !overlay.hasPalette && overlay.numChannels == 1;
  var sampledVisible = false;
  for (var y = 0; y < box.height; y++) {
    final uy = ((y + .5) * overlay.height / box.height - .5).clamp(
      0.0,
      overlay.height - 1.0,
    );
    final y0 = uy.floor();
    final y1 = math.min(y0 + 1, overlay.height - 1);
    final fy = uy - y0;
    final targetY = y + box.y;
    for (var x = 0; x < box.width; x++) {
      final x0 = xIndices[x];
      final x1 = math.min(x0 + 1, overlay.width - 1);
      final fx = xFractions[x];
      overlay
        ..getPixel(x0, y0, tl)
        ..getPixel(x1, y0, tr)
        ..getPixel(x0, y1, bl)
        ..getPixel(x1, y1, br);
      // Weight color by interpolated alpha so invisible RGB cannot tint
      // nearby visible pixels when an overlay is scaled.
      final a0 = tl.aNormalized * (1 - fx) * (1 - fy) * opacity;
      final a1 = tr.aNormalized * fx * (1 - fy) * opacity;
      final a2 = bl.aNormalized * (1 - fx) * fy * opacity;
      final a3 = br.aNormalized * fx * fy * opacity;
      final upperAlpha = a0 + a1 + a2 + a3;
      if (upperAlpha == 0) continue;
      sampledVisible = true;
      final targetX = x + box.x;
      image.getPixel(targetX, targetY, under);
      final keepAlpha =
          (source.hasAlpha ? under.aNormalized : 1) * (1 - upperAlpha);
      final finalAlpha = upperAlpha + keepAlpha;
      int mix(num p0, num p1, num p2, num p3, num below) =>
          ((p0 * a0 + p1 * a1 + p2 * a2 + p3 * a3 + below * keepAlpha) *
                  255 /
                  finalAlpha)
              .round()
              .clamp(0, 255);
      image.setPixelRgba(
        targetX,
        targetY,
        mix(
          tl.rNormalized,
          tr.rNormalized,
          bl.rNormalized,
          br.rNormalized,
          under.rNormalized,
        ),
        mix(
          gray ? tl.rNormalized : tl.gNormalized,
          gray ? tr.rNormalized : tr.gNormalized,
          gray ? bl.rNormalized : bl.gNormalized,
          gray ? br.rNormalized : br.gNormalized,
          under.gNormalized,
        ),
        mix(
          gray ? tl.rNormalized : tl.bNormalized,
          gray ? tr.rNormalized : tr.bNormalized,
          gray ? bl.rNormalized : bl.bNormalized,
          gray ? br.rNormalized : br.bNormalized,
          under.bNormalized,
        ),
        (finalAlpha * 255).round().clamp(0, 255),
      );
    }
  }
  if (!sampledVisible) _fail(WatermarkError.invisibleOverlay, overlay: true);
  return image;
}

WatermarkError _codecFailure(ConversionError code) => switch (code) {
  ConversionError.invalidOptions => WatermarkError.invalidOptions,
  ConversionError.inputTooLarge => WatermarkError.inputTooLarge,
  ConversionError.tooManyPixels => WatermarkError.tooManyPixels,
  ConversionError.unsupportedFormat => WatermarkError.unsupportedFormat,
  ConversionError.unsupportedImage => WatermarkError.unsupportedImage,
  ConversionError.corruptInput => WatermarkError.corruptInput,
  ConversionError.matteRequired || ConversionError.outputVerificationFailed =>
    WatermarkError.outputVerificationFailed,
};

/// Worker-only licensed-source compositing. [overlay] can be an image file
/// or transparent PNG rasterized from text using Flutter's platform fonts.
/// Preview runs the identical transform, then reduces it to a verified PNG.
/// Source and overlay are not overwritten. Exports retain the source format.
WatermarkResult watermarkImage(
  Uint8List source,
  Uint8List overlay,
  WatermarkOptions options, {
  int? previewMaxEdge,
}) {
  _validateOptions(options);
  if (previewMaxEdge != null && (previewMaxEdge < 1 || previewMaxEdge > 1024)) {
    _fail(WatermarkError.invalidPreviewBounds);
  }
  if (overlay.lengthInBytes > watermarkMaxOverlayBytes) {
    _fail(WatermarkError.overlayTooLarge, overlay: true);
  }
  if (overlay.isEmpty) _fail(WatermarkError.invalidOverlay, overlay: true);
  final ({img.Image image, CompressionFormat format, bool hasProfile}) graphic;
  try {
    graphic = decodeCheckedRaster(overlay);
  } on ConversionException catch (error) {
    _fail(_codecFailure(error.code), overlay: true);
  }
  final mark = graphic.image;
  if (mark.width * mark.height > watermarkMaxOverlayPixels) {
    _fail(WatermarkError.overlayTooLarge, overlay: true);
  }
  if (mark.hasAlpha && !mark.any((pixel) => pixel.aNormalized > 0)) {
    _fail(WatermarkError.invisibleOverlay, overlay: true);
  }
  late int sourceWidth, sourceHeight;
  late WatermarkPlacement placement;
  try {
    final encoded = transformCheckedRaster(
      source,
      optionsFor: (format) => ConversionOptions(
        format: previewMaxEdge == null ? format : CompressionFormat.png,
        quality: options.quality,
      ),
      transform: (image) {
        sourceWidth = image.width;
        sourceHeight = image.height;
        placement = _place(image, mark, options);
        final edited = _composite(image, mark, placement, options.opacity);
        final edge = math.max(sourceWidth, sourceHeight);
        if (previewMaxEdge == null || edge <= previewMaxEdge) return edited;
        int scale(int side) =>
            math.max(1, (side * previewMaxEdge * 2 + edge) ~/ (2 * edge));
        return img.copyResize(
          edited,
          width: scale(sourceWidth),
          height: scale(sourceHeight),
          interpolation: img.Interpolation.average,
        );
      },
    );
    return WatermarkResult(
      bytes: encoded.bytes,
      width: encoded.width,
      height: encoded.height,
      sourceWidth: sourceWidth,
      sourceHeight: sourceHeight,
      placement: placement,
      format: encoded.format,
      originalBytes: source.lengthInBytes,
      colorProfileRemoved: encoded.colorProfileRemoved || graphic.hasProfile,
    );
  } on ConversionException catch (error) {
    _fail(_codecFailure(error.code));
  } on img.ImageException {
    _fail(WatermarkError.outputVerificationFailed);
  } on RangeError {
    _fail(WatermarkError.outputVerificationFailed);
  }
}
