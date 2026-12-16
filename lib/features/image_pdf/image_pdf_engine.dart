import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';

import '../converter/converter_engine.dart'
    show ConversionError, ConversionException, decodeCheckedRaster;

const int imagePdfMaxPages = 8;
const int imagePdfMaxInputBytes = 32 * 1024 * 1024;
const int imagePdfMaxOutputBytes = 24 * 1024 * 1024;
const int imagePdfDpi = 180;

enum ImagePdfPageSize {
  a4('A4'),
  letter('Letter'),
  a5('A5');

  const ImagePdfPageSize(this.label);
  final String label;
}

final class ImagePdfSettings {
  const ImagePdfSettings({
    this.pageSize = ImagePdfPageSize.a4,
    this.marginMm = 10,
    this.landscape = false,
  });

  final ImagePdfPageSize pageSize;
  final double marginMm;
  final bool landscape;
}

enum ImagePdfError {
  invalidOptions,
  noImages,
  tooManyPages,
  inputTooLarge,
  tooManyPixels,
  unsupportedFormat,
  unsupportedImage,
  corruptInput,
  outputTooLarge,
  outputVerificationFailed,
}

final class ImagePdfException implements Exception {
  const ImagePdfException(this.code, {this.page});

  final ImagePdfError code;

  /// Index of the affected input in the user's chosen order, starting at 1.
  final int? page;

  @override
  String toString() => 'ImagePdfException(${code.name}, page: $page)';
}

final class ImagePdfResult {
  const ImagePdfResult({
    required this.bytes,
    required this.pageCount,
    required this.widthPt,
    required this.heightPt,
    required this.originalBytes,
  });

  final Uint8List bytes;
  final int pageCount, originalBytes;
  final double widthPt, heightPt;
  int get outputBytes => bytes.lengthInBytes;
  String get mimeType => 'application/pdf';
  String get extension => 'pdf';
}

Never _fail(ImagePdfError error, {int? page}) =>
    throw ImagePdfException(error, page: page);

ImagePdfError _sourceError(ConversionError code) => switch (code) {
  ConversionError.inputTooLarge => ImagePdfError.inputTooLarge,
  ConversionError.tooManyPixels => ImagePdfError.tooManyPixels,
  ConversionError.unsupportedFormat => ImagePdfError.unsupportedFormat,
  ConversionError.unsupportedImage => ImagePdfError.unsupportedImage,
  ConversionError.corruptInput => ImagePdfError.corruptInput,
  ConversionError.invalidOptions => ImagePdfError.invalidOptions,
  ConversionError.matteRequired || ConversionError.outputVerificationFailed =>
    ImagePdfError.outputVerificationFailed,
};

img.Image _onWhite(img.Image raster) {
  if (!raster.hasAlpha) return raster;
  if (raster.hasPalette || raster.format != img.Format.uint8) {
    raster = raster.convert(
      format: img.Format.uint8,
      numChannels: 4,
      noAnimation: true,
    );
  }
  for (final pixel in raster) {
    final alpha = pixel.a.toInt();
    if (alpha == 255) continue;
    int matte(num channel) =>
        (channel.toInt() * alpha + 255 * (255 - alpha) + 127) ~/ 255;
    pixel.setRgba(matte(pixel.r), matte(pixel.g), matte(pixel.b), 255);
  }
  return raster;
}

Uint8List _pageJpeg(
  Uint8List bytes,
  double printableWidth,
  double printableHeight,
  int page,
) {
  try {
    var raster = decodeCheckedRaster(bytes).image;
    // Normalize alpha before downsampling, avoiding fringes from hidden RGB
    // at transparent edges. At most one full decoded page is live at a time.
    raster = _onWhite(raster);
    raster
      ..exif = img.ExifData()
      ..iccProfile = null
      ..textData = null;
    final scale = math.min(
      printableWidth * imagePdfDpi / (PdfPageFormat.inch * raster.width),
      printableHeight * imagePdfDpi / (PdfPageFormat.inch * raster.height),
    );
    if (scale < 1) {
      raster = img.copyResize(
        raster,
        width: math.max(1, (raster.width * scale).floor()),
        height: math.max(1, (raster.height * scale).floor()),
        interpolation: img.Interpolation.average,
      );
    }
    return img.encodeJpg(raster, quality: 92);
  } on ConversionException catch (error) {
    _fail(_sourceError(error.code), page: page);
  } on Exception {
    _fail(ImagePdfError.outputVerificationFailed, page: page);
  } on RangeError {
    _fail(ImagePdfError.outputVerificationFailed, page: page);
  }
}

