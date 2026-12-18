import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/files/file_export.dart';
import '../../core/files/file_input.dart';
import '../../core/history/app_export_history.dart';
import '../../core/jobs/job_scheduler.dart';
import 'image_pdf_engine.dart';

const _maximumImages = imagePdfMaxPages;
const _maximumSourceBytes = imagePdfMaxInputBytes;
typedef ImagePdfWorker = Future<ImagePdfResult> Function(
  List<String> paths,
  ImagePdfSettings settings,
);

typedef _Result = ({StagedExport file, int pages, int bytes});

Future<ImagePdfResult> _runInWorker(
  List<String> paths,
  ImagePdfSettings settings,
) => Isolate.run(() async {
  final sources = <Uint8List>[];
  var total = 0;
  for (final path in paths) {
    final file = File(path);
    final length = await file.length();
    if (length < 1 || total + length > _maximumSourceBytes) {
      throw const JobException(JobFailureCode.invalidInput);
    }
    final bytes = await file.readAsBytes();
    total += bytes.length;
    if (total > _maximumSourceBytes) {
      throw const JobException(JobFailureCode.invalidInput);
    }
    sources.add(bytes);
  }
  return makeImagesPdf(sources, settings);
});

class ImagePdfScreen extends StatefulWidget {
  const ImagePdfScreen({
    super.key,
    this.input = const FileInput(),
    this.export = const FileExport(),
    this.history,
    this.worker = _runInWorker,
  });
  final FileInput input;
  final FileExport export;
  final AppExportHistory? history;
  final ImagePdfWorker worker;

  @override
  State<ImagePdfScreen> createState() => _ImagePdfScreenState();
}

class _ImagePdfScreenState extends State<ImagePdfScreen> {
  final _photos = <ImportedImage>[];
  final _jobs = JobScheduler(maxQueued: 0);
  final _margin = TextEditingController(text: '10');
  ImagePdfPageSize _size = ImagePdfPageSize.a4;
  bool _landscape = false;
  bool _picking = false;
  bool _exporting = false;
  bool _cancelling = false;
  bool _offerLocal = false;
  JobHandle<_Result>? _job;
  _Result? _result;
  String? _problem;
  String? _saved;
  bool get _busy => _picking || _job != null || _exporting;

  static const _sizes = {
    ImagePdfPageSize.a4: 'A4',
    ImagePdfPageSize.letter: 'Letter',
    ImagePdfPageSize.a5: 'A5',
  };

  static Future<void> _bestEffort(Future<void> action) async {
    try {
      await action;
    } on Exception {
      // App-owned artifacts expire even when a platform cleanup failed.
    }
  }

  void _dropResult() {
    final old = _result;
    _result = null;
    _saved = null;
    if (old != null) unawaited(_bestEffort(widget.export.release(old.file)));
  }

  @override
  void dispose() {
    final files = List.of(_photos);
    final result = _result;
    final job = _job;
    final exporting = _exporting;
    final input = widget.input;
    final store = widget.export;
    if (_picking) unawaited(_bestEffort(input.cancel()));
    _margin.dispose();
    unawaited(() async {
      await _jobs.close();
      for (final image in files) {
        await _bestEffort(input.release(image));
      }
      if (result != null && !exporting) {
        await _bestEffort(store.release(result.file));
      }
      if (job != null) {
        final end = await job.result;
        if (end is JobSuccess<_Result>) {
          await _bestEffort(store.release(end.value.file));
        }
      }
    }());
    super.dispose();
  }

