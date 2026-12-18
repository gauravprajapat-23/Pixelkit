import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/files/file_export.dart';
import '../../core/files/file_input.dart';
import '../../core/jobs/job_scheduler.dart';
import '../../core/history/app_export_history.dart';
import '../compressor/compressor_engine.dart';
import '../converter/converter_engine.dart';
import '../filters/filter_engine.dart';
import '../geometry/geometry_controls.dart';
import '../geometry/geometry_engine.dart';
import '../resizer/resize_engine.dart';
import '../passport/passport_engine.dart';
import '../passport/passport_controls.dart';
import '../watermark/watermark_engine.dart';
import '../watermark/watermark_text.dart';

enum PhotoTool {
  compressor(
    'Image Compressor',
    'Make your image smaller',
    'Compress image',
    'Cancel compression',
    'Compression',
    'compressed',
    'image-compressor',
  ),
  resizer(
    'Image Resizer',
    'Resize to exact pixels',
    'Resize image',
    'Cancel resize',
    'Resize',
    'resized',
    'image-resizer',
  ),
  converter(
    'Image Converter',
    'Convert to another format',
    'Convert image',
    'Cancel conversion',
    'Conversion',
    'converted',
    'image-converter',
  ),
  crop(
    'Crop Photo',
    'Crop to the frame you want',
    'Crop image',
    'Cancel crop',
    'Crop',
    'cropped',
    'crop-photo',
  ),
  rotate(
    'Rotate & Flip',
    'Rotate or mirror your photo',
    'Apply transforms',
    'Cancel adjustment',
    'Adjustment',
    'rotated',
    'rotate-flip',
  ),
  watermark(
    'Watermark',
    'Add a text or photo watermark',
    'Apply watermark',
    'Cancel watermark',
    'Watermark',
    'watermarked',
    'watermark',
  ),
  filter(
    'Photo Filters',
    'Adjust the look of your photo',
    'Apply filter',
    'Cancel filter',
    'Filter',
    'filtered',
    'photo-filters',
  ),
  passport(
    'Passport Photo',
    'Arrange a print sheet',
    'Create print sheet',
    'Cancel print sheet',
    'Print sheet',
    'print-sheet',
    'passport-photo',
  );

  const PhotoTool(
    this.title,
    this.headline,
    this.action,
    this.cancel,
    this.operation,
    this.filenameSuffix,
    this.id,
  );
  final String title, headline, action, cancel, operation, filenameSuffix, id;
}

/// In-memory proof of one verified staged result. Its identity alone is useful:
/// it has no source, destination, settings, names or timestamps to export.
final class PhotoVerifiedResultReceipt {
  PhotoVerifiedResultReceipt._();
}

/// An optional navigator owned by the host route, not by the editor or codec.
/// Back, Save and Share never call [onBrowseTools].
class PhotoResultNavigationScope extends InheritedWidget {
  const PhotoResultNavigationScope({
    super.key,
    required super.child,
    required this.onVerified,
    required this.onBrowseTools,
  });

  final void Function(PhotoVerifiedResultReceipt receipt) onVerified;
  final void Function(
    BuildContext editorContext,
    PhotoVerifiedResultReceipt receipt,
  )
  onBrowseTools;

  @override
  bool updateShouldNotify(PhotoResultNavigationScope oldWidget) =>
      onVerified != oldWidget.onVerified ||
      onBrowseTools != oldWidget.onBrowseTools;
}

/// Real image import, codec and verified save. Catalog release is gated on
/// sharing, persistence and device acceptance.
class PhotoEditorScreen extends StatefulWidget {
  const PhotoEditorScreen({
    super.key,
    required this.tool,
    this.input = const FileInput(),
    this.export = const FileExport(),
    this.history,
  });

  final PhotoTool tool;
  final FileInput input;
  final FileExport export;
  final AppExportHistory? history;
  @override
  State<PhotoEditorScreen> createState() => _PhotoEditorState();
}

typedef _PhotoMetrics = ({
  int width,
  int height,
  int originalBytes,
  int outputBytes,
  String mimeType,
  String extension,
  bool colorProfileRemoved,
  bool flattenedTransparency,
  bool? targetMet,
  String? note,
});
typedef _WatermarkWork = ({
  WatermarkOptions options,
  String? overlayPath,
  Uint8List? textPng,
});

// Each adopted output needs stable identity for Save and Browse. Dart records
// do not guarantee identity across optimizer allocations.
final class _Outcome {
  _Outcome({required this.result, required this.stage});

  final _PhotoMetrics result;
  final StagedExport stage;
}

typedef _EncodedPhoto = ({_PhotoMetrics metrics, Uint8List bytes});