/// Offline worker for one image per PDF page, in list order. Images fit
/// without crop, on opaque white and without upsampling the encoded raster.
/// Large images are sampled to at most [imagePdfDpi] DPI before JPEG encoding;
/// display size is still the user's chosen page size. EXIF (orientation baked
/// before composition), profiles, text and filenames are not embedded.
/// No partial PDF is returned if any input or verification step fails.
Future<ImagePdfResult> makeImagesPdf(
  List<Uint8List> sources,
  ImagePdfSettings settings,
) async {
  if (!settings.marginMm.isFinite ||
      settings.marginMm < 0 ||
      settings.marginMm > 50) {
    _fail(ImagePdfError.invalidOptions);
  }
  if (sources.isEmpty) _fail(ImagePdfError.noImages);
  if (sources.length > imagePdfMaxPages) _fail(ImagePdfError.tooManyPages);
  final inputBytes = sources.fold(
    0,
    (total, bytes) => total + bytes.lengthInBytes,
  );
  if (inputBytes > imagePdfMaxInputBytes) _fail(ImagePdfError.inputTooLarge);

  var format = switch (settings.pageSize) {
    ImagePdfPageSize.a4 => PdfPageFormat.a4,
    ImagePdfPageSize.letter => PdfPageFormat.letter,
    ImagePdfPageSize.a5 => PdfPageFormat.a5,
  };
  if (settings.landscape) format = format.landscape;
  final margin = settings.marginMm * PdfPageFormat.mm;
  final printableWidth = format.width - 2 * margin;
  final printableHeight = format.height - 2 * margin;
  if (printableWidth <= 0 || printableHeight <= 0) {
    _fail(ImagePdfError.invalidOptions);
  }

  try {
    // PDF 1.4's classic table is deliberately selected so we can validate
    // the serialized page structure with bounded reads before reporting success.
    final document = PdfDocument(version: PdfVersion.pdf_1_4);
    var imageBytes = 0;
    for (var index = 0; index < sources.length; index++) {
      final jpeg = _pageJpeg(
        sources[index],
        printableWidth,
        printableHeight,
        index + 1,
      );
      imageBytes += jpeg.lengthInBytes;
      // Reserve headroom for page dictionaries, drawing operations and xrefs.
      if (imageBytes > imagePdfMaxOutputBytes - 65536) {
        _fail(ImagePdfError.outputTooLarge, page: index + 1);
      }

      final photo = PdfImage.jpeg(document, image: jpeg);
      final fit = math.min(
        printableWidth / photo.width,
        printableHeight / photo.height,
      );
      final drawWidth = photo.width * fit;
      final drawHeight = photo.height * fit;
      final page = PdfPage(document, pageFormat: format);
      page.getGraphics()
        ..setFillColor(PdfColors.white)
        ..drawRect(0, 0, format.width, format.height)
        ..fillPath()
        ..drawImage(
          photo,
          (format.width - drawWidth) / 2,
          (format.height - drawHeight) / 2,
          drawWidth,
          drawHeight,
        );
    }

    final bytes = await document.save();
    if (bytes.lengthInBytes > imagePdfMaxOutputBytes) {
      _fail(ImagePdfError.outputTooLarge);
    }
    verifyImagePdfStructure(
      bytes,
      pageCount: sources.length,
      widthPt: format.width,
      heightPt: format.height,
    );
    return ImagePdfResult(
      bytes: bytes,
      pageCount: sources.length,
      widthPt: format.width,
      heightPt: format.height,
      originalBytes: inputBytes,
    );
  } on ImagePdfException {
    rethrow;
  } on Object {
    _fail(ImagePdfError.outputVerificationFailed);
  }
}

