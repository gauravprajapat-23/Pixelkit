// Strict same-handle PDFium worker. The application must hold the process-wide
// native lease for every use; the host fixture has exclusive process ownership.
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart' show calloc;

import 'pdfium_abi.dart' as native;

enum StrictPdfError {
  nativeUnavailable,
  workerClosed,
  malformed,
  repairedXref,
  protectedPdf,
  unsupportedInteractive,
  invalidRange,
  resourceLimit,
  importFailed,
  outputVerificationFailed,
}

final class StrictPdfException implements Exception {
  const StrictPdfException(this.code, {this.sourceNumber});

  final StrictPdfError code;

  /// One-based input position, when the error relates to a specific source.
  final int? sourceNumber;

  @override
  String toString() =>
      'StrictPdfException(${code.name}, source: $sourceNumber)';
}

final class StrictPdfRange {
  const StrictPdfRange(this.first, this.last);

  /// First and last page are inclusive, one-based positions.
  final int first;
  final int last;
}

typedef StrictPdfBox = ({double left, double bottom, double right, double top});

final class StrictPdfPageGeometry {
  const StrictPdfPageGeometry({
    required this.media,
    required this.crop,
    required this.bleed,
    required this.trim,
    required this.art,
    required this.width,
    required this.height,
    required this.quarterTurns,
  });

  final StrictPdfBox media, crop, bleed, trim, art;
  final double width, height;

  /// Clockwise quarter-turns in the native page dictionary.
  final int quarterTurns;

  bool _matches(StrictPdfPageGeometry expected) {
    bool close(double a, double b) => (a - b).abs() <= 0.01;
    bool box(StrictPdfBox a, StrictPdfBox b) =>
        close(a.left, b.left) &&
        close(a.bottom, b.bottom) &&
        close(a.right, b.right) &&
        close(a.top, b.top);
    return box(media, expected.media) &&
        box(crop, expected.crop) &&
        box(bleed, expected.bleed) &&
        box(trim, expected.trim) &&
        box(art, expected.art) &&
        close(width, expected.width) &&
        close(height, expected.height) &&
        quarterTurns == expected.quarterTurns;
  }
}

final class StrictPdfResult {
  StrictPdfResult._(Uint8List bytes, List<StrictPdfPageGeometry> pages)
    : bytes = bytes.asUnmodifiableView(),
      pages = List.unmodifiable(pages);

  final Uint8List bytes;
  final List<StrictPdfPageGeometry> pages;
  int get pageCount => pages.length;
}

/// Synchronous validation, import and output verification under one PDFium
/// lifecycle owner. An isolate alone cannot protect PDFium's process globals.
/// Application callers must retain the native platform lease until exit.
final class StrictPdfPages {
  StrictPdfPages._(this._pdfium);

  static const maxInputBytes = 32 * 1024 * 1024;
  static const maxOutputBytes = 32 * 1024 * 1024;
  static const maxSources = 8;
  static const maxPages = 40;
  static const maxPageObjects = 20000;
  static const maxJobObjects = 120000;
  static const maxFormDepth = 16;
  static const maxImageEdge = 16384;
  static const maxPageImagePixels = 64 * 1024 * 1024;
  static const maxJobImagePixels = 160 * 1024 * 1024;
  static const maxPageSidePoints = 14400.0;
  static const maxPageCoordinate = 100000.0;
  static bool _active = false;

  final native.PDFium _pdfium;
  bool _closed = false;

  /// Application callers use the pinned optional package soname. The
  /// standalone host fixture selects a hash-verified local library instead.
  /// Never derive this value from a URI, preference or user document.
  static StrictPdfPages openIsolated({required String modulePath}) {
    if (_active || modulePath.isEmpty) {
      throw const StrictPdfException(StrictPdfError.nativeUnavailable);
    }
    try {
      final library = native.PDFium(ffi.DynamicLibrary.open(modulePath));
      library.FPDF_InitLibrary();
      _active = true;
      return StrictPdfPages._(library);
    } catch (_) {
      throw const StrictPdfException(StrictPdfError.nativeUnavailable);
    }
  }

  void dispose() {
    if (_closed) return;
    _closed = true;
    try {
      _pdfium.FPDF_DestroyLibrary();
    } finally {
      _active = false;
    }
  }

