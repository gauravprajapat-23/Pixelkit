import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/files/file_export.dart';
import '../../core/files/file_input.dart';
import '../../core/history/app_export_history.dart';
import '../../core/services/text_recognition.dart';

/// The OCR editor is not a capability check. Only the app router should
/// expose it after the bundled native recognizer has been accepted.
class OcrScreen extends StatefulWidget {
  const OcrScreen({
    super.key,
    this.input = const FileInput(),
    this.recognition = const TextRecognitionService(),
    this.export = const FileExport(),
    this.history,
  });

  final FileInput input;
  final TextRecognitionService recognition;
  final FileExport export;
  final AppExportHistory? history;

  @override
  State<OcrScreen> createState() => _OcrScreenState();
}

class _OcrScreenState extends State<OcrScreen> {
  static const _exportName = 'PixelKit-Text.txt';
  static const _exportMime = 'text/plain';

  ImportedImage? _photo;
  Future<String?>? _recognizing;
  String? _result;
  String? _problem;
  String? _notice;
  bool _picking = false;
  bool _cancelRequested = false;
  bool _saving = false;
  bool _copying = false;
  bool _tryLocal = false;

  bool get _busy => _picking || _recognizing != null || _saving || _copying;

  static Future<void> _releasePhoto(
    FileInput input,
    ImportedImage photo,
  ) async {
    try {
      await input.release(photo);
    } on Exception {
      // It is app-private, and stale imports are pruned on startup.
    }
  }

  static Future<void> _releaseStage(
    FileExport export,
    StagedExport stage,
  ) async {
    try {
      await export.release(stage);
    } on Exception {
      // Startup prunes stale app-private stages as a fallback.
    }
  }

  static Future<void> _cancelNative(TextRecognitionService service) async {
    try {
      await service.cancel();
    } on Exception {
      // Ignore the result locally even if the native cancellation call fails.
    }
  }

  @override
  void dispose() {
    final photo = _photo;
    final pending = _recognizing;
    final input = widget.input;
    final recognizer = widget.recognition;
    if (_picking) {
      unawaited(() async {
        try {
          await input.cancel();
        } on Exception {
          // A late returned import is also released by _pick.
        }
      }());
    }
    if (photo != null) {
      unawaited(() async {
        if (pending != null) {
          await _cancelNative(recognizer);
          try {
            await pending;
          } on Exception {
            // Do not release a photo still in use by the native operation.
          }
        }
        await _releasePhoto(input, photo);
      }());
    }
    super.dispose();
  }