typedef _ObjectRef = ({int id, int generation});
typedef _Offset = ({int start, int generation});

final _eof = RegExp(r'startxref\n(\d+)\n%%EOF\n?$');
final _block = RegExp(r'^(\d+) (\d+)$');
final _row = RegExp(r'^(\d{10}) (\d{5}) ([nf]) *$');
final _ref = RegExp(r'(\d+)\s+(\d+)\s+R\b');
final _kids = RegExp(r'/Kids\s*\[([^\]]*)\]');
final _media = RegExp(r'/MediaBox\s*\[([^\]]*)\]');
final _count = RegExp(r'/Count\s+(\d+)\b');
final _xObject = RegExp(r'/XObject\s*<<([^>]*)>>');
final _length = RegExp(r'/Length\s+(\d+)\b');
final _pageType = RegExp(r'/Type\s*/Page\b');
final _pagesType = RegExp(r'/Type\s*/Pages\b');
final _catalogType = RegExp(r'/Type\s*/Catalog\b');
final _imageType = RegExp(r'/Subtype\s*/Image\b');
final _dctFilter = RegExp(r'/Filter\s*/DCTDecode\b');

Never _invalidPdf() => _fail(ImagePdfError.outputVerificationFailed);

String _text(Uint8List bytes, int start, int end) =>
    latin1.decode(Uint8List.sublistView(bytes, start, end));

_ObjectRef _refOf(RegExpMatch match) =>
    (id: int.parse(match.group(1)!), generation: int.parse(match.group(2)!));

_ObjectRef _namedRef(String object, String name) {
  final match = RegExp('/$name\\s+(\\d+)\\s+(\\d+)\\s+R\\b').firstMatch(object);
  return match == null ? _invalidPdf() : _refOf(match);
}