Future<_EncodedPhoto> _photoWorker(String path, Object options) =>
    Isolate.run(() async {
      final bytes = await File(path).readAsBytes();
      if (options is ResizeOptions) {
        final resized = resizeImage(bytes, options);
        return (
          bytes: resized.bytes,
          metrics: (
            width: resized.width,
            height: resized.height,
            originalBytes: resized.originalBytes,
            outputBytes: resized.outputBytes,
            mimeType: resized.mimeType,
            extension: resized.extension,
            colorProfileRemoved: resized.colorProfileRemoved,
            flattenedTransparency: false,
            targetMet: null,
            note: null,
          ),
        );
      }
      if (options is ConversionOptions) {
        final converted = convertImage(bytes, options);
        return (
          bytes: converted.bytes,
          metrics: (
            width: converted.width,
            height: converted.height,
            originalBytes: converted.originalBytes,
            outputBytes: converted.outputBytes,
            mimeType: converted.mimeType,
            extension: converted.extension,
            colorProfileRemoved: converted.colorProfileRemoved,
            flattenedTransparency: converted.transparencyFlattened,
            targetMet: null,
            note: null,
          ),
        );
      }
      if (options is GeometryCrop || options is GeometryRotation) {
        final geometry = options is GeometryCrop
            ? cropImage(bytes, options)
            : rotateFlipImage(bytes, options as GeometryRotation);
        return (
          bytes: geometry.bytes,
          metrics: (
            width: geometry.width,
            height: geometry.height,
            originalBytes: geometry.originalBytes,
            outputBytes: geometry.outputBytes,
            mimeType: geometry.mimeType,
            extension: geometry.extension,
            colorProfileRemoved: geometry.colorProfileRemoved,
            flattenedTransparency: false,
            targetMet: null,
            note: null,
          ),
        );
      }
      if (options is FilterSettings) {
        final filtered = filterPhoto(bytes, options);
        return (
          bytes: filtered.bytes,
          metrics: (
            width: filtered.width,
            height: filtered.height,
            originalBytes: filtered.originalBytes,
            outputBytes: filtered.outputBytes,
            mimeType: filtered.mimeType,
            extension: filtered.extension,
            colorProfileRemoved: filtered.colorProfileRemoved,
            flattenedTransparency: false,
            targetMet: null,
            note: null,
          ),
        );
      }
      if (options is _WatermarkWork) {
        final logo =
            options.textPng ?? await File(options.overlayPath!).readAsBytes();
        final marked = watermarkImage(bytes, logo, options.options);
        return (
          bytes: marked.bytes,
          metrics: (
            width: marked.width,
            height: marked.height,
            originalBytes: marked.originalBytes,
            outputBytes: marked.outputBytes,
            mimeType: marked.mimeType,
            extension: marked.extension,
            colorProfileRemoved: marked.colorProfileRemoved,
            flattenedTransparency: false,
            targetMet: null,
            note: null,
          ),
        );
      }
      if (options is PassportOptions) {
        final sheet = renderPassportSheet(bytes, options);
        return (
          bytes: sheet.bytes,
          metrics: (
            width: sheet.width,
            height: sheet.height,
            originalBytes: sheet.originalBytes,
            outputBytes: sheet.outputBytes,
            mimeType: sheet.mimeType,
            extension: sheet.extension,
            colorProfileRemoved: sheet.colorProfileRemoved,
            flattenedTransparency: false,
            targetMet: null,
            note: sheet.sourceUpscaled
                ? 'Some pixels were enlarged. Use a sharper original if detail looks soft.'
                : '300 DPI PNG. Print at actual size (100%).',
          ),
        );
      }
      final compressed = compressImage(bytes, options as CompressionOptions);
      return (
        bytes: compressed.bytes,
        metrics: (
          width: compressed.width,
          height: compressed.height,
          originalBytes: compressed.originalBytes,
          outputBytes: compressed.outputBytes,
          mimeType: compressed.mimeType,
          extension: compressed.extension,
          colorProfileRemoved: compressed.colorProfileRemoved,
          flattenedTransparency: false,
          targetMet: compressed.targetMet,
          note: null,
        ),
      );
    });

Future<ResizeDimensions> _inspectInWorker(String path) =>
    Isolate.run(() async => inspectResizeImage(await File(path).readAsBytes()));

Future<GeometryPreview> _geometryInWorker(String path) =>
    Isolate.run(() async => geometryPreview(await File(path).readAsBytes()));

Future<GeometryPreview> _initialFilterThumb(String path) =>
    Isolate.run(() async {
      final initial = previewPhotoFilter(
        await File(path).readAsBytes(),
        const FilterSettings(filter: PhotoFilter.original),
      );
      return GeometryPreview(
        sourceWidth: initial.sourceWidth,
        sourceHeight: initial.sourceHeight,
        width: initial.width,
        height: initial.height,
        pngBytes: initial.originalPngBytes,
      );
    });

Future<Uint8List> _filterThumb(Uint8List thumb, FilterSettings settings) =>
    Isolate.run(() => previewPhotoFilter(thumb, settings).filteredPngBytes);

enum _WatermarkMode { text, photo }

class _PhotoEditorState extends State<PhotoEditorScreen> {
  final _scheduler = JobScheduler(maxQueued: 0);
  final _target = TextEditingController();
  final _width = TextEditingController();
  final _height = TextEditingController();
  ResizeDimensions? _sourceSize;
  ResizeAxis _editedAxis = ResizeAxis.width;
  bool _locked = true;
  bool get _resizing => widget.tool == PhotoTool.resizer;
  bool get _converting => widget.tool == PhotoTool.converter;
  bool get _cropping => widget.tool == PhotoTool.crop;
  bool get _rotating => widget.tool == PhotoTool.rotate;
  bool get _geometry => _cropping || _rotating;
  bool get _passport => widget.tool == PhotoTool.passport;
  final _printWidth = TextEditingController();
  final _printHeight = TextEditingController();
  final _printCopies = TextEditingController(text: '1');
  PassportSheet _sheet = PassportSheet.fourBySix;
  bool get _filtering => widget.tool == PhotoTool.filter;
  bool get _watermarking => widget.tool == PhotoTool.watermark;
  PhotoFilter _filter = PhotoFilter.original;
  int _intensity = 100;
  bool _showBefore = false;
  Timer? _filterTimer;
  int _filterRevision = 0;
  bool _filterRunning = false;
  bool _filterQueued = false;
  bool _filterUpdating = false;
  Uint8List? _filterPreview;
  final _watermarkText = TextEditingController();
  ImportedImage? _overlay;
  _WatermarkMode _watermarkMode = _WatermarkMode.text;
  WatermarkPosition _position = WatermarkPosition.bottomRight;
  double _opacity = .75;
  double _watermarkScale = .30;
  GeometryPreview? _geometryPreview;
  GeometryCrop? _crop;
  GeometryRotation _rotation = const GeometryRotation(quarterTurns: 0);
  int _geometryRevision = 0;
  CompressionFormat _format = CompressionFormat.webp;
  bool _allowWhite = false;
  static const _formats = {
    CompressionFormat.jpeg: 'JPEG',
    CompressionFormat.png: 'PNG',
    CompressionFormat.webp: 'WebP',
  };
  ImportedImage? _image;
  bool _picking = false;
  bool _saving = false;
  bool _gallery = false;
  bool _localOption = false;
  double _quality = 80;
  String? _problem;
  String? _saved;
  _Outcome? _result;
  JobHandle<_Outcome>? _job;
  PhotoVerifiedResultReceipt? _resultReceipt;
  PhotoVerifiedResultReceipt? _browseCommitted;
  _Outcome? _savedResult;
  bool _browsePending = false;