  Future<void> _pick({bool localOnly = false}) async {
    if (_busy) return;
    final input = widget.input;
    setState(() {
      _picking = true;
      _notice = null;
      _problem = null;
      _tryLocal = false;
    });
    try {
      final selected = await input.pickImage(localOnly: localOnly);
      if (!mounted) {
        if (selected != null) await _releasePhoto(input, selected);
        return;
      }
      if (selected == null) return;
      final prior = _photo;
      setState(() {
        _photo = selected;
        _result = null;
        _notice = null;
      });
      if (prior != null && prior.token != selected.token) {
        unawaited(_releasePhoto(input, prior));
      }
    } on FileInputFailure catch (error) {
      if (mounted) {
        setState(() {
          _problem = error.message;
          _tryLocal = error.canChooseLocal;
        });
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  static String _recognitionProblem(TextRecognitionError code) =>
      switch (code) {
        TextRecognitionError.unavailable =>
          'The Latin text recognizer is unavailable on this device or build.',
        TextRecognitionError.busy =>
          'The previous recognition is still stopping. Try again in a moment.',
        TextRecognitionError.denied =>
          'This photo is no longer accessible. Choose it again.',
        TextRecognitionError.inputTooLarge =>
          'This photo is too large for recognition. Try a smaller image.',
        TextRecognitionError.unsupportedImage ||
        TextRecognitionError.corruptInput =>
          'Could not read this photo. Try a JPEG, PNG or WebP image.',
        TextRecognitionError.resultTooLong =>
          'There is too much text in this photo. Try cropping to one section.',
        TextRecognitionError.recognitionFailed =>
          'Could not recognize text. Try a sharper photo with Latin text.',
      };

  Future<void> _recognize() async {
    final photo = _photo;
    if (_busy || photo == null) return;
    final task = widget.recognition.recognize(photo);
    setState(() {
      _recognizing = task;
      _cancelRequested = false;
      _result = null;
      _problem = null;
      _notice = null;
      _tryLocal = false;
    });
    try {
      final recognized = await task;
      if (!mounted) return;
      setState(() {
        if (_cancelRequested || recognized == null) {
          _notice = 'Recognition cancelled.';
        } else if (recognized.trim().isEmpty) {
          _notice = 'No Latin text found. Try a clearer photo.';
        } else {
          _result = recognized;
        }
      });
    } on TextRecognitionException catch (error) {
      if (mounted) {
        setState(() {
          if (_cancelRequested) {
            _notice = 'Recognition cancelled.';
          } else {
            _problem = _recognitionProblem(error.code);
          }
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _recognizing = null;
          _cancelRequested = false;
        });
      }
    }
  }

  void _cancel() {
    if (_recognizing == null || _cancelRequested) return;
    setState(() => _cancelRequested = true);
    unawaited(_cancelNative(widget.recognition));
  }

  Future<void> _copy() async {
    final value = _result;
    if (_busy || value == null) return;
    setState(() {
      _copying = true;
      _notice = null;
      _problem = null;
    });
    try {
      await Clipboard.setData(ClipboardData(text: value));
      if (mounted) setState(() => _notice = 'Text copied.');
    } on Exception {
      if (mounted) setState(() => _problem = 'Could not copy text. Try again.');
    } finally {
      if (mounted) setState(() => _copying = false);
    }
  }

  Future<void> _save() async {
    final value = _result;
    if (_busy || value == null) return;
    final exporter = widget.export;
    final history = widget.history;
    setState(() {
      _saving = true;
      _notice = null;
      _problem = null;
    });
    StagedExport? stage;
    try {
      final bytes = utf8.encode(value);
      final owned = await exporter.allocate();
      stage = owned;
      if (!mounted) return;
      final file = File(owned.path);
      await file.writeAsBytes(bytes, flush: true);
      final reopened = await file.readAsBytes();
      if (reopened.length != bytes.length ||
          utf8.decode(reopened, allowMalformed: false) != value) {
        throw const FileExportFailure(FileExportError.verify);
      }
      if (!mounted) return;
      final destination = await exporter.save(
        owned,
        displayName: _exportName,
        mimeType: _exportMime,
      );
      if (destination == null) {
        if (mounted) setState(() => _notice = 'Save cancelled.');
        return;
      }
      if (destination.byteCount != bytes.length) {
        throw const FileExportFailure(FileExportError.verify);
      }
      if (mounted) {
        setState(() => _notice = 'Saved as ${destination.displayName}');
      }
      try {
        // The export contains the text by the user's explicit action. History
        // only gets the OS receipt, timestamp and fixed tool identifier.
        await history?.recordVerified(
          operationId: owned.token,
          toolId: 'ocr',
          destination: destination,
        );
      } on Exception {
        if (mounted) {
          setState(
            () =>
                _problem = 'File saved, but it could not be added to History.',
          );
        }
      }
    } on FileExportFailure catch (error) {
      if (mounted) setState(() => _problem = error.message);
    } on Exception {
      if (mounted) {
        setState(
          () => _problem = 'Could not prepare the text file. Try again.',
        );
      }
    } finally {
      if (stage != null) await _releaseStage(exporter, stage);
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final photo = _photo;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(title: const Text('Text from Image')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text(
                'Extract text from a photo',
                style: theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              const Text(
                'For Latin-script text, such as English. Your photo and '
                'recognized text are processed on your device. Review the '
                'result before using it.',
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: _busy ? null : _pick,
                icon: const Icon(Icons.photo_library_outlined),
                label: Text(photo == null ? 'Choose photo' : 'Change photo'),
              ),
              if (_tryLocal)
                TextButton(
                  onPressed: _busy ? null : () => _pick(localOnly: true),
                  child: const Text('Choose a local photo'),
                ),
              if (_picking) ...[
                const LinearProgressIndicator(),
                const SizedBox(height: 8),
                const Text('Preparing the photo…'),
              ],
              if (photo != null) ...[
                const SizedBox(height: 12),
                SizedBox(
                  height: 168,
                  child: Image.file(
                    File(photo.path),
                    fit: BoxFit.contain,
                    cacheWidth: photo.width >= photo.height ? 768 : null,
                    cacheHeight: photo.height > photo.width ? 768 : null,
                    semanticLabel: 'Selected photo',
                    errorBuilder: (_, _, _) =>
                        const Center(child: Text('Preview unavailable')),
                  ),
                ),
                Text(
                  photo.displayName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 8),
                if (_recognizing == null)
                  FilledButton(
                    onPressed: _busy ? null : _recognize,
                    child: const Text('Recognize text'),
                  )
                else ...[
                  const LinearProgressIndicator(),
                  const SizedBox(height: 8),
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      _cancelRequested
                          ? 'Cancelling recognition…'
                          : 'Recognizing text…',
                    ),
                  ),
                  TextButton(
                    onPressed: _cancelRequested ? null : _cancel,
                    child: const Text('Cancel recognition'),
                  ),
                ],
              ],
              if (_result case final text?) ...[
                const SizedBox(height: 24),
                Text('Recognized text', style: theme.textTheme.titleLarge),
                const SizedBox(height: 8),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: SelectableText(text),
                  ),
                ),
                const SizedBox(height: 8),
                const Text('Text is not stored in History.'),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _copy,
                      icon: const Icon(Icons.copy_outlined),
                      label: const Text('Copy text'),
                    ),
                    FilledButton.icon(
                      onPressed: _busy ? null : _save,
                      icon: const Icon(Icons.save_alt_outlined),
                      label: const Text('Save TXT'),
                    ),
                  ],
                ),
                if (_saving) const LinearProgressIndicator(),
              ],
              if (_problem case final problem?)
                Semantics(liveRegion: true, child: Text(problem)),
              if (_notice case final notice?)
                Semantics(liveRegion: true, child: Text(notice)),
            ],
          ),
        ),
      ),
    );
  }
}
