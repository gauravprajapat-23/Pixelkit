import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../compressor/compressor_engine.dart'
    show CompressionFormat, compressorMaxInputBytes, compressorMaxPixels;
import '../resizer/resize_engine.dart' show resizeMaxEdge;

// The caller only sets this after the user has seen and accepted the matte.
enum ConversionMatte { white }

enum ConversionError {
  invalidOptions,
  inputTooLarge,
  tooManyPixels,
  unsupportedFormat,
  unsupportedImage,
  corruptInput,
  matteRequired,
  outputVerificationFailed,
}

final class ConversionException implements Exception {
  const ConversionException(this.code);
  final ConversionError code;

  @override
  String toString() => 'ConversionException(${code.name})';
}

final class ConversionOptions {
  const ConversionOptions({
    required this.format,
    this.quality = 90,
    this.jpegMatte,
  });

  final CompressionFormat format;

  /// JPEG and WebP use this quality. PNG is lossless and does not use it.
  final int quality;

  /// Null by default. A transparent image cannot be written to JPEG unless the
  /// caller has taken the explicit matte consent action.
  final ConversionMatte? jpegMatte;
}

final class ConversionResult {
  const ConversionResult({
    required this.bytes,
    required this.sourceFormat,
    required this.format,
    required this.width,
    required this.height,
    required this.originalBytes,
    required this.qualityUsed,
    required this.transparencyFlattened,
    required this.colorProfileRemoved,
  });

  final Uint8List bytes;
  final CompressionFormat sourceFormat, format;
  final int width, height, originalBytes;
  final int? qualityUsed;
  final bool transparencyFlattened, colorProfileRemoved;

  bool get lossless => format == CompressionFormat.png;
  int get outputBytes => bytes.lengthInBytes;
  String get mimeType => format.mimeType;
  String get extension => format.extension;
}

Never _fail(ConversionError code) => throw ConversionException(code);

String _tag(Uint8List bytes, int offset) =>
    String.fromCharCodes(Uint8List.sublistView(bytes, offset, offset + 4));

CompressionFormat _format(Uint8List data) {
  if (data.length >= 2 && data[0] == 0xff && data[1] == 0xd8) {
    return CompressionFormat.jpeg;
  }
  if (data.length >= 8 &&
      ByteData.sublistView(data).getUint64(0) == 0x89504e470d0a1a0a) {
    return CompressionFormat.png;
  }
  if (data.length >= 12 && _tag(data, 0) == 'RIFF' && _tag(data, 8) == 'WEBP') {
    return CompressionFormat.webp;
  }
  _fail(ConversionError.unsupportedFormat);
}

void _checkSize(int width, int height) {
  if (width <= 0 || height <= 0) _fail(ConversionError.corruptInput);
  if (width > resizeMaxEdge ||
      height > resizeMaxEdge ||
      width * height > compressorMaxPixels) {
    _fail(ConversionError.tooManyPixels);
  }
}

// Size, animation and integrity gates before raster allocation. Detect color
// profiles even when a decoder doesn't attach them to its raster.
bool _inspectBytes(Uint8List data, CompressionFormat format) {
  final view = ByteData.sublistView(data);
  if (format == CompressionFormat.jpeg) {
    if (data.length < 4 || view.getUint16(data.length - 2) != 0xffd9) {
      _fail(ConversionError.corruptInput);
    }
    return false;
  }
  final png = format == CompressionFormat.png;
  if (png) {
    if (data.length < 33 ||
        view.getUint32(8) != 13 ||
        _tag(data, 12) != 'IHDR') {
      _fail(ConversionError.corruptInput);
    }
    _checkSize(view.getUint32(16), view.getUint32(20));
    if (data[24] > 8) _fail(ConversionError.unsupportedImage);
  } else if (view.getUint32(4, Endian.little) != data.length - 8) {
    _fail(ConversionError.corruptInput);
  }
  final overhead = png ? 12 : 8;
  var index = png ? 8 : 12;
  var hasImageData = false;
  var hasProfile = false;
  for (var i = 0; i < 8192 && index + overhead <= data.length; i++) {
    final size = view.getUint32(
      index + (png ? 0 : 4),
      png ? Endian.big : Endian.little,
    );
    final stored = png ? size : size + (size & 1);
    if (stored > data.length - index - overhead) break;
    final type = _tag(data, index + (png ? 4 : 0));
    if (png) {
      if (const {'acTL', 'fcTL', 'fdAT', 'eXIf'}.contains(type)) {
        _fail(ConversionError.unsupportedImage);
      }
      if (const {'iCCP', 'cICP', 'gAMA', 'cHRM'}.contains(type)) {
        hasProfile = true;
      }
      if (type == 'IDAT') hasImageData = true;
      if (type == 'IEND') {
        if (hasImageData && size == 0 && index + overhead == data.length) {
          return hasProfile;
        }
        break;
      }
    } else {
      if (type == 'ANIM' ||
          type == 'ANMF' ||
          (type == 'VP8X' && size > 0 && (data[index + 8] & 2) != 0)) {
        _fail(ConversionError.unsupportedImage);
      }
      if (type == 'ICCP') hasProfile = true;
      if (type == 'VP8 ' || type == 'VP8L') {
        if (hasImageData) _fail(ConversionError.corruptInput);
        hasImageData = true;
      }
    }
    index += overhead + stored;
  }
  if (!png && hasImageData && index == data.length) return hasProfile;
  _fail(ConversionError.corruptInput);
}

