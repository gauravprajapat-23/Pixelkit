import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../compressor/compressor_engine.dart'
    show CompressionFormat, compressorMaxInputBytes, compressorMaxPixels;

const resizeMaxEdge = 8192;
const resizeMaxPixels = compressorMaxPixels;

enum ResizeAxis { width, height }

enum ResizeError {
  invalidDimensions,
  inputTooLarge,
  tooManyPixels,
  unsupportedFormat,
  unsupportedImage,
  corruptInput,
  outputVerificationFailed,
}

final class ResizeException implements Exception {
  const ResizeException(this.code);
  final ResizeError code;
  @override
  String toString() => 'ResizeException(${code.name})';
}

typedef ResizeDimensions = ({int width, int height});

final class ResizeOptions {
  const ResizeOptions({
    required this.width,
    required this.height,
    this.aspectLocked = false,
    this.editedAxis = ResizeAxis.width,
  });

  final int width;
  final int height;
  final bool aspectLocked;
  final ResizeAxis editedAxis;
}

final class ResizeResult {
  const ResizeResult({
    required this.bytes,
    required this.format,
    required this.width,
    required this.height,
    required this.sourceWidth,
    required this.sourceHeight,
    required this.originalBytes,
    required this.colorProfileRemoved,
  });

  final Uint8List bytes;
  final CompressionFormat format;
  final int width;
  final int height;
  final int sourceWidth;
  final int sourceHeight;
  final int originalBytes;
  final bool colorProfileRemoved;

  int get outputBytes => bytes.lengthInBytes;
  String get mimeType => format.mimeType;
  String get extension => format.extension;
}

Never _fail(ResizeError code) => throw ResizeException(code);

void _checkDimensions(int width, int height) {
  if (width < 1 || height < 1) _fail(ResizeError.invalidDimensions);
  if (width > resizeMaxEdge ||
      height > resizeMaxEdge ||
      width * height > resizeMaxPixels) {
    _fail(ResizeError.tooManyPixels);
  }
}

void _checkRequestedEdge(int edge) {
  if (edge < 1) _fail(ResizeError.invalidDimensions);
  if (edge > resizeMaxEdge) _fail(ResizeError.tooManyPixels);
}

/// With the lock enabled, only the edited axis is authoritative. The other
/// side is recomputed from the displayed (orientation-correct) source, using
/// integer half-up rounding and a 1px minimum. No crop or padding is added.
ResizeDimensions resolveResizeDimensions({
  required int sourceWidth,
  required int sourceHeight,
  required int width,
  required int height,
  required bool aspectLocked,
  ResizeAxis editedAxis = ResizeAxis.width,
}) {
  _checkDimensions(sourceWidth, sourceHeight);
  int rounded(int scaled, int numerator, int denominator) =>
      math.max(1, (scaled * numerator * 2 + denominator) ~/ (2 * denominator));
  if (aspectLocked && editedAxis == ResizeAxis.width) {
    _checkRequestedEdge(width);
    height = rounded(width, sourceHeight, sourceWidth);
  } else if (aspectLocked) {
    _checkRequestedEdge(height);
    width = rounded(height, sourceWidth, sourceHeight);
  }
  _checkDimensions(width, height);
  return (width: width, height: height);
}

String _four(Uint8List data, int offset) =>
    String.fromCharCodes(Uint8List.sublistView(data, offset, offset + 4));

