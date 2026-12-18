import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:material_ui/material_ui.dart';

import '../../core/files/file_export.dart';
import '../../core/history/app_export_history.dart';
import '../../core/jobs/job_scheduler.dart';
import 'qr_generator_engine.dart';

typedef _RenderedQr = ({StagedExport stage, int pixels, int bytes});

Future<QrGeneratorResult> _makeQr(String text, int pixels) =>
    Isolate.run(() => generateQrCode(text, QrGeneratorOptions(sizePx: pixels)));

class QrGeneratorScreen extends StatefulWidget {
  const QrGeneratorScreen({
    super.key,
    this.export = const FileExport(),
    this.history,
  });
  final FileExport export;
  final AppExportHistory? history;

  @override
  State<QrGeneratorScreen> createState() => _QrGeneratorScreenState();
}

class _QrGeneratorScreenState extends State<QrGeneratorScreen> {
  final _text = TextEditingController();
  final _jobs = JobScheduler(maxConcurrent: 1, maxQueued: 0);
  int _pixels = 512;
  _RenderedQr? _result;
  JobHandle<_RenderedQr>? _job;
  bool _exporting = false;
  bool _gallery = false;
  String? _problem;
  String? _saved;

  bool get _busy => _job != null || _exporting;

  static Future<void> _release(FileExport export, StagedExport stage) async {
    try {
      await export.release(stage);
    } on Exception {
      // The app discards old private stages on startup.
    }
  }

  void _drop() {
    final prior = _result;
    _result = null;
    _gallery = false;
    _saved = null;
    if (prior != null) unawaited(_release(widget.export, prior.stage));
  }

  @override
  void dispose() {
    _text.dispose();
    final export = widget.export;
    final result = _result;
    final active = _job;
    final exporting = _exporting;
    unawaited(() async {
      await _jobs.close();
      if (result != null && !exporting) await _release(export, result.stage);
      if (active != null) {
        final outcome = await active.result;
        if (outcome is JobSuccess<_RenderedQr>) {
          await _release(export, outcome.value.stage);
        }
      }
    }());
    super.dispose();
  }

  Future<void> _generate() async {
    if (_busy) return;
    final input = _text.text;
    if (input.trim().isEmpty) {
      setState(() => _problem = 'Enter text or a link first.');
      return;
    }
    if (utf8.encode(input).length > qrMaxPayloadBytes) {
      setState(
        () => _problem =
            'This is too long for one code. Use up to $qrMaxPayloadBytes UTF-8 bytes.',
      );
      return;
    }
    FocusScope.of(context).unfocus();
    final export = widget.export;
    final pixels = _pixels;
    final job = _jobs.submit<_RenderedQr>((context) async {
      final QrGeneratorResult code;
      try {
        code = await _makeQr(input, pixels);
      } on QrGeneratorException catch (e) {
        throw JobException(switch (e.code) {
          QrGeneratorError.unsupportedText => JobFailureCode.unsupported,
          QrGeneratorError.outputVerificationFailed =>
            JobFailureCode.verificationFailed,
          _ => JobFailureCode.invalidInput,
        });
      }
      context.checkpoint();
      final stage = await export.allocate();
      try {
        context.checkpoint();
        await File(stage.path).writeAsBytes(code.bytes, flush: true);
        context.checkpoint();
        context.beginCommit();
        return (stage: stage, pixels: code.width, bytes: code.bytes.length);
      } catch (_) {
        await export.release(stage);
        rethrow;
      }
    });
    setState(() {
      _job = job;
      _problem = null;
    });
    final outcome = await job.result;
    if (!mounted) return;
    setState(() {
      _job = null;
      switch (outcome) {
        case JobSuccess<_RenderedQr>(:final value):
          _drop();
          _result = value;
        case JobCancelled<_RenderedQr>():
          _problem = 'QR creation cancelled.';
        case JobFailure<_RenderedQr>():
          _problem = 'Could not create a readable QR code. Try shorter text, a larger image, or check available storage.';
      }
    });
    if (outcome is JobSuccess<_RenderedQr>) {
      final value = outcome.value;
      final available = await export.canSaveToGallery(mimeType: 'image/png');
      if (mounted && identical(_result, value)) {
        setState(() => _gallery = available);
      }
    }
  }

  Future<void> _deliver({bool share = false, bool gallery = false}) async {
    final code = _result;
    if (_busy || code == null) return;
    final export = widget.export;
    const name = 'PixelKit-QR.png';
    const mime = 'image/png';
    setState(() {
      _exporting = true;
      _problem = null;
    });
    try {
      if (share) {
        await export.share(code.stage, displayName: name, mimeType: mime);
      } else {
        final save = gallery ? export.saveToGallery : export.save;
        final destination = await save(
          code.stage,
          displayName: name,
          mimeType: mime,
        );
        if (destination != null) {
          if (mounted) {
            setState(() => _saved = 'Saved as ${destination.displayName}');
          }
          try {
            await widget.history?.recordVerified(
              operationId:
                  '${code.stage.token}_${DateTime.now().microsecondsSinceEpoch}',
              toolId: 'qr-generator',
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
        await _release(export, code.stage);
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(title: const Text('QR Generator')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Text(
              'Turn text or a link into a QR code',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            const Text(
              'Creates a PNG on your device. PixelKit does not open links or store your text in History. Anyone who scans the QR can read what it contains.',
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _text,
              enabled: !_busy,
              maxLines: 4,
              minLines: 2,
              maxLength: qrMaxPayloadBytes,
              onChanged: (_) => setState(() {
                _problem = null;
                _drop();
              }),
              decoration: const InputDecoration(labelText: 'Text or link'),
            ),
            const SizedBox(height: 8),
            Text(
              '${utf8.encode(_text.text).length} / $qrMaxPayloadBytes UTF-8 bytes',
            ),
            const Text('PNG size'),
            DropdownButton<int>(
              isExpanded: true,
              value: _pixels,
              items: [
                for (final size in [256, 512, 1024, 2048])
                  DropdownMenuItem(
                    value: size,
                    child: Text('$size × $size px'),
                  ),
              ],
              onChanged: _busy
                  ? null
                  : (value) {
                      if (value != null) {
                        setState(() {
                          _pixels = value;
                          _problem = null;
                          _drop();
                        });
                      }
                    },
            ),
            if (_job == null)
              FilledButton(
                onPressed: _busy ? null : _generate,
                child: const Text('Generate QR'),
              )
            else ...[
              const LinearProgressIndicator(),
              TextButton(
                onPressed: () => _job?.cancel(),
                child: const Text('Cancel generation'),
              ),
            ],
            if (_problem != null)
              Semantics(liveRegion: true, child: Text(_problem!)),
            if (_result case final result?) ...[
              const SizedBox(height: 24),
              Text('QR ready', style: Theme.of(context).textTheme.titleLarge),
              Text('${result.pixels} × ${result.pixels} px · PNG'),
              const SizedBox(height: 8),
              SizedBox(
                height: 220,
                child: Image.file(
                  File(result.stage.path),
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.none,
                  semanticLabel: 'Generated QR code',
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _busy ? null : () => _deliver(),
                child: const Text('Save PNG'),
              ),
              if (_gallery)
                OutlinedButton(
                  onPressed: _busy ? null : () => _deliver(gallery: true),
                  child: const Text('Save to gallery'),
                ),
              OutlinedButton(
                onPressed: _busy ? null : () => _deliver(share: true),
                child: const Text('Share QR'),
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
