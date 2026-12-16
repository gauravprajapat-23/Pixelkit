import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../compressor/compressor_engine.dart' show CompressionFormat;
import '../converter/converter_engine.dart'
    show
        ConversionError,
        ConversionException,
        ConversionOptions,
        ConversionResult,
        transformCheckedRaster;

enum GeometryError {
  invalidCrop,
  invalidRotation,
  invalidPreviewBounds,
  invalidOptions,
  inputTooLarge,
  tooManyPixels,
  unsupportedFormat,
  unsupportedImage,
  corruptInput,
  outputVerificationFailed,
}

final class GeometryException implements Exception {
  const GeometryException(this.code);
  final GeometryError code;

  @override
  String toString() => 'GeometryException(${code.name})';
}

/// Pixel rectangle in the orientation-normalized source (origin top left).
/// Width/height are inclusive counts; a crop is never silently clamped.
final class GeometryCrop {
  const GeometryCrop({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });

  final int x, y, width, height;
}

final class GeometryRotation {
  const GeometryRotation({
    required this.quarterTurns,
    this.flipHorizontal = false,
    this.flipVertical = false,
  });

  /// Number of clockwise quarter turns, from 0 to 3.
  final int quarterTurns;

  /// Flips refer to the output axes after rotation.
  final bool flipHorizontal, flipVertical;
}

final class GeometryResult {
  const GeometryResult({
    required this.bytes,
    required this.width,
    required this.height,
    required this.format,
    required this.originalBytes,
    required this.colorProfileRemoved,
  });

  final Uint8List bytes;
  final int width, height, originalBytes;
  final CompressionFormat format;
  final bool colorProfileRemoved;

  int get outputBytes => bytes.lengthInBytes;
  String get mimeType => format.mimeType;
  String get extension => format.extension;
}

final class GeometryPreview {
  const GeometryPreview({
    required this.sourceWidth,
    required this.sourceHeight,
    required this.width,
    required this.height,
    required this.pngBytes,
  });

  /// Orientation-normalized full-resolution dimensions for controls and crop.
  final int sourceWidth, sourceHeight;

  /// Actual thumbnail dimensions for display. These can differ by one pixel
  /// from the exact aspect ratio because the output has integer dimensions.
  final int width, height;
  final Uint8List pngBytes;
}

Never _fail(GeometryError code) => throw GeometryException(code);

ConversionResult _checked(
  Uint8List input,
  ConversionOptions Function(CompressionFormat) optionsFor,
  img.Image Function(img.Image) transform,
) {
  try {
    return transformCheckedRaster(
      input,
      optionsFor: optionsFor,
      transform: transform,
    );
  } on ConversionException catch (error) {
    _fail(switch (error.code) {
      ConversionError.invalidOptions => GeometryError.invalidOptions,
      ConversionError.inputTooLarge => GeometryError.inputTooLarge,
      ConversionError.tooManyPixels => GeometryError.tooManyPixels,
      ConversionError.unsupportedFormat => GeometryError.unsupportedFormat,
      ConversionError.unsupportedImage => GeometryError.unsupportedImage,
      ConversionError.corruptInput => GeometryError.corruptInput,
      ConversionError.matteRequired ||
      ConversionError.outputVerificationFailed =>
        GeometryError.outputVerificationFailed,
    });
  } on img.ImageException {
    _fail(GeometryError.outputVerificationFailed);
  } on RangeError {
    _fail(GeometryError.outputVerificationFailed);
  }
}

GeometryResult _edit(
  Uint8List input,
  int quality,
  img.Image Function(img.Image) transform,
) {
  final result = _checked(
    input,
    (format) => ConversionOptions(format: format, quality: quality),
    transform,
  );
  return GeometryResult(
    bytes: result.bytes,
    width: result.width,
    height: result.height,
    format: result.format,
    originalBytes: result.originalBytes,
    colorProfileRemoved: result.colorProfileRemoved,
  );
}

/// Worker-only exact crop. PNG stays lossless; JPEG and WebP are re-encoded
/// with [quality]. EXIF/text/profile metadata is discarded after orientation.
GeometryResult cropImage(
  Uint8List source,
  GeometryCrop crop, {
  int quality = 92,
}) {
  if (crop.x < 0 || crop.y < 0 || crop.width < 1 || crop.height < 1) {
    _fail(GeometryError.invalidCrop);
  }
  return _edit(source, quality, (image) {
    if (crop.x >= image.width ||
        crop.y >= image.height ||
        crop.width > image.width - crop.x ||
        crop.height > image.height - crop.y) {
      _fail(GeometryError.invalidCrop);
    }
    if (crop.x == 0 &&
        crop.y == 0 &&
        crop.width == image.width &&
        crop.height == image.height) {
      return image;
    }
    return img.copyCrop(
      image,
      x: crop.x,
      y: crop.y,
      width: crop.width,
      height: crop.height,
    );
  });
}

/// Worker-only rotation and optional output-axis flips. Rotating by an exact
/// right angle does not blend or resample pixels.
GeometryResult rotateFlipImage(
  Uint8List source,
  GeometryRotation operation, {
  int quality = 92,
}) {
  if (operation.quarterTurns < 0 || operation.quarterTurns > 3) {
    _fail(GeometryError.invalidRotation);
  }
  return _edit(source, quality, (image) {
    final rotated = operation.quarterTurns == 0
        ? image
        : img.copyRotate(image, angle: operation.quarterTurns * 90);
    if (operation.flipHorizontal && operation.flipVertical) {
      return img.flip(rotated, direction: img.FlipDirection.both);
    }
    if (operation.flipHorizontal) return img.flipHorizontal(rotated);
    if (operation.flipVertical) return img.flipVertical(rotated);
    return rotated;
  });
}

/// Worker-only bounded thumbnail using the same orientation and parser as the
/// actual crop/rotate. It never upsamples and does not retain EXIF. The source
/// decode remains subject to normal image limits; only the thumbnail leaves
/// the worker. This does not create an export or alter the input.
GeometryPreview geometryPreview(Uint8List source, {int maxEdge = 768}) {
  if (maxEdge < 1 || maxEdge > 1024) _fail(GeometryError.invalidPreviewBounds);
  late int sourceWidth, sourceHeight;
  final thumbnail = _checked(
    source,
    (_) => const ConversionOptions(format: CompressionFormat.png),
    (image) {
      sourceWidth = image.width;
      sourceHeight = image.height;
      final edge = math.max(sourceWidth, sourceHeight);
      if (edge <= maxEdge) return image;
      int scale(int side) =>
          math.max(1, (side * maxEdge * 2 + edge) ~/ (2 * edge));
      return img.copyResize(
        image,
        width: scale(sourceWidth),
        height: scale(sourceHeight),
        interpolation: img.Interpolation.average,
      );
    },
  );
  return GeometryPreview(
    sourceWidth: sourceWidth,
    sourceHeight: sourceHeight,
    width: thumbnail.width,
    height: thumbnail.height,
    pngBytes: thumbnail.bytes,
  );
}