img.Image _decode(Uint8List bytes, CompressionFormat format) {
  final decoder = switch (format) {
    CompressionFormat.jpeg => img.JpegDecoder(maxPixels: compressorMaxPixels),
    CompressionFormat.png => img.PngDecoder(maxPixels: compressorMaxPixels),
    CompressionFormat.webp =>
      img.WebPDecoder()..maxPixels = compressorMaxPixels,
  };
  try {
    final info = decoder.startDecode(bytes);
    if (info == null) _fail(ConversionError.corruptInput);
    _checkSize(info.width, info.height);
    final image = decoder.decodeFrame(0);
    if (image == null) _fail(ConversionError.corruptInput);
    _checkSize(image.width, image.height);
    if (image.numFrames != 1) _fail(ConversionError.unsupportedImage);
    // JPEG decoder has already applied orientation; WebP requires baking.
    final orientation = image.exif.imageIfd.orientation;
    return format != CompressionFormat.jpeg &&
            orientation != null &&
            orientation >= 2 &&
            orientation <= 8
        ? img.bakeOrientation(image)
        : image;
  } on img.ImageException {
    _fail(ConversionError.corruptInput);
  } on RangeError {
    _fail(ConversionError.corruptInput);
  }
}

bool _hasTransparency(img.Image image) {
  if (!image.hasAlpha) return false;
  return image.any((pixel) => pixel.aNormalized < 1);
}

img.Image _ontoWhite(img.Image image) {
  final rgb = img.Image(
    width: image.width,
    height: image.height,
    numChannels: 3,
  );
  for (final p in image) {
    final alpha = p.aNormalized;
    final white = 1 - alpha;
    // Images have already been normalized to an 8-bit-or-lower raster.
    final r = ((p.rNormalized * alpha + white) * 255).round();
    final g = ((p.gNormalized * alpha + white) * 255).round();
    final b = ((p.bNormalized * alpha + white) * 255).round();
    rgb.setPixelRgb(p.x, p.y, r, g, b);
  }
  return rgb;
}

/// Worker-only validated decode for pipeline inputs or secondary overlays.
({img.Image image, CompressionFormat format, bool hasProfile})
decodeCheckedRaster(Uint8List input) {
  if (input.lengthInBytes > compressorMaxInputBytes) {
    _fail(ConversionError.inputTooLarge);
  }
  final format = _format(input);
  final declaredProfile = _inspectBytes(input, format);
  final image = _decode(input, format);
  return (
    image: image,
    format: format,
    hasProfile: declaredProfile || image.iccProfile != null,
  );
}