  Future<void> _add({bool local = false}) async {
    if (_busy || _photos.length >= _maximumImages) return;
    setState(() {
      _picking = true;
      _problem = null;
      _offerLocal = false;
    });
    try {
      final added = await widget.input.pickImages(
        localOnly: local,
        limit: _maximumImages - _photos.length,
      );
      if (added == null || added.isEmpty) return;
      final total = [
        ..._photos,
        ...added,
      ].fold<int>(0, (sum, f) => sum + f.byteCount);
      final tokens = [..._photos, ...added].map((f) => f.token).toSet();
      final valid =
          _photos.length + added.length <= _maximumImages &&
          tokens.length == _photos.length + added.length &&
          total <= _maximumSourceBytes;
      if (!mounted || !valid) {
        final active = _photos.map((f) => f.token).toSet();
        for (final item in added.where(
          (item) => !active.contains(item.token),
        )) {
          await _bestEffort(widget.input.release(item));
        }
        if (mounted) {
          setState(
            () => _problem = 'Use up to 8 images and 32 MB combined. The previous selection was kept.',
          );
        }
        return;
      }
      setState(() {
        _photos.addAll(added);
        _dropResult();
      });
    } on FileInputFailure catch (e) {
      if (mounted) {
        setState(() {
          _problem = e.message;
          _offerLocal = e.canChooseLocal;
        });
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _change(VoidCallback action) => setState(() {
    action();
    _problem = null;
    _dropResult();
  });

  void _move(int from, int to) => _change(() {
    _photos.insert(to, _photos.removeAt(from));
  });

  void _remove(int index) {
    final old = _photos[index];
    _change(() => _photos.removeAt(index));
    unawaited(_bestEffort(widget.input.release(old)));
  }

  Future<void> _buildPdf() async {
    if (_busy || _photos.isEmpty) return;
    FocusScope.of(context).unfocus();
    final margin = double.tryParse(_margin.text.replaceAll(',', '.'));
    if (margin == null || !margin.isFinite || margin < 0 || margin > 50) {
      setState(() => _problem = 'Enter a margin from 0 to 50 mm.');
      return;
    }
    final paths = _photos.map((f) => f.path).toList(growable: false);
    final options = ImagePdfSettings(
      pageSize: _size,
      marginMm: margin,
      landscape: _landscape,
    );
    final export = widget.export;
    final worker = widget.worker;
    final job = _jobs.submit<_Result>((context) async {
      final ImagePdfResult data;
      try {
        data = await worker(paths, options);
      } on ImagePdfException catch (e) {
        throw JobException(switch (e.code) {
          ImagePdfError.unsupportedImage ||
          ImagePdfError.unsupportedFormat => JobFailureCode.unsupported,
          ImagePdfError.outputVerificationFailed =>
            JobFailureCode.verificationFailed,
          _ => JobFailureCode.invalidInput,
        });
      }
      context.checkpoint();
      final stage = await export.allocate();
      try {
        context.checkpoint();
        await File(stage.path).writeAsBytes(data.bytes, flush: true);
        context.checkpoint();
        context.beginCommit();
        return (file: stage, pages: data.pageCount, bytes: data.outputBytes);
      } catch (_) {
        await export.release(stage);
        rethrow;
      }
    });
    setState(() {
      _job = job;
      _cancelling = false;
      _problem = null;
    });
    final outcome = await job.result;
    if (!mounted) return;
    setState(() {
      _job = null;
      _cancelling = false;
      switch (outcome) {
        case JobSuccess<_Result>(:final value):
          _dropResult();
          _result = value;
        case JobCancelled<_Result>():
          _problem = 'PDF creation cancelled. Your photos are unchanged.';
        case JobFailure<_Result>(:final code):
          _problem = switch (code) {
            JobFailureCode.unsupported =>
              'Use still JPEG, standard PNG or WebP photos.',
            JobFailureCode.invalidInput => 'Some photos or page settings could not be used. Try fewer or smaller photos.',
            _ => 'Could not create a verified PDF. Check available storage and try again.',
          };
      }
    });
  }

  Future<void> _deliver({required bool share}) async {
    final output = _result;
    if (_busy || output == null) return;
    setState(() {
      _exporting = true;
      _problem = null;
    });
    final export = widget.export;
    const name = 'PixelKit-images.pdf';
    const mimeType = 'application/pdf';
    try {
      if (share) {
        await export.share(output.file, displayName: name, mimeType: mimeType);
      } else {
        final destination = await export.save(
          output.file,
          displayName: name,
          mimeType: mimeType,
        );
        if (destination != null) {
          if (mounted) {
            setState(() => _saved = 'Saved as ${destination.displayName}');
          }
          try {
            await widget.history?.recordVerified(
              operationId:
                  '${output.file.token}_${DateTime.now().microsecondsSinceEpoch}',
              toolId: 'images-to-pdf',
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
    } on FileExportFailure catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } finally {
      if (mounted) {
        setState(() => _exporting = false);
      } else {
        await _bestEffort(export.release(output.file));
      }
    }
  }

  Widget _firstPagePreview() {
    final (portraitW, portraitH) = switch (_size) {
      ImagePdfPageSize.a4 => (210.0, 297.0),
      ImagePdfPageSize.letter => (215.9, 279.4),
      ImagePdfPageSize.a5 => (148.0, 210.0),
    };
    final (width, height) = _landscape
        ? (portraitH, portraitW)
        : (portraitW, portraitH);
    final margin = (double.tryParse(_margin.text.replaceAll(',', '.')) ?? 10)
        .clamp(0, 50);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('First page layout'),
        const SizedBox(height: 8),
        Center(
          child: SizedBox(
            width: 150,
            height: 150 * height / width,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0xffffffff),
                border: Border.all(
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
              ),
              child: Padding(
                padding: EdgeInsets.all(150 * margin / width),
                child: Image.file(
                  File(_photos.first.path),
                  key: ValueKey(_photos.first.token),
                  fit: BoxFit.contain,
                  cacheWidth: 300,
                  semanticLabel: 'First page photo layout',
                  errorBuilder: (_, _, _) =>
                      const Icon(Icons.image_not_supported_outlined),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _photoCard(int index) {
    final photo = _photos[index];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                SizedBox(
                  height: 52,
                  width: 52,
                  child: Image.file(
                    File(photo.path),
                    fit: BoxFit.cover,
                    cacheWidth: 160,
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) =>
                        const Icon(Icons.image_not_supported_outlined),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text('Page ${index + 1} · ${photo.displayName}'),
                ),
              ],
            ),
            Wrap(
              children: [
                IconButton(
                  icon: const Icon(Icons.arrow_upward),
                  tooltip: 'Move page ${index + 1} up',
                  onPressed: _busy || index == 0
                      ? null
                      : () => _move(index, index - 1),
                ),
                IconButton(
                  icon: const Icon(Icons.arrow_downward),
                  tooltip: 'Move page ${index + 1} down',
                  onPressed: _busy || index == _photos.length - 1
                      ? null
                      : () => _move(index, index + 1),
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline),
                  tooltip: 'Remove page ${index + 1}',
                  onPressed: _busy ? null : () => _remove(index),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(title: const Text('Images to PDF')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Text(
              'One photo per page',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            const Text(
              'Choose up to 8 photos, arrange the order, and save one PDF. Photos fit inside the margins and are saved as JPEG inside the PDF, up to 180 DPI.',
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: _busy || _photos.length == _maximumImages
                  ? null
                  : _add,
              child: Text(_photos.isEmpty ? 'Choose photos' : 'Add photos'),
            ),
            if (_offerLocal)
              TextButton(
                onPressed: _busy ? null : () => _add(local: true),
                child: const Text('Choose local photos'),
              ),
            if (_picking) const LinearProgressIndicator(),
            for (var i = 0; i < _photos.length; i++) ...[
              const SizedBox(height: 8),
              _photoCard(i),
            ],
            if (_photos.isNotEmpty) ...[
              const SizedBox(height: 16),
              const Text('Page size'),
              DropdownButton<ImagePdfPageSize>(
                value: _size,
                isExpanded: true,
                items: [
                  for (final option in _sizes.entries)
                    DropdownMenuItem(
                      value: option.key,
                      child: Text(option.value),
                    ),
                ],
                onChanged: _busy
                    ? null
                    : (v) {
                        if (v != null) _change(() => _size = v);
                      },
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Landscape'),
                value: _landscape,
                onChanged: _busy ? null : (v) => _change(() => _landscape = v),
              ),
              TextField(
                controller: _margin,
                enabled: !_busy,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
                  LengthLimitingTextInputFormatter(5),
                ],
                decoration: const InputDecoration(labelText: 'Margin (mm)'),
                onChanged: (_) => _change(() {}),
              ),
              const SizedBox(height: 12),
              _firstPagePreview(),
              const SizedBox(height: 12),
              if (_job != null) ...[
                const LinearProgressIndicator(),
                if (_cancelling) const _CancellationNotice(),
                TextButton(
                  onPressed: _cancelling
                      ? null
                      : () {
                          if (_job?.cancel() == true) {
                            setState(() => _cancelling = true);
                          }
                        },
                  child: const Text('Cancel PDF'),
                ),
              ] else
                FilledButton(
                  onPressed: _busy ? null : _buildPdf,
                  child: const Text('Create PDF'),
                ),
            ],
            if (_problem != null)
              Semantics(liveRegion: true, child: Text(_problem!)),
            if (_result case final result?) ...[
              const SizedBox(height: 16),
              Text('PDF ready', style: Theme.of(context).textTheme.titleLarge),
              Text(
                '${result.pages} pages · ${_sizes[_size]} · ${(result.bytes / 1024).toStringAsFixed(1)} KB',
              ),
              FilledButton(
                onPressed: _busy ? null : () => _deliver(share: false),
                child: const Text('Save PDF'),
              ),
              OutlinedButton(
                onPressed: _busy ? null : () => _deliver(share: true),
                child: const Text('Share PDF'),
              ),
              if (_saved != null)
                Semantics(liveRegion: true, child: Text(_saved!)),
            ],
          ],
        ),
      ),
    ),
  );
}

class _CancellationNotice extends StatelessWidget {
  const _CancellationNotice();
  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: const Text(
      'Cancelling… waiting for the current processing step to finish.',
    ),
  );
}