  StrictPdfResult merge(List<Uint8List> sources) {
    _requireOpen();
    if (sources.isEmpty) {
      throw const StrictPdfException(StrictPdfError.invalidRange);
    }
    if (sources.length > maxSources) {
      throw const StrictPdfException(StrictPdfError.resourceLimit);
    }
    var bytes = 0;
    for (var i = 0; i < sources.length; i++) {
      if (sources[i].lengthInBytes > maxInputBytes - bytes) {
        throw StrictPdfException(
          StrictPdfError.resourceLimit,
          sourceNumber: i + 1,
        );
      }
      bytes += sources[i].lengthInBytes;
    }

    final originals = <_OpenPdf>[];
    try {
      var selectionCount = 0;
      final resources = _ResourceTally();
      for (var i = 0; i < sources.length; i++) {
        final original = _openStrict(sources[i], sourceNumber: i + 1);
        originals.add(original);
        selectionCount += original.pages.length;
        resources.add(original.totalResources);
        if (selectionCount > maxPages || !_jobLimits(resources)) {
          throw StrictPdfException(
            StrictPdfError.resourceLimit,
            sourceNumber: i + 1,
          );
        }
      }
      // Every same-handle security/xref/page check finishes before the first
      // import. No second file open or repaired-document replacement occurs.
      return _assemble([
        for (final original in originals)
          (
            source: original,
            indices: List<int>.generate(original.pages.length, (i) => i),
          ),
      ]);
    } finally {
      for (final original in originals.reversed) {
        _close(original);
      }
    }
  }

  int inspectPageCount(Uint8List source) {
    _requireOpen();
    final document = _openStrict(source, sourceNumber: 1);
    try {
      return document.pages.length;
    } finally {
      _close(document);
    }
  }

  StrictPdfResult split(Uint8List source, List<StrictPdfRange> ranges) {
    _requireOpen();
    final original = _openStrict(source, sourceNumber: 1);
    try {
      final groups = _rangeGroups(original, ranges);
      return _assemble([
        (source: original, indices: groups.expand((group) => group).toList()),
      ]);
    } finally {
      _close(original);
    }
  }

  /// Open/validate the actual source only once. Consume each verified output
  /// before allocating the next one; the caller checks aggregate output bytes.
  Future<void> splitEach(
    Uint8List source,
    List<StrictPdfRange> ranges,
    Future<void> Function(StrictPdfResult) consume,
  ) async {
    _requireOpen();
    final original = _openStrict(source, sourceNumber: 1);
    try {
      final groups = _rangeGroups(original, ranges);
      for (final group in groups) {
        await consume(_assemble([(source: original, indices: group)]));
      }
    } finally {
      _close(original);
    }
  }

  List<List<int>> _rangeGroups(_OpenPdf doc, List<StrictPdfRange> ranges) {
    if (ranges.isEmpty || ranges.length > maxPages) {
      throw const StrictPdfException(StrictPdfError.invalidRange);
    }
    var selectedCount = 0;
    final selectedResources = _ResourceTally();
    return [
      for (final range in ranges)
        () {
          if (range.first < 1 ||
              range.first > range.last ||
              range.last > doc.pages.length) {
            throw const StrictPdfException(StrictPdfError.invalidRange);
          }
          final length = range.last - range.first + 1;
          if (length > maxPages - selectedCount) {
            throw const StrictPdfException(StrictPdfError.resourceLimit);
          }
          selectedCount += length;
          final result = <int>[];
          for (var page = range.first - 1; page < range.last; page++) {
            selectedResources.add(doc.pageResources[page]);
            result.add(page);
          }
          if (!_jobLimits(selectedResources)) {
            throw const StrictPdfException(StrictPdfError.resourceLimit);
          }
          return result;
        }(),
    ];
  }

  void _requireOpen() {
    if (_closed) throw const StrictPdfException(StrictPdfError.workerClosed);
  }