  void _invalidateResultNavigation() => _resultReceipt = null;

  bool get _isCurrent => mounted && ModalRoute.of(context)?.isCurrent == true;

  PhotoResultNavigationScope? _navigation() =>
      context.getInheritedWidgetOfExactType<PhotoResultNavigationScope>();

  bool _canBrowse(_Outcome outcome, PhotoVerifiedResultReceipt receipt) =>
      _isCurrent &&
      !_busy &&
      !_filterUpdating &&
      identical(_result, outcome) &&
      identical(_resultReceipt, receipt) &&
      !identical(_browseCommitted, receipt);

  Future<void> _browseTools(
    _Outcome outcome,
    PhotoVerifiedResultReceipt receipt,
  ) async {
    if (_browsePending ||
        !_canBrowse(outcome, receipt) ||
        _navigation() == null) {
      return;
    }
    setState(() => _browsePending = true);
    try {
      if (!identical(_savedResult, outcome)) {
        var resolved = false;
        final discard = await showDialog<bool>(
          context: context,
          builder: (dialogContext) {
            void resolve(bool value) {
              if (resolved || ModalRoute.of(dialogContext)?.isCurrent != true) {
                return;
              }
              resolved = true;
              Navigator.of(dialogContext).pop(value);
            }

            return AlertDialog(
              title: const Text('Discard unsaved result?'),
              content: const Text(
                'Leaving this editor discards the unsaved result. '
                'Your original file stays unchanged.',
              ),
              actions: [
                TextButton(
                  onPressed: () => resolve(false),
                  child: const Text('Keep editing'),
                ),
                FilledButton(
                  onPressed: () => resolve(true),
                  child: const Text('Discard and browse'),
                ),
              ],
            );
          },
        );
        if (discard != true) return;
      }
      if (!mounted || !_canBrowse(outcome, receipt)) return;
      final navigator = _navigation();
      if (navigator == null) return;
      // Commit this one gesture synchronously before asking the host to leave.
      _browseCommitted = receipt;
      navigator.onBrowseTools(context, receipt);
    } finally {
      if (mounted) setState(() => _browsePending = false);
    }
  }

  bool get _busy => _picking || _saving || _job != null;

  Future<void> _releaseInput(ImportedImage image) =>
      _ignore(widget.input.release(image));
  Future<void> _releaseOutput(StagedExport stage) =>
      _ignore(widget.export.release(stage));

  static Future<void> _ignore(Future<void> future) async {
    try {
      await future;
    } on Exception {
      /* Startup reaps obsolete app-owned cache. */
    }
  }

  @override
  void dispose() {
    final image = _image;
    final overlay = _overlay;
    final result = _result;
    if (_picking) unawaited(_ignore(widget.input.cancel()));
    _filterTimer?.cancel();
    _watermarkText.dispose();
    _printWidth.dispose();
    _printHeight.dispose();
    _printCopies.dispose();
    _target.dispose();
    _width.dispose();
    _height.dispose();
    // An in-flight worker keeps the source until it has stopped reading it.
    unawaited(() async {
      await _scheduler.close();
      if (image != null) await _releaseInput(image);
      if (overlay != null) await _releaseInput(overlay);
      if (result != null && !_saving) await _releaseOutput(result.stage);
      // _process owns any unadopted stage returned by a finishing job.
    }());
    super.dispose();
  }

