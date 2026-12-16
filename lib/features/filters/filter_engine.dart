import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../compressor/compressor_engine.dart' show CompressionFormat;
import '../converter/converter_engine.dart'
    show
        ConversionError,
        ConversionException,
        ConversionMatte,
        ConversionOptions,
        ConversionResult,
        decodeCheckedRaster,
        transformCheckedRaster;

enum PhotoFilter { original, warm, mono, cool }

final class FilterSettings {
  const FilterSettings({required this.filter, this.intensity = 100});

  final PhotoFilter filter;

  /// Whole percentage from 0 to 100. Zero always leaves the raster unchanged.
  final int intensity;

  bool get _hasEffect => filter != PhotoFilter.original && intensity != 0;
}

final class FilterPreview {
  const FilterPreview({
    required this.sourceWidth,
    required this.sourceHeight,
    required this.width,
    required this.height,
    required this.originalPngBytes,
    required this.filteredPngBytes,
  });

  /// Orientation-normalized dimensions before preview sampling.
  final int sourceWidth, sourceHeight;

  /// Both PNG previews use the same bounded dimensions and point samples.
  final int width, height;
  final Uint8List originalPngBytes, filteredPngBytes;
}

void _validateSettings(FilterSettings options) {
  if (options.intensity < 0 || options.intensity > 100) {
    throw const ConversionException(ConversionError.invalidOptions);
  }
}

/// Worker operation for verified offline export. Without [format] override,
/// the source format is kept. Source bytes are never edited. Transparency is
/// preserved unless the caller explicitly selects a JPEG matte. The same
/// filter math is used for preview; lossy encoders may then vary RGB values.
ConversionResult filterPhoto(
  Uint8List source,
  FilterSettings settings, {
  CompressionFormat? format,
  int quality = 92,
  ConversionMatte? jpegMatte,
}) {
  _validateSettings(settings);
  return transformCheckedRaster(
    source,
    optionsFor: (sourceFormat) => ConversionOptions(
      format: format ?? sourceFormat,
      quality: quality,
      jpegMatte: jpegMatte,
    ),
    transform: (raster) => _applyFilter(raster, settings),
  );
}

/// Worker operation producing before/after PNGs without another full-sized
/// raster allocation. The decode uses the same size/type/orientation gates as
/// export. Sampling before filtering is exact for these pointwise filters:
/// every displayed RGB/alpha sample is at the same coordinate and would
/// have the same value if sampled from the full filtered raster. Previews
/// exclude subsequent lossy encoding and any explicit JPEG matte.
FilterPreview previewPhotoFilter(
  Uint8List source,
  FilterSettings settings, {
  int maxEdge = 768,
}) {
  _validateSettings(settings);
  if (maxEdge < 1 || maxEdge > 1024) {
    throw const ConversionException(ConversionError.invalidOptions);
  }
  final decoded = decodeCheckedRaster(source);
  final raster = decoded.image;
  final sourceWidth = raster.width;
  final sourceHeight = raster.height;
  final edge = math.max(sourceWidth, sourceHeight);
  try {
    int scale(int side) =>
        math.max(1, (side * maxEdge * 2 + edge) ~/ (2 * edge));
    final thumbnail = edge <= maxEdge
        ? raster
        : img.copyResize(
            raster,
            width: scale(sourceWidth),
            height: scale(sourceHeight),
            interpolation: img.Interpolation.nearest,
          );
    thumbnail
      ..exif = img.ExifData()
      ..textData = null
      ..iccProfile = null;
    final before = img.encodePng(thumbnail, level: 3, singleFrame: true);
    final after = settings._hasEffect
        ? img.encodePng(
            _applyFilter(thumbnail, settings),
            level: 3,
            singleFrame: true,
          )
        : before;
    return FilterPreview(
      sourceWidth: sourceWidth,
      sourceHeight: sourceHeight,
      width: thumbnail.width,
      height: thumbnail.height,
      originalPngBytes: before,
      filteredPngBytes: after,
    );
  } on Exception {
    throw const ConversionException(ConversionError.outputVerificationFailed);
  } on RangeError {
    throw const ConversionException(ConversionError.outputVerificationFailed);
  }
}

int _blend(int original, int target, int intensity) =>
    (original * (100 - intensity) + target * intensity + 50) ~/ 100;

List<int> _channelTable(int gain, int intensity) => List<int>.generate(
  256,
  (value) =>
      _blend(value, math.min(255, (value * gain + 50) ~/ 100), intensity),
  growable: false,
);

img.Image _applyFilter(img.Image raster, FilterSettings settings) {
  if (!settings._hasEffect) return raster;
  // Use packed 8-bit RGB(A) for predictable math. On an already compatible
  // input, reuse the converter's private decoded raster in place.
  final channels = raster.hasAlpha ? 4 : 3;
  final pixels =
      raster.hasPalette ||
          raster.format != img.Format.uint8 ||
          raster.numChannels != channels
      ? raster.convert(
          format: img.Format.uint8,
          numChannels: channels,
          noAnimation: true,
        )
      : raster;
  final intensity = settings.intensity;
  if (settings.filter == PhotoFilter.mono) {
    for (final pixel in pixels) {
      final r = pixel.r.toInt();
      final g = pixel.g.toInt();
      final b = pixel.b.toInt();
      // Rec.709 luma coefficients applied to the RGB display values.
      final luma = (2126 * r + 7152 * g + 722 * b + 5000) ~/ 10000;
      pixel.setRgb(
        _blend(r, luma, intensity),
        _blend(g, luma, intensity),
        _blend(b, luma, intensity),
      );
    }
  } else {
    final warm = settings.filter == PhotoFilter.warm;
    final reds = _channelTable(warm ? 114 : 86, intensity);
    final blues = _channelTable(warm ? 86 : 114, intensity);
    for (final pixel in pixels) {
      pixel.setRgb(reds[pixel.r.toInt()], pixel.g, blues[pixel.b.toInt()]);
    }
  }
  return pixels;
}