  _OpenPdf _openStrict(Uint8List source, {int? sourceNumber}) {
    Never fail(StrictPdfError code) =>
        throw StrictPdfException(code, sourceNumber: sourceNumber);
    if (source.lengthInBytes > maxInputBytes) {
      fail(StrictPdfError.resourceLimit);
    }
    if (source.lengthInBytes < 32) fail(StrictPdfError.malformed);

    // PDFium retains data_buf until close. Size checks and all subsequent
    // native checks refer to this owned, unchanged view; caller path or
    // original Uint8List is not handed to the renderer/importer.
    final data = calloc<ffi.Uint8>(source.lengthInBytes);
    native.FPDF_DOCUMENT handle = ffi.nullptr;
    try {
      final owned = data.asTypedList(source.lengthInBytes)..setAll(0, source);
      if (!_hasEnvelope(owned)) fail(StrictPdfError.malformed);
      handle = _pdfium.FPDF_LoadMemDocument64(
        data.cast(),
        source.lengthInBytes,
        ffi.nullptr,
      );
      if (handle == ffi.nullptr) {
        final error = _pdfium.FPDF_GetLastError();
        fail(
          error == native.FPDF_ERR_PASSWORD || error == native.FPDF_ERR_SECURITY
              ? StrictPdfError.protectedPdf
              : StrictPdfError.malformed,
        );
      }
      // An encrypted PDF with empty user password can open successfully.
      if (_pdfium.FPDF_GetSecurityHandlerRevision(handle) != -1) {
        fail(StrictPdfError.protectedPdf);
      }
      if (_pdfium.FPDF_DocumentHasValidCrossReferenceTable(handle) == 0) {
        fail(StrictPdfError.repairedXref);
      }
      if (_pdfium.FPDF_GetFormType(handle) != 0 ||
          _pdfium.FPDF_GetSignatureCount(handle) != 0 ||
          _pdfium.FPDFDoc_GetJavaScriptActionCount(handle) != 0 ||
          _pdfium.FPDFDoc_GetAttachmentCount(handle) != 0) {
        fail(StrictPdfError.unsupportedInteractive);
      }
      final count = _pdfium.FPDF_GetPageCount(handle);
      if (count < 1) fail(StrictPdfError.malformed);
      if (count > maxPages) fail(StrictPdfError.resourceLimit);
      final pages = <StrictPdfPageGeometry>[];
      final pageResources = <_ResourceTally>[];
      final total = _ResourceTally();
      final coordinates = calloc<ffi.Float>(4);
      final imageSize = calloc<ffi.UnsignedInt>(2);
      try {
        for (var index = 0; index < count; index++) {
          final page = _pdfium.FPDF_LoadPage(handle, index);
          if (page == ffi.nullptr) fail(StrictPdfError.malformed);
          try {
            if (_pdfium.FPDFPage_GetAnnotCount(page) != 0) {
              fail(StrictPdfError.unsupportedInteractive);
            }
            final resources = _countPageResources(page, imageSize, fail);
            total.add(resources);
            if (!_jobLimits(total)) fail(StrictPdfError.resourceLimit);
            pageResources.add(resources);
            pages.add(_geometry(page, coordinates, fail));
          } finally {
            _pdfium.FPDF_ClosePage(page);
          }
        }
      } finally {
        calloc.free(coordinates);
        calloc.free(imageSize);
      }
      return _OpenPdf(handle, data, pages, pageResources, total);
    } catch (_) {
      try {
        if (handle != ffi.nullptr) _pdfium.FPDF_CloseDocument(handle);
      } finally {
        calloc.free(data);
      }
      rethrow;
    }
  }

  static bool _jobLimits(_ResourceTally resource) =>
      resource.objects <= maxJobObjects &&
      resource.imagePixels <= maxJobImagePixels;

  _ResourceTally _countPageResources(
    native.FPDF_PAGE page,
    ffi.Pointer<ffi.UnsignedInt> imageSize,
    Never Function(StrictPdfError) fail,
  ) {
    final count = _pdfium.FPDFPage_CountObjects(page);
    final budget = _ResourceTally();
    if (count < 0) fail(StrictPdfError.malformed);
    if (count > maxPageObjects) fail(StrictPdfError.resourceLimit);

    void visit(native.FPDF_PAGEOBJECT object, int depth) {
      if (object == ffi.nullptr) fail(StrictPdfError.malformed);
      if (depth > maxFormDepth || ++budget.objects > maxPageObjects) {
        fail(StrictPdfError.resourceLimit);
      }
      final type = _pdfium.FPDFPageObj_GetType(object);
      if (type <= 0) fail(StrictPdfError.malformed);
      if (type == native.FPDF_PAGEOBJ_IMAGE) {
        if (_pdfium.FPDFImageObj_GetImagePixelSize(
              object,
              imageSize,
              imageSize + 1,
            ) ==
            0) {
          fail(StrictPdfError.malformed);
        }
        final (width, height) = (imageSize[0], imageSize[1]);
        if (width < 1 || height < 1) fail(StrictPdfError.malformed);
        if (width > maxImageEdge || height > maxImageEdge) {
          fail(StrictPdfError.resourceLimit);
        }
        budget.imagePixels += width * height;
        if (budget.imagePixels > maxPageImagePixels) {
          fail(StrictPdfError.resourceLimit);
        }
      } else if (type == native.FPDF_PAGEOBJ_FORM) {
        final children = _pdfium.FPDFFormObj_CountObjects(object);
        if (children < 0) fail(StrictPdfError.malformed);
        if (children > maxPageObjects - budget.objects) {
          fail(StrictPdfError.resourceLimit);
        }
        for (var child = 0; child < children; child++) {
          visit(_pdfium.FPDFFormObj_GetObject(object, child), depth + 1);
        }
      }
    }

    for (var index = 0; index < count; index++) {
      visit(_pdfium.FPDFPage_GetObject(page, index), 0);
    }
    return budget;
  }