// Keep input and transformed rasters scoped away from the verification decode.
({
  Uint8List bytes,
  int width,
  int height,
  CompressionFormat sourceFormat,
  ConversionOptions options,
  bool transparency,
  bool flattened,
  bool profile,
})
_prepare(
  Uint8List input,
  ConversionOptions Function(CompressionFormat) optionsFor,
  img.Image Function(img.Image) transform,
) {
  final decoded = decodeCheckedRaster(input);
  final source = decoded.format;
  final options = optionsFor(source);
  _validateOptions(options);
  final profile = decoded.hasProfile;
  var image = transform(decoded.image);
  if (image.numFrames != 1) _fail(ConversionError.unsupportedImage);
  final width = image.width;
  final height = image.height;
  _checkSize(width, height);
  final transparency = _hasTransparency(image);
  final flattened = options.format == CompressionFormat.jpeg && transparency;
  if (flattened && options.jpegMatte != ConversionMatte.white) {
    _fail(ConversionError.matteRequired);
  }
  try {
    if (flattened) {
      image = _ontoWhite(image);
    } else if (options.format == CompressionFormat.jpeg ||
        options.format == CompressionFormat.webp) {
      // Normalize indexed and grayscale rasters for lossy encoders.
      final channels = options.format == CompressionFormat.webp && transparency
          ? 4
          : 3;
      if (image.hasPalette ||
          image.format != img.Format.uint8 ||
          image.numChannels != channels) {
        image = image.convert(
          format: img.Format.uint8,
          numChannels: channels,
          noAnimation: true,
        );
      }
    }
    image
      ..exif = img.ExifData()
      ..iccProfile = null
      ..textData = null;
    final bytes = switch (options.format) {
      CompressionFormat.jpeg => img.encodeJpg(image, quality: options.quality),
      CompressionFormat.png => img.encodePng(
        image,
        level: 6,
        singleFrame: true,
      ),
      CompressionFormat.webp => img.encodeWebP(
        image,
        lossless: false,
        quality: options.quality,
        method: 0,
        alphaQuality: 100,
        singleFrame: true,
      ),
    };
    return (
      bytes: bytes,
      width: width,
      height: height,
      sourceFormat: source,
      options: options,
      transparency: transparency,
      flattened: flattened,
      profile: profile,
    );
  } on Exception {
    _fail(ConversionError.outputVerificationFailed);
  } on RangeError {
    _fail(ConversionError.outputVerificationFailed);
  }
}

/// Re-encode one supported still image offline. Intended for a worker isolate.
/// Orientation is applied; EXIF/text/profile metadata is not propagated. The
/// original is never edited, and no successful result is returned until the
/// new format and its raster have both been reopened.
ConversionResult convertImage(Uint8List input, ConversionOptions options) {
  _validateOptions(options);
  return transformCheckedRaster(
    input,
    optionsFor: (_) => options,
    transform: (image) => image,
  );
}

void _validateOptions(ConversionOptions options) {
  if (options.format != CompressionFormat.png &&
      (options.quality < 1 || options.quality > 100)) {
    _fail(ConversionError.invalidOptions);
  }
}

/// Internal worker helper for trusted photo transforms. [transform] receives a
/// bounded, already orientation-correct still image and may modify it. It must
/// return another bounded still image; its typed validation errors propagate.
/// No user-provided functions, metadata, or original bytes are passed through
/// to the final output.
ConversionResult transformCheckedRaster(
  Uint8List input, {
  required ConversionOptions Function(CompressionFormat source) optionsFor,
  required img.Image Function(img.Image source) transform,
}) {
  if (input.lengthInBytes > compressorMaxInputBytes) {
    _fail(ConversionError.inputTooLarge);
  }
  final made = _prepare(input, optionsFor, transform);
  final options = made.options;
  try {
    if (_format(made.bytes) != options.format) {
      _fail(ConversionError.outputVerificationFailed);
    }
    _inspectBytes(made.bytes, options.format);
    final verified = _decode(made.bytes, options.format);
    if (verified.width != made.width ||
        verified.height != made.height ||
        _hasTransparency(verified) != (made.transparency && !made.flattened)) {
      _fail(ConversionError.outputVerificationFailed);
    }
  } on Exception {
    _fail(ConversionError.outputVerificationFailed);
  }
  return ConversionResult(
    bytes: made.bytes,
    sourceFormat: made.sourceFormat,
    format: options.format,
    width: made.width,
    height: made.height,
    originalBytes: input.lengthInBytes,
    qualityUsed: options.format == CompressionFormat.png
        ? null
        : options.quality,
    transparencyFlattened: made.flattened,
    colorProfileRemoved: made.profile,
  );
}