CompressionFormat _readFormat(Uint8List data) {
  if (data.length >= 2 && data[0] == 0xff && data[1] == 0xd8) {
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
  _fail(ResizeError.unsupportedFormat);
}

// Reject unsupported animation before allocating any raster. Check envelope
// integrity and detect declared color profiles the decoder may omit.
bool _inspectEnvelope(Uint8List data, CompressionFormat format) {
  final view = ByteData.sublistView(data);
  if (format == CompressionFormat.jpeg) {
    if (data.length < 4 || view.getUint16(data.length - 2) != 0xffd9) {
      _fail(ResizeError.corruptInput);
    }
    return false;
  }
  if (format == CompressionFormat.png) {
    if (data.length < 33 ||
        view.getUint32(8) != 13 ||
        _four(data, 12) != 'IHDR') {
      _fail(ResizeError.corruptInput);
    }
    _checkDimensions(view.getUint32(16), view.getUint32(20));
    if (data[24] > 8) _fail(ResizeError.unsupportedImage);
  } else if (view.getUint32(4, Endian.little) != data.length - 8) {
    _fail(ResizeError.corruptInput);
  }
  final png = format == CompressionFormat.png;
  final overhead = png ? 12 : 8;
  var offset = png ? 8 : 12;
  var pixels = false;
  var profile = false;
  for (
    var count = 0;
    offset <= data.length - overhead && count < 8192;
    count++
  ) {
    final size = view.getUint32(
      offset + (png ? 0 : 4),
      png ? Endian.big : Endian.little,
    );
    final stored = png ? size : size + (size & 1);
    if (stored > data.length - offset - overhead) break;
    final type = _four(data, offset + (png ? 4 : 0));
    if (png) {
      if (const {'acTL', 'fcTL', 'fdAT', 'eXIf'}.contains(type)) {
        _fail(ResizeError.unsupportedImage);
      }
      if (const {'iCCP', 'gAMA', 'cHRM', 'cICP'}.contains(type)) profile = true;
      if (type == 'IDAT') pixels = true;
      if (type == 'IEND') {
        if (pixels && size == 0 && offset + overhead == data.length) {
          return profile;
        }
        break;
      }
    } else {
      if (const {'ANIM', 'ANMF'}.contains(type) ||
          (type == 'VP8X' && size > 0 && (data[offset + 8] & 2) != 0)) {
        _fail(ResizeError.unsupportedImage);
      }
      if (type == 'ICCP') profile = true;
      if (type == 'VP8 ' || type == 'VP8L') {
        if (pixels) _fail(ResizeError.corruptInput);
        pixels = true;
      }
    }
    offset += overhead + stored;
  }
  if (!png && pixels && offset == data.length) return profile;
  _fail(ResizeError.corruptInput);
}

img.Image _decode(Uint8List data, CompressionFormat format) {
  final decoder = switch (format) {
    CompressionFormat.jpeg => img.JpegDecoder(maxPixels: resizeMaxPixels),
    CompressionFormat.png => img.PngDecoder(maxPixels: resizeMaxPixels),
    CompressionFormat.webp => img.WebPDecoder()..maxPixels = resizeMaxPixels,
  };
  try {
    final info = decoder.startDecode(data);
    if (info == null || info.width < 1 || info.height < 1) {
      _fail(ResizeError.corruptInput);
    }
    _checkDimensions(info.width, info.height);
    final frame = decoder.decodeFrame(0);
    if (frame == null || frame.width < 1 || frame.height < 1) {
      _fail(ResizeError.corruptInput);
    }
    _checkDimensions(frame.width, frame.height);
    final orientation = frame.exif.imageIfd.orientation;
    return format != CompressionFormat.jpeg &&
            orientation != null &&
            orientation >= 2 &&
            orientation <= 8
        ? img.bakeOrientation(frame)
        : frame;
  } on img.ImageException {
    _fail(ResizeError.corruptInput);
  } on RangeError {
    _fail(ResizeError.corruptInput);
  }
}

({img.Image image, CompressionFormat format, bool profile}) _readSource(
  Uint8List input,
) {
  if (input.length > compressorMaxInputBytes) _fail(ResizeError.inputTooLarge);
  final format = _readFormat(input);
  final declaredProfile = _inspectEnvelope(input, format);
  final image = _decode(input, format);
  return (
    image: image,
    format: format,
    profile: declaredProfile || image.iccProfile != null,
  );
}

/// Worker-only; returns the dimensions after applying decoded orientation.
ResizeDimensions inspectResizeImage(Uint8List input) {
  final source = _readSource(input).image;
  return (width: source.width, height: source.height);
}

/// Keep alpha weighted when blending so the RGB of fully transparent source
/// pixels cannot color an opaque edge. Reuse pixel handles and precompute the
/// horizontal interpolation bases; no full frame-sized staging arrays.
img.Image _resizeAlpha(img.Image source, int width, int height) {
  final out = img.Image(width: width, height: height, numChannels: 4);
  final xs = Int32List(width);
  final xWeights = Float64List(width);
  final srcWidth = source.width;
  final srcHeight = source.height;
  for (var x = 0; x < width; x++) {
    final sx = ((x + .5) * srcWidth / width - .5).clamp(0.0, srcWidth - 1.0);
    xs[x] = sx.floor();
    xWeights[x] = sx - xs[x];
  }
  final topLeft = source.getPixel(0, 0);
  final topRight = source.getPixel(0, 0);
  final bottomLeft = source.getPixel(0, 0);
  final bottomRight = source.getPixel(0, 0);
  for (var y = 0; y < height; y++) {
    final sy = ((y + .5) * srcHeight / height - .5).clamp(0.0, srcHeight - 1.0);
    final y0 = sy.floor();
    final y1 = math.min(y0 + 1, srcHeight - 1);
    final fy = sy - y0;
    for (var x = 0; x < width; x++) {
      final x0 = xs[x];
      final x1 = math.min(x0 + 1, srcWidth - 1);
      final fx = xWeights[x];
      source
        ..getPixel(x0, y0, topLeft)
        ..getPixel(x1, y0, topRight)
        ..getPixel(x0, y1, bottomLeft)
        ..getPixel(x1, y1, bottomRight);
      final a0 = topLeft.aNormalized * (1 - fx) * (1 - fy);
      final a1 = topRight.aNormalized * fx * (1 - fy);
      final a2 = bottomLeft.aNormalized * (1 - fx) * fy;
      final a3 = bottomRight.aNormalized * fx * fy;
      final alpha = a0 + a1 + a2 + a3;
      if (alpha == 0) continue;
      int channel(num c0, num c1, num c2, num c3) =>
          (255 * (a0 * c0 + a1 * c1 + a2 * c2 + a3 * c3) / alpha).round().clamp(
            0,
            255,
          );
      out.setPixelRgba(
        x,
        y,
        channel(
          topLeft.rNormalized,
          topRight.rNormalized,
          bottomLeft.rNormalized,
          bottomRight.rNormalized,
        ),
        channel(
          topLeft.gNormalized,
          topRight.gNormalized,
          bottomLeft.gNormalized,
          bottomRight.gNormalized,
        ),
        channel(
          topLeft.bNormalized,
          topRight.bNormalized,
          bottomLeft.bNormalized,
          bottomRight.bNormalized,
        ),
        (alpha * 255).round().clamp(0, 255),
      );
    }
  }
  return out;
}

({
  Uint8List encoded,
  int sourceWidth,
  int sourceHeight,
  ResizeDimensions size,
  CompressionFormat format,
  bool profile,
})
_resizeAndEncode(Uint8List input, ResizeOptions options) {
  final source = _readSource(input);
  final actual = resolveResizeDimensions(
    sourceWidth: source.image.width,
    sourceHeight: source.image.height,
    width: options.width,
    height: options.height,
    aspectLocked: options.aspectLocked,
    editedAxis: options.editedAxis,
  );
  try {
    final image = source.image;
    final resized = image.width == actual.width && image.height == actual.height
        ? image
        : image.hasAlpha
        ? _resizeAlpha(image, actual.width, actual.height)
        : img.copyResize(
            image,
            width: actual.width,
            height: actual.height,
            interpolation:
                actual.width < image.width && actual.height < image.height
                ? img.Interpolation.average
                : img.Interpolation.linear,
          );
    resized
      ..exif = img.ExifData()
      ..iccProfile = null
      ..textData = null;
    final data = switch (source.format) {
      CompressionFormat.jpeg => img.encodeJpg(resized, quality: 92),
      CompressionFormat.png => img.encodePng(
        resized,
        level: 6,
        singleFrame: true,
      ),
      CompressionFormat.webp => img.encodeWebP(
        resized,
        lossless: false,
        quality: 92,
        method: 0,
        alphaQuality: 100,
        singleFrame: true,
      ),
    };
    return (
      encoded: data,
      sourceWidth: image.width,
      sourceHeight: image.height,
      size: actual,
      format: source.format,
      profile: source.profile,
    );
  } on Exception {
    _fail(ResizeError.outputVerificationFailed);
  } on RangeError {
    _fail(ResizeError.outputVerificationFailed);
  }
}

/// Worker-only. Keeps the source format: PNG is lossless; JPEG/WebP are
/// re-encoded at 92, with WebP alpha preserved. EXIF and color profiles are
/// discarded after applying orientation. Input bytes are never modified.
ResizeResult resizeImage(Uint8List input, ResizeOptions options) {
  if (!options.aspectLocked || options.editedAxis == ResizeAxis.width) {
    _checkRequestedEdge(options.width);
  }
  if (!options.aspectLocked || options.editedAxis == ResizeAxis.height) {
    _checkRequestedEdge(options.height);
  }
  if (!options.aspectLocked) _checkDimensions(options.width, options.height);
  final made = _resizeAndEncode(input, options);
  try {
    if (_readFormat(made.encoded) != made.format) {
      _fail(ResizeError.outputVerificationFailed);
    }
    _inspectEnvelope(made.encoded, made.format);
    final check = _decode(made.encoded, made.format);
    if ((width: check.width, height: check.height) != made.size) {
      _fail(ResizeError.outputVerificationFailed);
    }
  } on Exception {
    _fail(ResizeError.outputVerificationFailed);
  }
  return ResizeResult(
    bytes: made.encoded,
    format: made.format,
    width: made.size.width,
    height: made.size.height,
    sourceWidth: made.sourceWidth,
    sourceHeight: made.sourceHeight,
    originalBytes: input.lengthInBytes,
    colorProfileRemoved: made.profile,
  );
}