  StrictPdfPageGeometry _geometry(
    native.FPDF_PAGE page,
    ffi.Pointer<ffi.Float> values,
    Never Function(StrictPdfError) fail,
  ) {
    StrictPdfBox? read(_BoxReader getter) {
      final ok = getter(page, values, values + 1, values + 2, values + 3);
      if (ok == 0) return null;
      final (left, bottom, right, top) = (
        values[0],
        values[1],
        values[2],
        values[3],
      );
      final sides = [right - left, top - bottom];
      if ([
            left,
            bottom,
            right,
            top,
          ].any((coordinate) => !coordinate.isFinite) ||
          sides.any((side) => side <= 0)) {
        fail(StrictPdfError.malformed);
      }
      if ([
            left,
            bottom,
            right,
            top,
          ].any((coordinate) => coordinate.abs() > maxPageCoordinate) ||
          sides.any((side) => side > maxPageSidePoints)) {
        fail(StrictPdfError.resourceLimit);
      }
      return (left: left, bottom: bottom, right: right, top: top);
    }

    final media = read(_pdfium.FPDFPage_GetMediaBox);
    if (media == null) fail(StrictPdfError.malformed);
    final crop = read(_pdfium.FPDFPage_GetCropBox) ?? media;
    final width = _pdfium.FPDF_GetPageWidthF(page);
    final height = _pdfium.FPDF_GetPageHeightF(page);
    final turns = _pdfium.FPDFPage_GetRotation(page);
    if (!width.isFinite ||
        !height.isFinite ||
        width <= 0 ||
        height <= 0 ||
        turns < 0 ||
        turns > 3) {
      fail(StrictPdfError.malformed);
    }
    if (width > maxPageSidePoints || height > maxPageSidePoints) {
      fail(StrictPdfError.resourceLimit);
    }
    return StrictPdfPageGeometry(
      media: media,
      crop: crop,
      bleed: read(_pdfium.FPDFPage_GetBleedBox) ?? crop,
      trim: read(_pdfium.FPDFPage_GetTrimBox) ?? crop,
      art: read(_pdfium.FPDFPage_GetArtBox) ?? crop,
      width: width,
      height: height,
      quarterTurns: turns,
    );
  }

  StrictPdfResult _assemble(List<_Import> imports) {
    final selected = _ResourceTally();
    for (final job in imports) {
      for (final index in job.indices) {
        selected.add(job.source.pageResources[index]);
      }
    }
    // Repeated selections consume the budget once for every requested page.
    if (!_jobLimits(selected)) {
      throw const StrictPdfException(StrictPdfError.resourceLimit);
    }
    final target = _pdfium.FPDF_CreateNewDocument();
    if (target == ffi.nullptr) {
      throw const StrictPdfException(StrictPdfError.importFailed);
    }
    final expected = <StrictPdfPageGeometry>[];
    final Uint8List output;
    try {
      for (final job in imports) {
        final indices = calloc<ffi.Int>(job.indices.length);
        try {
          for (var i = 0; i < job.indices.length; i++) {
            indices[i] = job.indices[i];
          }
          final ok = _pdfium.FPDF_ImportPagesByIndex(
            target,
            job.source.handle,
            indices,
            job.indices.length,
            expected.length,
          );
          if (ok == 0) {
            throw const StrictPdfException(StrictPdfError.importFailed);
          }
          expected.addAll(job.indices.map((index) => job.source.pages[index]));
        } finally {
          calloc.free(indices);
        }
      }
      output = _save(target);
    } finally {
      _pdfium.FPDF_CloseDocument(target);
    }

    _OpenPdf proof;
    try {
      proof = _openStrict(output);
    } on StrictPdfException {
      throw const StrictPdfException(StrictPdfError.outputVerificationFailed);
    }
    try {
      if (proof.pages.length != expected.length) {
        throw const StrictPdfException(StrictPdfError.outputVerificationFailed);
      }
      for (var i = 0; i < expected.length; i++) {
        if (!proof.pages[i]._matches(expected[i])) {
          throw const StrictPdfException(
            StrictPdfError.outputVerificationFailed,
          );
        }
      }
      return StrictPdfResult._(output, proof.pages);
    } finally {
      _close(proof);
    }
  }