  Future<void> _pick({bool local = false}) async {
    if (_busy) return;
    setState(() {
      _picking = true;
      _problem = null;
      _localOption = false;
    });
    try {
      final image = await widget.input.pickImage(localOnly: local);
      if (image == null) return;
      if (!mounted) {
        await _releaseInput(image);
        return;
      }
      if (image.width * image.height > compressorMaxPixels ||
          image.width > 8192 ||
          image.height > 8192) {
        setState(() => _problem = 'Choose an image up to 12 megapixels.');
        await _releaseInput(image);
        return;
      }
      ResizeDimensions? dimensions;
      GeometryPreview? preview;
      if (_resizing || _geometry || _filtering) {
        try {
          if (_geometry || _filtering) {
            preview = _filtering
                ? await _initialFilterThumb(image.path)
                : await _geometryInWorker(image.path);
            dimensions = (
              width: preview.sourceWidth,
              height: preview.sourceHeight,
            );
          } else {
            dimensions = await _inspectInWorker(image.path);
          }
        } on Exception {
          await _releaseInput(image);
          if (mounted) {
            setState(
              () => _problem = 'This image could not be read. Choose a still JPEG, PNG or WebP.',
            );
          }
          return;
        }
        if (!mounted) {
          await _releaseInput(image);
          return;
        }
      }
      final previous = _image;
      final output = _result;
      setState(() {
        _image = image;
        _sourceSize = dimensions;
        _geometryPreview = preview;
        _resetControls();
        _result = null;
        _savedResult = null;
        _gallery = false;
        _saved = null;
      });
      if (previous != null) await _releaseInput(previous);
      if (output != null) await _releaseOutput(output.stage);
    } on FileInputFailure catch (failure) {
      if (mounted) {
        setState(() {
          _problem = failure.message;
          _localOption = failure.canChooseLocal;
        });
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _pickOverlay({bool local = false}) async {
    if (_busy) return;
    setState(() {
      _picking = true;
      _problem = null;
      _localOption = false;
      _overlayLocal = false;
    });
    try {
      final next = await widget.input.pickImage(localOnly: local);
      if (next == null) return;
      if (!mounted) {
        await _releaseInput(next);
        return;
      }
      final previous = _overlay;
      setState(() {
        _overlay = next;
        _invalidateResultNavigation();
      });
      if (previous != null) await _releaseInput(previous);
    } on FileInputFailure catch (failure) {
      if (mounted) {
        setState(() {
          _problem = failure.message;
          _overlayLocal = failure.canChooseLocal;
        });
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  bool _overlayLocal = false;

  void _scheduleFilterPreview() {
    final preview = _geometryPreview;
    _filterTimer?.cancel();
    ++_filterRevision;
    if (preview == null || _filter == PhotoFilter.original || _intensity == 0) {
      setState(() {
        _filterUpdating = false;
        _filterQueued = false;
        _filterPreview = preview?.pngBytes;
      });
      return;
    }
    setState(() => _filterUpdating = true);
    _filterTimer = Timer(
      const Duration(milliseconds: 170),
      _refreshFilterPreview,
    );
  }

  Future<void> _refreshFilterPreview() async {
    final preview = _geometryPreview;
    if (!mounted || preview == null || !_filterUpdating) return;
    if (_filterRunning) {
      _filterQueued = true;
      return;
    }
    _filterRunning = true;
    _filterQueued = false;
    final revision = _filterRevision;
    final settings = FilterSettings(filter: _filter, intensity: _intensity);
    try {
      final rendered = await _filterThumb(preview.pngBytes, settings);
      if (mounted && revision == _filterRevision) {
        setState(() {
          _filterPreview = rendered;
          _filterUpdating = false;
        });
      }
    } on Object {
      if (mounted && revision == _filterRevision) {
        setState(() {
          _filterPreview = null;
          _filterUpdating = false;
        });
      }
    } finally {
      _filterRunning = false;
      if (mounted && _filterQueued) {
        _filterQueued = false;
        unawaited(_refreshFilterPreview());
      }
    }
  }

  void _resetControls() {
    _invalidateResultNavigation();
    _geometryRevision++;
    ++_filterRevision;
    _filterTimer?.cancel();
    _filterQueued = false;
    _filterUpdating = false;
    _filter = PhotoFilter.original;
    _intensity = 100;
    _showBefore = false;
    _filterPreview = _filtering ? _geometryPreview?.pngBytes : null;
    _watermarkMode = _WatermarkMode.text;
    _watermarkText.clear();
    _position = WatermarkPosition.bottomRight;
    _opacity = .75;
    _watermarkScale = .30;
    _overlayLocal = false;
    _printWidth.clear();
    _printHeight.clear();
    _printCopies.text = '1';
    _sheet = PassportSheet.fourBySix;
    _rotation = const GeometryRotation(quarterTurns: 0);
    final preview = _geometryPreview;
    _crop = preview == null
        ? null
        : GeometryCrop(
            x: 0,
            y: 0,
            width: preview.sourceWidth,
            height: preview.sourceHeight,
          );
    _quality = _converting ? 90 : 80;
    _allowWhite = false;
    _format = _image?.mimeType == 'image/webp'
        ? CompressionFormat.png
        : CompressionFormat.webp;
    _target.clear();
    _locked = true;
    _editedAxis = ResizeAxis.width;
    final source = _sourceSize;
    _width.text = source?.width.toString() ?? '';
    _height.text = source?.height.toString() ?? '';
  }

  ResizeDimensions _requestedDimensions() {
    final original = _sourceSize!;
    return resolveResizeDimensions(
      sourceWidth: original.width,
      sourceHeight: original.height,
      width: int.tryParse(_width.text) ?? 0,
      height: int.tryParse(_height.text) ?? 0,
      aspectLocked: _locked,
      editedAxis: _editedAxis,
    );
  }

  void _editSize(ResizeAxis axis) {
    setState(() {
      _editedAxis = axis;
      _invalidateResultNavigation();
      _problem = null;
      if (!_locked) return;
      try {
        final next = _requestedDimensions();
        if (axis == ResizeAxis.width) {
          _height.text = next.height.toString();
        } else {
          _width.text = next.width.toString();
        }
      } on ResizeException {
        // An incomplete field is normal while typing; validate on submission.
        (axis == ResizeAxis.width ? _height : _width).clear();
      }
    });
  }

  Future<void> _process() async {
    final source = _image;
    if (_busy || source == null) return;
    // Keep the previous staged output saveable, but never make it a fresh
    // completion if this rerun fails, is cancelled, or is rejected on input.
    if (_resultReceipt != null) setState(_invalidateResultNavigation);
    FocusScope.of(context).unfocus();
    final Object options;
    if (_resizing) {
      try {
        final size = _requestedDimensions();
        options = ResizeOptions(width: size.width, height: size.height);
      } on ResizeException {
        setState(
          () => _problem = 'Enter valid width and height. Maximum 8,192 px per side and about 12 megapixels total.',
        );
        return;
      }
    } else if (_cropping) {
      final crop = _crop;
      if (crop == null) return;
      options = crop;
    } else if (_rotating) {
      options = _rotation;
    } else if (_passport) {
      final printOptions = PassportOptions(
        photoWidthMm:
            double.tryParse(_printWidth.text.replaceAll(',', '.')) ?? 0,
        photoHeightMm:
            double.tryParse(_printHeight.text.replaceAll(',', '.')) ?? 0,
        copies: int.tryParse(_printCopies.text) ?? 0,
        sheet: _sheet,
      );
      try {
        planPassportSheet(printOptions);
      } on PassportException {
        setState(
          () => _problem = 'Enter positive photo dimensions and a number of copies that fit the selected sheet.',
        );
        return;
      }
      options = printOptions;
    } else if (_filtering) {
      options = FilterSettings(filter: _filter, intensity: _intensity);
    } else if (_watermarking) {
      final watermark = WatermarkOptions(
        position: _position,
        opacity: _opacity,
        widthFraction: _watermarkScale,
      );
      final direction = Directionality.of(context);
      final logo = _overlay;
      if (_watermarkMode == _WatermarkMode.photo) {
        if (logo == null) {
          setState(() => _problem = 'Choose a photo watermark first.');
          return;
        }
        options = (options: watermark, overlayPath: logo.path, textPng: null);
      } else {
        final text = _watermarkText.text;
        if (text.trim().isEmpty) {
          setState(() => _problem = 'Enter a short text watermark first.');
          return;
        }
        // Only the platform glyph raster is prepared on the UI isolate.
        // Full photo decoding, compositing and verification stay in a worker.
        options = (options: watermark, text: text, direction: direction);
      }
    } else if (_converting) {
      options = ConversionOptions(
        format: _format,
        quality: _quality.round(),
        jpegMatte: _allowWhite ? ConversionMatte.white : null,
      );
    } else {
      final inputTarget = _target.text.trim();
      final kb = int.tryParse(inputTarget);
      if (inputTarget.isNotEmpty && (kb == null || kb < 1 || kb > 32768)) {
        setState(
          () => _problem =
              'Enter a target from 1 to 32,768 KB, or leave it blank.',
        );
        return;
      }
      options = CompressionOptions(
        quality: _quality.round(),
        targetBytes: kb == null ? null : kb * 1024,
      );
    }
    final path = source.path; // Capture only sendable data in the worker.
    final store = widget.export;
    final job = _scheduler.submit<_Outcome>((context) async {
      if (await File(path).length() > compressorMaxInputBytes) {
        throw const JobException(JobFailureCode.invalidInput);
      }
      final _EncodedPhoto result;
      try {
        final Object workerOptions;
        if (options case (
          options: final WatermarkOptions mark,
          text: final String label,
          direction: final TextDirection direction,
        )) {
          final raster = await renderWatermarkText(label, direction: direction);
          context.checkpoint();
          workerOptions = (options: mark, overlayPath: null, textPng: raster);
        } else {
          workerOptions = options;
        }
        result = await _photoWorker(path, workerOptions);
      } on CompressionException catch (error) {
        throw JobException(switch (error.code) {
          CompressionError.unsupportedFormat ||
          CompressionError.unsupportedImage => JobFailureCode.unsupported,
          CompressionError.outputVerificationFailed =>
            JobFailureCode.verificationFailed,
          _ => JobFailureCode.invalidInput,
        });
      } on ResizeException catch (error) {
        throw JobException(switch (error.code) {
          ResizeError.unsupportedFormat ||
          ResizeError.unsupportedImage => JobFailureCode.unsupported,
          ResizeError.outputVerificationFailed =>
            JobFailureCode.verificationFailed,
          _ => JobFailureCode.invalidInput,
        });
      } on ConversionException catch (error) {
        throw JobException(switch (error.code) {
          ConversionError.unsupportedFormat ||
          ConversionError.unsupportedImage => JobFailureCode.unsupported,
          ConversionError.matteRequired => JobFailureCode.consentRequired,
          ConversionError.outputVerificationFailed =>
            JobFailureCode.verificationFailed,
          _ => JobFailureCode.invalidInput,
        });
      } on GeometryException catch (error) {
        // Geometry options are bounded in the editor and revalidated in the worker.
        throw JobException(switch (error.code) {
          GeometryError.unsupportedFormat ||
          GeometryError.unsupportedImage => JobFailureCode.unsupported,
          GeometryError.outputVerificationFailed =>
            JobFailureCode.verificationFailed,
          _ => JobFailureCode.invalidInput,
        });
      } on WatermarkTextException {
        throw const JobException(JobFailureCode.invalidInput);
      } on WatermarkException {
        throw const JobException(JobFailureCode.invalidInput);
      } on PassportException {
        throw const JobException(JobFailureCode.invalidInput);
      }
      context.checkpoint();
      final stage = await store.allocate();
      try {
        context.checkpoint();
        await File(stage.path).writeAsBytes(result.bytes, flush: true);
        context.checkpoint();
        // Publishing here is a scoped private preview, not a user file write.
        // Seal the synchronous handoff to avoid leaking an orphaned output.
        context.beginCommit();
        return _Outcome(result: result.metrics, stage: stage);
      } catch (_) {
        await store.release(stage);
        rethrow;
      }
    });
    setState(() {
      _job = job;
      _problem = null;
      _localOption = false;
    });
    final outcome = await job.result;
    if (!mounted) {
      if (outcome case JobSuccess<_Outcome>(:final value)) {
        await _ignore(store.release(value.stage));
      }
      return;
    }
    final navigation = _isCurrent ? _navigation() : null;
    final receipt = outcome is JobSuccess<_Outcome> && navigation != null
        ? PhotoVerifiedResultReceipt._()
        : null;
    final previous = _result;
    setState(() {
      _job = null;
      switch (outcome) {
        case JobSuccess<_Outcome>(:final value):
          _result = value;
          _resultReceipt = receipt;
          _browseCommitted = null;
          _savedResult = null;
          _gallery = false;
          _saved = null;
        case JobCancelled<_Outcome>():
          _problem =
              '${widget.tool.operation} cancelled. Your original is unchanged.';
        case JobFailure<_Outcome>(:final code):
          _problem = switch (code) {
            JobFailureCode.unsupported =>
              'Choose a still JPEG, standard PNG or WebP image.',
            JobFailureCode.consentRequired => 'This image is transparent. Allow a white background or choose PNG or WebP.',
            JobFailureCode.invalidInput =>
              _watermarking
                  ? 'Use a readable photo watermark or shorten the text to two lines.'
                  : 'This image could not be processed. Try a smaller file.',
            _ => 'Could not create an output. Check free space or try a different image.',
          };
      }
    });
    if (outcome is JobSuccess<_Outcome>) {
      if (receipt != null) navigation!.onVerified(receipt);
      if (previous != null) await _ignore(store.release(previous.stage));
      if (!mounted) return;
      try {
        final available = await widget.export.canSaveToGallery(
          mimeType: outcome.value.result.mimeType,
        );
        if (mounted && identical(_result, outcome.value)) {
          setState(() => _gallery = available);
        }
      } on FileExportFailure {
        // Keep explicit "Save image" via the system destination picker.
      }
    }
  }

  Future<void> _save({bool gallery = false}) async {
    final output = _result;
    if (_busy || output == null) return;
    final operationId =
        '${output.stage.token}_${DateTime.now().microsecondsSinceEpoch}';
    setState(() {
      _saving = true;
      _problem = null;
    });
    try {
      final save = gallery ? widget.export.saveToGallery : widget.export.save;
      final destination = await save(
        output.stage,
        displayName:
            'PixelKit-${widget.tool.filenameSuffix}.${output.result.extension}',
        mimeType: output.result.mimeType,
      );
      if (destination != null) {
        if (mounted && identical(_result, output)) {
          setState(() {
            _saved = 'Saved as ${destination.displayName}';
            _savedResult = output;
          });
        }
        final history = widget.history;
        if (history != null) {
          try {
            await history.recordVerified(
              operationId: operationId,
              toolId: widget.tool.id,
              destination: destination,
            );
          } on Exception {
            if (mounted) {
              setState(
                () => _problem =
                    'File saved, but it could not be added to History.',
              );
            }
          }
        }
      }
    } on FileExportFailure catch (failure) {
      if (mounted) setState(() => _problem = failure.message);
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      } else {
        await _releaseOutput(output.stage);
      }
    }
  }

  Future<void> _share() async {
    final output = _result;
    if (_busy || output == null) return;
    setState(() {
      _saving = true;
      _problem = null;
    });
    try {
      await widget.export.share(
        output.stage,
        displayName:
            'PixelKit-${widget.tool.filenameSuffix}.${output.result.extension}',
        mimeType: output.result.mimeType,
      );
    } on FileExportFailure catch (failure) {
      if (mounted) setState(() => _problem = failure.message);
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      } else {
        await _releaseOutput(output.stage);
      }
    }
  }

  static String _size(int bytes) =>
      bytes < 1024 ? '$bytes B' : '${(bytes / 1024).toStringAsFixed(1)} KB';

  Widget _buildFilterControls() {
    final preview = _geometryPreview;
    final image = _showBefore ? preview?.pngBytes : _filterPreview;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (image != null && (_showBefore || !_filterUpdating))
          SizedBox(
            height: 190,
            child: Image.memory(
              image,
              fit: BoxFit.contain,
              semanticLabel: _showBefore ? 'Before filter' : 'Filter preview',
            ),
          )
        else if (_filterUpdating)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 24),
            child: LinearProgressIndicator(
              semanticsLabel: 'Updating filter preview',
            ),
          )
        else
          const Text(
            'The preview could not be prepared. Apply the filter to check the result.',
          ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Show original'),
          value: _showBefore,
          onChanged: _busy ? null : (v) => setState(() => _showBefore = v),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final filter in PhotoFilter.values)
              ChoiceChip(
                selected: _filter == filter,
                label: Text(
                  '${filter.name[0].toUpperCase()}${filter.name.substring(1)}',
                ),
                onSelected: _busy
                    ? null
                    : (_) {
                        setState(() {
                          _filter = filter;
                          _invalidateResultNavigation();
                          _showBefore = false;
                        });
                        _scheduleFilterPreview();
                      },
              ),
          ],
        ),
        Text('Intensity: $_intensity%'),
        Slider(
          min: 0,
          max: 100,
          divisions: 100,
          value: _intensity.toDouble(),
          label: '$_intensity%',
          onChanged: _busy || _filter == PhotoFilter.original
              ? null
              : (v) {
                  setState(() {
                    _intensity = v.round();
                    _invalidateResultNavigation();
                    _showBefore = false;
                  });
                  _scheduleFilterPreview();
                },
          semanticFormatterCallback: (value) =>
              'Intensity ${value.round()} percent',
        ),
      ],
    );
  }

  static String _positionLabel(WatermarkPosition value) {
    final name = value.name.replaceAllMapped(
      RegExp(r'[A-Z]'),
      (m) => ' ${m[0]!.toLowerCase()}',
    );
    return '${name[0].toUpperCase()}${name.substring(1)}';
  }

  Widget _buildWatermarkControls() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text('Watermark type'),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          ChoiceChip(
            selected: _watermarkMode == _WatermarkMode.text,
            label: const Text('Text watermark'),
            onSelected: _busy
                ? null
                : (_) => setState(() {
                    _watermarkMode = _WatermarkMode.text;
                    _invalidateResultNavigation();
                    _problem = null;
                  }),
          ),
          ChoiceChip(
            selected: _watermarkMode == _WatermarkMode.photo,
            label: const Text('Photo watermark'),
            onSelected: _busy
                ? null
                : (_) => setState(() {
                    _watermarkMode = _WatermarkMode.photo;
                    _invalidateResultNavigation();
                    _problem = null;
                  }),
          ),
        ],
      ),
      if (_watermarkMode == _WatermarkMode.text)
        TextField(
          controller: _watermarkText,
          enabled: !_busy,
          maxLength: 120,
          maxLines: 2,
          onChanged: (_) => setState(_invalidateResultNavigation),
          decoration: const InputDecoration(labelText: 'Watermark text'),
        )
      else ...[
        OutlinedButton(
          onPressed: _busy ? null : _pickOverlay,
          child: Text(
            _overlay == null
                ? 'Choose watermark photo'
                : 'Change watermark photo',
          ),
        ),
        if (_overlayLocal)
          TextButton(
            onPressed: _busy ? null : () => _pickOverlay(local: true),
            child: const Text('Choose a local watermark file'),
          ),
        if (_overlay case final overlay?)
          Text(
            overlay.displayName,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
      ],
      const SizedBox(height: 8),
      const Text('Position'),
      DropdownButton<WatermarkPosition>(
        value: _position,
        isExpanded: true,
        items: [
          for (final p in WatermarkPosition.values)
            DropdownMenuItem(value: p, child: Text(_positionLabel(p))),
        ],
        onChanged: _busy
            ? null
            : (p) {
                if (p != null) {
                  setState(() {
                    _position = p;
                    _invalidateResultNavigation();
                  });
                }
              },
      ),
      Text('Opacity: ${(_opacity * 100).round()}%'),
      Slider(
        min: .05,
        max: 1,
        divisions: 95,
        value: _opacity,
        onChanged: _busy
            ? null
            : (v) => setState(() {
                _opacity = v;
                _invalidateResultNavigation();
              }),
        semanticFormatterCallback: (v) =>
            'Opacity ${(v * 100).round()} percent',
      ),
      Text('Size: ${(_watermarkScale * 100).round()}% of image width'),
      Slider(
        min: .10,
        max: .75,
        divisions: 65,
        value: _watermarkScale,
        onChanged: _busy
            ? null
            : (v) => setState(() {
                _watermarkScale = v;
                _invalidateResultNavigation();
              }),
        semanticFormatterCallback: (v) =>
            'Watermark size ${(v * 100).round()} percent',
      ),
      const Text(
        'Apply to preview the watermark. Your original stays unchanged.',
      ),
    ],
  );

  Widget _qualityControl() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Quality: ${_quality.round()}%'),
      Slider(
        value: _quality,
        min: 1,
        max: 100,
        divisions: 99,
        label: '${_quality.round()}%',
        onChanged: _busy
            ? null
            : (v) => setState(() {
                _quality = v;
                _invalidateResultNavigation();
              }),
        semanticFormatterCallback: (v) => 'Quality ${v.round()} percent',
      ),
    ],
  );

  Widget _sizeField(
    String label,
    TextEditingController control,
    ResizeAxis axis,
  ) => TextField(
    controller: control,
    enabled: !_busy,
    keyboardType: TextInputType.number,
    textInputAction: axis == ResizeAxis.width
        ? TextInputAction.next
        : TextInputAction.done,
    inputFormatters: [
      FilteringTextInputFormatter.digitsOnly,
      LengthLimitingTextInputFormatter(5),
    ],
    onChanged: (_) => _editSize(axis),
    decoration: InputDecoration(labelText: label),
  );

  @override
  Widget build(BuildContext context) {
    final image = _image;
    final output = _result;
    final navigation = context
        .dependOnInheritedWidgetOfExactType<PhotoResultNavigationScope>();
    final resultReceipt = navigation == null ? null : _resultReceipt;
    final png = image?.mimeType == 'image/png';
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: Text(widget.tool.title)),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text(
                widget.tool.headline,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              const Text(
                'JPEG, PNG and WebP. Processing stays on your device.',
              ),
              const SizedBox(height: 16),
              OutlinedButton(
                onPressed: _busy ? null : _pick,
                child: Text(
                  image == null ? 'Choose photo' : 'Choose another photo',
                ),
              ),
              if (_localOption)
                TextButton(
                  onPressed: _busy ? null : () => _pick(local: true),
                  child: const Text('Choose a local file'),
                ),
              if (_picking) const LinearProgressIndicator(),
              if (image != null) ...[
                const SizedBox(height: 16),
                Text(
                  image.displayName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                Text('Original · ${_size(image.byteCount)}'),
                if (_sourceSize case final source?)
                  Text(
                    'Original dimensions · ${source.width} × ${source.height} px',
                  ),
                const SizedBox(height: 8),
                if (_filtering)
                  _buildFilterControls()
                else if (!_geometry)
                  _ImagePreview(path: image.path, label: 'Original image')
                else if (_geometryPreview case final preview?)
                  if (_cropping)
                    CropControls(
                      key: ValueKey(_geometryRevision),
                      preview: preview,
                      enabled: !_busy,
                      onChanged: (value) => setState(() {
                        _crop = value;
                        _invalidateResultNavigation();
                        _problem = null;
                      }),
                    )
                  else
                    RotationControls(
                      preview: preview,
                      value: _rotation,
                      enabled: !_busy,
                      onChanged: (value) => setState(() {
                        _rotation = value;
                        _invalidateResultNavigation();
                        _problem = null;
                      }),
                    ),
                const SizedBox(height: 16),
                if (_passport)
                  PassportControls(
                    width: _printWidth,
                    height: _printHeight,
                    copies: _printCopies,
                    sheet: _sheet,
                    enabled: !_busy,
                    onSheet: (value) => setState(() {
                      _sheet = value;
                      _invalidateResultNavigation();
                      _problem = null;
                    }),
                    onEdit: () => setState(() {
                      _problem = null;
                      _invalidateResultNavigation();
                    }),
                  )
                else if (_watermarking)
                  _buildWatermarkControls()
                else if (_resizing) ...[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Lock aspect ratio'),
                    value: _locked,
                    onChanged: _busy
                        ? null
                        : (value) {
                            setState(() {
                              _locked = value;
                              _invalidateResultNavigation();
                            });
                            if (value) _editSize(_editedAxis);
                          },
                  ),
                  _sizeField('Width (px)', _width, ResizeAxis.width),
                  const SizedBox(height: 10),
                  _sizeField('Height (px)', _height, ResizeAxis.height),
                  const SizedBox(height: 8),
                  Text(
                    png
                        ? 'PNG stays lossless. The original file stays unchanged.'
                        : 'JPEG and WebP are re-encoded. The original file stays unchanged.',
                  ),
                ] else if (_converting) ...[
                  const Text('Output format'),
                  DropdownButton<CompressionFormat>(
                    value: _format,
                    isExpanded: true,
                    items: [
                      for (final format in _formats.entries)
                        DropdownMenuItem(
                          value: format.key,
                          child: Text(format.value),
                        ),
                    ],
                    onChanged: _busy
                        ? null
                        : (value) {
                            if (value != null) {
                              setState(() {
                                _format = value;
                                _invalidateResultNavigation();
                                _allowWhite = false;
                                _problem = null;
                              });
                            }
                          },
                  ),
                  Text(switch (_format) {
                    CompressionFormat.jpeg => 'JPEG uses lossy compression and cannot keep transparency.',
                    CompressionFormat.webp =>
                      'WebP uses lossy compression and keeps transparency.',
                    CompressionFormat.png => 'PNG preserves pixels and transparency without lossy compression.',
                  }),
                  if (_format == CompressionFormat.jpeg)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Allow white background'),
                      subtitle: const Text(
                        'Replace transparency with white if this image needs it.',
                      ),
                      value: _allowWhite,
                      onChanged: _busy
                          ? null
                          : (value) => setState(() {
                              _allowWhite = value;
                              _invalidateResultNavigation();
                              _problem = null;
                            }),
                    ),
                  if (_format != CompressionFormat.png) _qualityControl(),
                ] else if (!_geometry && !_filtering) ...[
                  if (png)
                    const Text(
                      'PNG is compressed without changing image quality.',
                    )
                  else ...[
                    _qualityControl(),
                  ],
                  TextField(
                    controller: _target,
                    enabled: !_busy,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    onChanged: (_) => setState(_invalidateResultNavigation),
                    decoration: const InputDecoration(
                      labelText: 'Target size in KB (optional)',
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          _resetControls();
                          _problem = null;
                        }),
                  child: const Text('Reset settings'),
                ),
                if (_job == null)
                  FilledButton(
                    onPressed: _busy || (_cropping && _crop == null)
                        ? null
                        : _process,
                    child: Text(widget.tool.action),
                  )
                else ...[
                  const LinearProgressIndicator(),
                  TextButton(
                    onPressed: () {
                      if (_job?.cancel() == true) {
                        setState(
                          () => _problem =
                              'Cancelling after the current codec step…',
                        );
                      }
                    },
                    child: Text(widget.tool.cancel),
                  ),
                ],
              ],
              if (_problem != null && output == null)
                Semantics(liveRegion: true, child: Text(_problem!)),
              if (output != null) ...[
                const SizedBox(height: 24),
                Text(
                  'Result',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                Text(
                  '${output.result.width} × ${output.result.height} · ${_size(output.result.outputBytes)} · ${output.result.extension.toUpperCase()}',
                ),
                if (output.result.targetMet == false)
                  const Text(
                    'Could not reach the requested size. This is the smallest result found.',
                  ),
                if (widget.tool == PhotoTool.compressor &&
                    output.result.outputBytes >= output.result.originalBytes)
                  const Text('This result is not smaller than your original.'),
                if (output.result.note case final note?) Text(note),
                if (output.result.flattenedTransparency)
                  const Text(
                    'Transparency was replaced with a white background.',
                  ),
                if (output.result.colorProfileRemoved)
                  const Text(
                    'The original color profile was removed; colors may appear different.',
                  ),
                _ImagePreview(
                  path: output.stage.path,
                  label: switch (widget.tool) {
                    PhotoTool.resizer => 'Resized image',
                    PhotoTool.compressor => 'Compressed image',
                    PhotoTool.converter => 'Converted image',
                    PhotoTool.crop => 'Cropped image',
                    PhotoTool.rotate => 'Transformed image',
                    PhotoTool.watermark => 'Watermarked image',
                    PhotoTool.filter => 'Filtered image',
                    PhotoTool.passport => 'Printable photo sheet',
                  },
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: _busy ? null : _save,
                  child: Text(_saving ? 'Saving…' : 'Save image'),
                ),
                if (_gallery)
                  OutlinedButton(
                    onPressed: _busy ? null : () => _save(gallery: true),
                    child: const Text('Save to gallery'),
                  ),
                OutlinedButton(
                  onPressed: _busy ? null : _share,
                  child: const Text('Share image'),
                ),
                if (_problem != null)
                  Semantics(liveRegion: true, child: Text(_problem!)),
                if (_saved != null)
                  Semantics(liveRegion: true, child: Text(_saved!)),
                if (resultReceipt != null)
                  TextButton(
                    onPressed:
                        !_browsePending && _canBrowse(output, resultReceipt)
                        ? () => _browseTools(output, resultReceipt)
                        : null,
                    child: const Text('Browse tools'),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ImagePreview extends StatelessWidget {
  const _ImagePreview({required this.path, required this.label});
  final String path, label;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(16),
    child: SizedBox(
      height: 180,
      width: double.infinity,
      child: Image.file(
        File(path),
        semanticLabel: label,
        cacheHeight: 480,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) =>
            const Center(child: Text('Preview unavailable')),
      ),
    ),
  );
}
