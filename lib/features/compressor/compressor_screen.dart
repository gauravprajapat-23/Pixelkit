import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/files/file_export.dart';
import '../../core/files/file_input.dart';
import '../../core/jobs/job_scheduler.dart';
import '../../core/history/app_export_history.dart';
import 'compressor_engine.dart';

/// Real image import, codec and verified save. Catalog release is gated on
/// sharing, persistence and device acceptance.
class CompressorScreen extends StatefulWidget {
  const CompressorScreen({
    super.key,
    this.input = const FileInput(),
    this.export = const FileExport(),
    this.history,
  });

  final FileInput input;
  final FileExport export;
  final AppExportHistory? history;
  @override
  State<CompressorScreen> createState() => _CompressorScreenState();
}

typedef _Outcome = ({CompressionResult result, StagedExport stage});

Future<CompressionResult> _compressInWorker(
  String path,
  CompressionOptions options,
) => Isolate.run(() async {
  final bytes = await File(path).readAsBytes();
  return compressImage(bytes, options);
});

class _CompressorScreenState extends State<CompressorScreen> {
  final _scheduler = JobScheduler(maxQueued: 0);
  final _target = TextEditingController();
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
    final result = _result;
    final job = _job;
    if (_picking) unawaited(_ignore(widget.input.cancel()));
    _target.dispose();
    // An in-flight worker keeps the source until it has stopped reading it.
    unawaited(() async {
      await _scheduler.close();
      if (image != null) await _releaseInput(image);
      if (result != null && !_saving) await _releaseOutput(result.stage);
      if (job != null) {
        final end = await job.result;
        if (end is JobSuccess<_Outcome>) await _releaseOutput(end.value.stage);
      }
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
      final previous = _image;
      final output = _result;
      setState(() {
        _image = image;
        _result = null;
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

  Future<void> _process() async {
    final source = _image;
    if (_busy || source == null) return;
    final inputTarget = _target.text.trim();
    final kb = int.tryParse(inputTarget);
    if (inputTarget.isNotEmpty && (kb == null || kb < 1 || kb > 32768)) {
      setState(
        () =>
            _problem = 'Enter a target from 1 to 32,768 KB, or leave it blank.',
      );
      return;
    }
    final options = CompressionOptions(
      quality: _quality.round(),
      targetBytes: kb == null ? null : kb * 1024,
    );
    final path = source.path; // Capture only sendable data in the worker.
    final store = widget.export;
    final job = _scheduler.submit<_Outcome>((context) async {
      if (await File(path).length() > compressorMaxInputBytes) {
        throw const JobException(JobFailureCode.invalidInput);
      }
      final result = await _compressInWorker(path, options)
          .onError<CompressionException>((e, _) {
            throw JobException(switch (e.code) {
              CompressionError.unsupportedFormat ||
              CompressionError.unsupportedImage => JobFailureCode.unsupported,
              CompressionError.outputVerificationFailed =>
                JobFailureCode.verificationFailed,
              _ => JobFailureCode.invalidInput,
            });
          });
      context.checkpoint();
      final stage = await store.allocate();
      try {
        context.checkpoint();
        await File(stage.path).writeAsBytes(result.bytes, flush: true);
        context.checkpoint();
        // Publishing here is a scoped private preview, not a user file write.
        // Seal the synchronous handoff to avoid leaking an orphaned output.
        context.beginCommit();
        return (result: result, stage: stage);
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
    if (!mounted) return;
    final previous = _result;
    setState(() {
      _job = null;
      switch (outcome) {
        case JobSuccess<_Outcome>(:final value):
          _result = value;
          _gallery = false;
          _saved = null;
        case JobCancelled<_Outcome>():
          _problem = 'Compression cancelled. Your original is unchanged.';
        case JobFailure<_Outcome>(:final code):
          _problem = switch (code) {
            JobFailureCode.unsupported =>
              'Choose a still JPEG, standard PNG or WebP image.',
            JobFailureCode.invalidInput =>
              'This image could not be processed. Try a smaller file.',
            _ => 'Could not create an output. Check free space or try a different image.',
          };
      }
    });
    if (outcome is JobSuccess<_Outcome>) {
      if (previous != null) await _releaseOutput(previous.stage);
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
        displayName: 'PixelKit-compressed.${output.result.extension}',
        mimeType: output.result.mimeType,
      );
      if (destination != null) {
        if (mounted) {
          setState(() => _saved = 'Saved as ${destination.displayName}');
        }
        final history = widget.history;
        if (history != null) {
          try {
            await history.recordVerified(
              operationId: operationId,
              toolId: 'image-compressor',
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
        displayName: 'PixelKit-compressed.${output.result.extension}',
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

  @override
  Widget build(BuildContext context) {
    final image = _image;
    final output = _result;
    final png = image?.mimeType == 'image/png';
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('Image Compressor')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text(
                'Make your image smaller',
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
                const SizedBox(height: 8),
                _ImagePreview(path: image.path, label: 'Original image'),
                const SizedBox(height: 16),
                if (png)
                  const Text(
                    'PNG is compressed without changing image quality.',
                  )
                else ...[
                  Text('Quality: ${_quality.round()}%'),
                  Slider(
                    value: _quality,
                    min: 1,
                    max: 100,
                    divisions: 99,
                    label: '${_quality.round()}%',
                    onChanged: _busy
                        ? null
                        : (v) => setState(() => _quality = v),
                    semanticFormatterCallback: (value) =>
                        'Quality ${value.round()} percent',
                  ),
                ],
                TextField(
                  controller: _target,
                  enabled: !_busy,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(
                    labelText: 'Target size in KB (optional)',
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          _quality = 80;
                          _target.clear();
                          _problem = null;
                        }),
                  child: const Text('Reset settings'),
                ),
                if (_job == null)
                  FilledButton(
                    onPressed: _busy ? null : _process,
                    child: const Text('Compress image'),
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
                    child: const Text('Cancel compression'),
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
                  '${output.result.width} × ${output.result.height} · ${_size(output.result.outputBytes)}',
                ),
                if (output.result.targetMet == false)
                  const Text(
                    'Could not reach the requested size. This is the smallest result found.',
                  ),
                if (output.result.outputBytes >= output.result.originalBytes)
                  const Text('This result is not smaller than your original.'),
                if (output.result.colorProfileRemoved)
                  const Text(
                    'The original color profile was removed; colors may appear different.',
                  ),
                _ImagePreview(
                  path: output.stage.path,
                  label: 'Compressed image',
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