  Uint8List _save(native.FPDF_DOCUMENT target) {
    final bytes = BytesBuilder(copy: true);
    var hitLimit = false;
    var failed = false;
    final record = calloc<native.FPDF_FILEWRITE_>();
    final callback = ffi.NativeCallable<_WriteBlock>.isolateLocal((
      ffi.Pointer<native.FPDF_FILEWRITE_> _,
      ffi.Pointer<ffi.Void> data,
      int size,
    ) {
      if (size > maxOutputBytes - bytes.length) {
        hitLimit = true;
        return 0;
      }
      if (size == 0) return 1;
      if (size < 0 || data == ffi.nullptr) {
        failed = true;
        return 0;
      }
      try {
        // PDFium owns the callback pointer and only lends it for this call.
        bytes.add(data.cast<ffi.Uint8>().asTypedList(size));
        return 1;
      } catch (_) {
        failed = true;
        return 0;
      }
    }, exceptionalReturn: 0);
    try {
      record.ref
        ..version = 1
        ..WriteBlock = callback.nativeFunction;
      final ok = _pdfium.FPDF_SaveAsCopy(
        target,
        record,
        native.FPDF_NO_INCREMENTAL,
      );
      if (hitLimit) {
        throw const StrictPdfException(StrictPdfError.resourceLimit);
      }
      if (ok == 0 || failed || bytes.isEmpty) {
        throw const StrictPdfException(StrictPdfError.outputVerificationFailed);
      }
      return bytes.takeBytes();
    } finally {
      callback.close();
      calloc.free(record);
    }
  }

  void _close(_OpenPdf opened) {
    try {
      _pdfium.FPDF_CloseDocument(opened.handle);
    } finally {
      calloc.free(opened.data);
    }
  }
}

typedef _WriteBlock = ffi.Int Function(
  ffi.Pointer<native.FPDF_FILEWRITE_>,
  ffi.Pointer<ffi.Void>,
  ffi.UnsignedLong,
);

typedef _BoxReader = int Function(
  native.FPDF_PAGE,
  ffi.Pointer<ffi.Float>,
  ffi.Pointer<ffi.Float>,
  ffi.Pointer<ffi.Float>,
  ffi.Pointer<ffi.Float>,
);

typedef _Import = ({_OpenPdf source, List<int> indices});

final class _ResourceTally {
  int objects = 0;
  int imagePixels = 0;

  void add(_ResourceTally other) {
    objects += other.objects;
    imagePixels += other.imagePixels;
  }
}

final class _OpenPdf {
  const _OpenPdf(
    this.handle,
    this.data,
    this.pages,
    this.pageResources,
    this.totalResources,
  );

  final native.FPDF_DOCUMENT handle;
  final ffi.Pointer<ffi.Uint8> data;
  final List<StrictPdfPageGeometry> pages;
  final List<_ResourceTally> pageResources;
  final _ResourceTally totalResources;
}

final _pdfHeader = RegExp(r'^%PDF-(1\.[0-7]|2\.0)\s');
final _pdfTrailer = RegExp(r'startxref\s+(\d+)\s+%%EOF\s*$');
final _xrefTable = RegExp(r'^xref\s+\d+\s+\d+\s');
final _xrefObject = RegExp(r'^\d+\s+\d+\s+obj\b');
final _xrefType = RegExp(r'/Type\s*/XRef\b');

bool _hasEnvelope(Uint8List pdf) {
  final length = pdf.lengthInBytes;
  if (length < 32) return false;
  String text(int from, int to) =>
      latin1.decode(Uint8List.sublistView(pdf, from, to));
  if (!_pdfHeader.hasMatch(text(0, 16))) return false;
  final match = _pdfTrailer.firstMatch(
    text(math.max(0, length - 4096), length),
  );
  final offset = match == null ? null : int.tryParse(match.group(1)!);
  if (offset == null || offset < 9 || offset >= length - 12) return false;
  final block = text(offset, math.min(length, offset + 4096));
  return _xrefTable.hasMatch(block) ||
      (_xrefObject.hasMatch(block) &&
          _xrefType.hasMatch(block.split('stream').first));
}