/// Checks the structure **of files produced by this engine** without opening
/// user-selected PDFs or decoding unbounded streams. This is not a general
/// PDF parser. It checks the real bytes' classic xref, offsets, page tree,
/// MediaBoxes and per-page drawing/image object boundaries before export.
void verifyImagePdfStructure(
  Uint8List bytes, {
  required int pageCount,
  required double widthPt,
  required double heightPt,
}) {
  final length = bytes.lengthInBytes;
  if (length < 40 ||
      length > imagePdfMaxOutputBytes ||
      pageCount < 1 ||
      pageCount > imagePdfMaxPages ||
      !widthPt.isFinite ||
      !heightPt.isFinite ||
      !_text(bytes, 0, 9).startsWith('%PDF-1.4\n')) {
    _invalidPdf();
  }
  final tail = _eof.firstMatch(_text(bytes, math.max(0, length - 96), length));
  final xref = tail == null ? null : int.tryParse(tail.group(1)!);
  if (xref == null || xref < 10 || xref >= length || length - xref > 32768) {
    _invalidPdf();
  }
  final lines = _text(bytes, xref, length).split('\n');
  if (lines.first != 'xref') _invalidPdf();

  final offsets = <int, _Offset>{};
  final actualOffsets = <int>{};
  var line = 1;
  var trailer = '';
  while (line < lines.length) {
    if (lines[line] == 'trailer') {
      trailer = lines.skip(line + 1).join('\n');
      break;
    }
    final match = _block.firstMatch(lines[line++]);
    if (match == null) _invalidPdf();
    final first = int.parse(match.group(1)!);
    final count = int.parse(match.group(2)!);
    if (count < 1 || count > 256 || line + count > lines.length) _invalidPdf();
    for (var i = 0; i < count; i++) {
      final entry = _row.firstMatch(lines[line++]);
      if (entry == null) _invalidPdf();
      if (entry.group(3) == 'f') continue;
      final id = first + i;
      final start = int.parse(entry.group(1)!);
      final generation = int.parse(entry.group(2)!);
      if (id < 1 ||
          id > 256 ||
          start < 10 ||
          start >= xref ||
          offsets.containsKey(id) ||
          !actualOffsets.add(start) ||
          !_text(
            bytes,
            start,
            math.min(start + 32, xref),
          ).startsWith('$id $generation obj\n')) {
        _invalidPdf();
      }
      offsets[id] = (start: start, generation: generation);
    }
  }
  final order = actualOffsets.toList()..sort();
  final endOffsets = {
    for (var i = 0; i < order.length; i++)
      order[i]: i + 1 < order.length ? order[i + 1] : xref,
  };

  ({String header, int start, int limit}) lookup(_ObjectRef ref) {
    final offset = offsets[ref.id];
    if (offset == null || offset.generation != ref.generation) _invalidPdf();
    final start = offset.start;
    final limit = endOffsets[start]!;
    final header = _text(bytes, start, math.min(start + 4096, limit));
    return (header: header, start: start, limit: limit);
  }

  String verifyStream(_ObjectRef ref, {bool image = false}) {
    final object = lookup(ref);
    final marker = object.header.indexOf('stream\n');
    if (marker < 0) _invalidPdf();
    final dictionary = object.header.substring(0, marker);
    final match = _length.firstMatch(dictionary);
    final size = match == null ? 0 : int.parse(match.group(1)!);
    final data = object.start + marker + 'stream\n'.length;
    final end = data + size;
    if (size < 1 ||
        end + 10 > object.limit ||
        _text(bytes, end, end + 10) != '\nendstream') {
      _invalidPdf();
    }
    if (image &&
        (!_imageType.hasMatch(dictionary) ||
            !_dctFilter.hasMatch(dictionary) ||
            size < 4 ||
            bytes[data] != 0xff ||
            bytes[data + 1] != 0xd8 ||
            bytes[end - 2] != 0xff ||
            bytes[end - 1] != 0xd9)) {
      _invalidPdf();
    }
    return dictionary;
  }

  final catalog = lookup(_namedRef(trailer, 'Root')).header;
  if (!_catalogType.hasMatch(catalog)) _invalidPdf();
  final pageTreeRef = _namedRef(catalog, 'Pages');
  final pageTree = lookup(pageTreeRef).header;
  final count = _count.firstMatch(pageTree);
  final kids = _kids.firstMatch(pageTree);
  if (!_pagesType.hasMatch(pageTree) ||
      count == null ||
      int.parse(count.group(1)!) != pageCount ||
      kids == null) {
    _invalidPdf();
  }
  final pages = _ref.allMatches(kids.group(1)!).map(_refOf).toList();
  if (pages.length != pageCount || pages.toSet().length != pageCount) {
    _invalidPdf();
  }
  for (final page in pages) {
    final dictionary = lookup(page).header;
    final media = _media.firstMatch(dictionary);
    if (!_pageType.hasMatch(dictionary) ||
        media == null ||
        _namedRef(dictionary, 'Parent') != pageTreeRef) {
      _invalidPdf();
    }
    final box = media
        .group(1)!
        .trim()
        .split(RegExp(r'\s+'))
        .map(double.tryParse)
        .toList();
    if (box.length != 4 ||
        box.any((coord) => coord == null || !coord.isFinite) ||
        box[0] != 0 ||
        box[1] != 0 ||
        (box[2]! - widthPt).abs() > 0.03 ||
        (box[3]! - heightPt).abs() > 0.03) {
      _invalidPdf();
    }
    verifyStream(_namedRef(dictionary, 'Contents'));
    final xObjects = _xObject.firstMatch(dictionary);
    if (xObjects == null) _invalidPdf();
    final images = _ref.allMatches(xObjects.group(1)!).map(_refOf);
    if (images.length != 1) _invalidPdf();
    verifyStream(images.single, image: true);
  }
}
