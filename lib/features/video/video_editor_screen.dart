import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/files/file_export.dart';
import '../../core/files/video_input.dart';
import '../../core/history/app_export_history.dart';
import '../../core/services/video_edit_service.dart';
import 'video_edit_plan.dart';

enum VideoTool {
  trim('Trim Video', 'Trim MP4'),
  compress('Compress Video', 'Compress MP4');

  const VideoTool(this.label, this.action);
  final String label, action;
}

typedef VideoPreviewBuilder = Widget Function(
  String token,
  bool output,
  int startMs,
  int? endMs,
);

class VideoEditorScreen extends StatefulWidget {
  const VideoEditorScreen({
    super.key,
    required this.tool,
    this.input = const VideoInput(),
    this.editor = const VideoEditService(),
    this.export = const FileExport(),
    this.history,
    this.preview,
  });

  final VideoTool tool;
  final VideoInput input;
  final VideoEditService editor;
  final FileExport export;
  final AppExportHistory? history;
  final VideoPreviewBuilder? preview;

  @override
  State<VideoEditorScreen> createState() => _VideoEditorScreenState();
}

class _VideoEditorScreenState extends State<VideoEditorScreen> {
  final _start = TextEditingController(text: '0.000');
  final _end = TextEditingController();
  final _bitrate = TextEditingController(text: '1500');
  ImportedVideo? _input;
  EditedVideo? _result;
  Future<EditedVideo>? _running;
  bool _picking = false;
  bool _cancelling = false;
  bool _saving = false;
  bool _offerLocal = false;
  bool _gallery = false;
  int? _height;
  int _previewStart = 0;
  int? _previewEnd;
  int _previewRevision = 0;
  String? _problem;
  String? _saved;

  bool get _trim => widget.tool == VideoTool.trim;
  bool get _busy => _picking || _running != null || _saving;

  static Future<void> _ignore(Future<void> action) async {
    try {
      await action;
    } on Exception {
      // Startup pruning is a backstop for app-owned stage cleanup.
    }
  }

  void _dropOutput() {
    final previous = _result;
    _result = null;
    _saved = null;
    _gallery = false;
    if (previous != null) unawaited(_ignore(widget.editor.release(previous)));
  }

  void _edit(VoidCallback action) => setState(() {
    action();
    _problem = null;
    _dropOutput();
  });

  @override
  void dispose() {
    final source = _input;
    final result = _result;
    final running = _running;
    final saving = _saving;
    final native = widget.editor;
    final input = widget.input;
    if (_picking) unawaited(_ignore(input.cancel()));
    if (running != null) unawaited(_ignore(native.cancel()));
    _start.dispose();
    _end.dispose();
    _bitrate.dispose();
    unawaited(() async {
      if (running != null) {
        try {
          final late = await running;
          await _ignore(native.release(late));
        } on Exception {
          // The platform may have already discarded its private stages.
        }
      }
      if (source != null) await _ignore(input.release(source));
      if (result != null && !saving) await _ignore(native.release(result));
    }());
    super.dispose();
  }

  Future<void> _pick({bool local = false}) async {
    if (_busy) return;
    setState(() {
      _picking = true;
      _offerLocal = false;
      _problem = null;
    });
    try {
      final selected = await widget.input.pickVideo(localOnly: local);
      if (selected == null) return;
      if (!mounted) {
        await _ignore(widget.input.release(selected));
        return;
      }
      final old = _input;
      setState(() {
        _input = selected;
        _reset(selected);
        _dropOutput();
      });
      if (old != null) await _ignore(widget.input.release(old));
    } on VideoInputFailure catch (e) {
      if (mounted) {
        setState(() {
          _offerLocal = e.canChooseLocal;
          _problem = e.message;
        });
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  static List<int> _heights(ImportedVideo source) =>
      [360, 480, 720, 1080].where((h) => h <= source.displayHeight).toList();

  void _reset(ImportedVideo source) {
    _start.text = '0.000';
    _end.text = _seconds(source.durationMs);
    _bitrate.text = '1500';
    final heights = _heights(source);
    _height = heights.isEmpty
        ? null
        : (heights.contains(720) ? 720 : heights.last);
    _previewStart = 0;
    _previewEnd = null;
    _previewRevision++;
  }

  static String _seconds(int value) => (value / 1000).toStringAsFixed(3);
  static String _size(int bytes) =>
      '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MiB';

  int? _readTime(TextEditingController field) {
    final seconds = double.tryParse(field.text.replaceAll(',', '.'));
    if (seconds == null || !seconds.isFinite || seconds < 0 || seconds > 300) {
      return null;
    }
    return (seconds * 1000).round();
  }

  TrimVideoPlan _trimPlan(ImportedVideo current) => TrimVideoPlan(
    sourceDurationMs: current.durationMs,
    startMs: _readTime(_start) ?? -1,
    endMs: _readTime(_end) ?? -1,
  );

  void _previewSelection(ImportedVideo current) {
    try {
      final plan = _trimPlan(current);
      setState(() {
        _problem = null;
        _previewStart = plan.startMs;
        _previewEnd = plan.endMs;
        _previewRevision++;
      });
    } on VideoPlanException catch (e) {
      setState(() => _problem = e.message);
    }
  }

  Future<void> _run() async {
    final source = _input;
    if (_busy || source == null || !source.isAvcAacBaseline) return;
    final VideoEditPlan plan;
    try {
      plan = _trim
          ? _trimPlan(source)
          : CompressVideoPlan(
              sourceDurationMs: source.durationMs,
              displayedSourceHeight: source.displayHeight,
              maxDisplayedHeight: _height ?? 0,
              videoBitrateKbps: int.tryParse(_bitrate.text) ?? 0,
            );
    } on VideoPlanException catch (e) {
      setState(() => _problem = e.message);
      return;
    }

    FocusScope.of(context).unfocus();
    final running = widget.editor.edit(source, plan);
    setState(() {
      _running = running;
      _cancelling = false;
      _problem = null;
      _dropOutput();
    });
    try {
      final result = await running;
      if (!mounted) return;
      if (_cancelling) {
        await _ignore(widget.editor.release(result));
        if (mounted) {
          setState(
            () => _problem =
                'Video editing cancelled. Your original is unchanged.',
          );
        }
        return;
      }
      setState(() => _result = result);
      final gallery = await widget.export.canSaveToGallery(
        mimeType: 'video/mp4',
      );
      if (mounted && identical(_result, result)) {
        setState(() => _gallery = gallery);
      }
    } on VideoEditFailure catch (e) {
      if (mounted) setState(() => _problem = e.message);
    } finally {
      if (mounted) {
        setState(() {
          _running = null;
          _cancelling = false;
        });
      }
    }
  }

  Future<void> _cancel() async {
    if (_running == null || _cancelling) return;
    setState(() => _cancelling = true);
    try {
      await widget.editor.cancel();
    } on VideoEditFailure catch (e) {
      if (mounted && _running != null) {
        setState(() {
          _cancelling = false;
          _problem = e.message;
        });
      }
    }
  }

  Future<void> _deliver({bool share = false, bool gallery = false}) async {
    final result = _result;
    if (_busy || result == null) return;
    final name = _trim ? 'PixelKit-trimmed.mp4' : 'PixelKit-compressed.mp4';
    const mime = 'video/mp4';
    setState(() {
      _saving = true;
      _problem = null;
    });
    try {
      if (share) {
        await widget.export.share(
          result.stage,
          displayName: name,
          mimeType: mime,
        );
      } else {
        final save = gallery ? widget.export.saveToGallery : widget.export.save;
        final destination = await save(
          result.stage,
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
                  '${result.stage.token}_${DateTime.now().microsecondsSinceEpoch}',
              toolId: _trim ? 'video-trim' : 'video-compress',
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
        setState(() => _saving = false);
      } else {
        await _ignore(widget.editor.release(result));
      }
    }
  }

  Widget _player(String token, {bool output = false}) {
    final start = output ? 0 : _previewStart;
    final end = output ? null : _previewEnd;
    final custom = widget.preview;
    if (custom != null) return custom(token, output, start, end);
    if (defaultTargetPlatform != TargetPlatform.android) {
      return const Text(
        'Local playback is available in the Android review build.',
      );
    }
    return SizedBox(
      height: 200,
      child: AndroidView(
        key: ValueKey((
          token,
          output,
          start,
          end,
          output ? 0 : _previewRevision,
        )),
        viewType: 'pixelkit/video_preview',
        creationParams: {
          'token': token,
          'kind': output ? 'output' : 'input',
          'startMs': start,
          'endMs': end,
        },
        creationParamsCodec: const StandardMessageCodec(),
      ),
    );
  }

  Widget _timeField(TextEditingController field, String label) => TextField(
    controller: field,
    enabled: !_busy,
    decoration: InputDecoration(labelText: label),
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    inputFormatters: [
      FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
      LengthLimitingTextInputFormatter(8),
    ],
    onChanged: (_) => _edit(() {}),
  );

  List<Widget> _settings(ImportedVideo source) {
    if (_trim) {
      final max = source.durationMs.toDouble();
      final from = (_readTime(_start) ?? 0)
          .clamp(0, source.durationMs)
          .toDouble();
      final to = (_readTime(_end) ?? source.durationMs)
          .clamp(from.toInt(), source.durationMs)
          .toDouble();
      return [
        const Text(
          'Select the part to keep. Exact cut timing can vary by codec and keyframes.',
        ),
        RangeSlider(
          max: max,
          values: RangeValues(from, to),
          labels: RangeLabels(
            '${_seconds(from.round())} s',
            '${_seconds(to.round())} s',
          ),
          onChanged: _busy
              ? null
              : (value) => _edit(() {
                  _start.text = _seconds(value.start.round());
                  _end.text = _seconds(value.end.round());
                }),
        ),
        _timeField(_start, 'Start (seconds)'),
        const SizedBox(height: 10),
        _timeField(_end, 'End (seconds)'),
        TextButton(
          onPressed: _busy ? null : () => _previewSelection(source),
          child: const Text('Preview selection'),
        ),
      ];
    }
    final heights = _heights(source);
    return heights.isEmpty
        ? const [
            Text(
              'No smaller preset is available for this video. Use a source at least 360 px high.',
            ),
          ]
        : [
            const Text(
              'Output height. The original aspect ratio is preserved.',
            ),
            DropdownButton<int>(
              value: _height,
              isExpanded: true,
              items: [
                for (final value in heights)
                  DropdownMenuItem(value: value, child: Text('$value px')),
              ],
              onChanged: _busy ? null : (value) => _edit(() => _height = value),
            ),
            TextField(
              controller: _bitrate,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(5),
              ],
              decoration: const InputDecoration(
                labelText: 'Video bitrate (kbps)',
              ),
              onChanged: (_) => _edit(() {}),
            ),
          ];
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(title: Text(widget.tool.label)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Text(
              widget.tool.action,
              style: Theme.of(context).textTheme.headlineMedium,
            ),
            const SizedBox(height: 8),
            const Text(
              'Device review. Edit a local AVC MP4 with AAC audio or no audio track. Your original stays unchanged.',
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: _busy ? null : _pick,
              child: Text(_input == null ? 'Choose MP4' : 'Choose another MP4'),
            ),
            if (_picking) const LinearProgressIndicator(),
            if (_offerLocal)
              TextButton(
                onPressed: _busy ? null : () => _pick(local: true),
                child: const Text('Choose a local MP4'),
              ),
            if (_input case final source?) ...[
              Text(source.displayName),
              Text(
                'Original · ${source.displayWidth} × ${source.displayHeight} · ${_seconds(source.durationMs)} s · ${source.hasAudio ? "Audio" : "Silent"}',
              ),
              if (!source.isAvcAacBaseline)
                const Text(
                  'This MP4 uses an unsupported codec. Choose AVC video with AAC audio, or a silent AVC file.',
                )
              else ...[
                const Text('Tap the player for playback controls.'),
                _player(source.token),
                const SizedBox(height: 12),
                ..._settings(source),
                TextButton(
                  onPressed: _busy ? null : () => _edit(() => _reset(source)),
                  child: const Text('Reset settings'),
                ),
                if (_running == null)
                  FilledButton(
                    onPressed: _busy || (!_trim && _height == null)
                        ? null
                        : _run,
                    child: Text(widget.tool.action),
                  )
                else ...[
                  const LinearProgressIndicator(),
                  if (_cancelling)
                    Semantics(
                      liveRegion: true,
                      child: const Text('Cancelling video edit…'),
                    ),
                  TextButton(
                    onPressed: _cancelling ? null : _cancel,
                    child: const Text('Cancel edit'),
                  ),
                ],
              ],
            ],
            if (_problem != null)
              Semantics(liveRegion: true, child: Text(_problem!)),
            if (_result case final video?) ...[
              const SizedBox(height: 20),
              Text('MP4 result', style: Theme.of(context).textTheme.titleLarge),
              Text(
                '${video.displayWidth} × ${video.displayHeight} · ${_seconds(video.durationMs)} s · ${_size(video.byteCount)}',
              ),
              Text(video.hasAudio ? 'Audio retained' : 'Silent'),
              if (_input != null && video.byteCount >= _input!.byteCount)
                const Text('This result is not smaller than the original.'),
              _player(video.stage.token, output: true),
              FilledButton(
                onPressed: _busy ? null : () => _deliver(),
                child: const Text('Save MP4'),
              ),
              if (_gallery)
                OutlinedButton(
                  onPressed: _busy ? null : () => _deliver(gallery: true),
                  child: const Text('Save to gallery'),
                ),
              OutlinedButton(
                onPressed: _busy ? null : () => _deliver(share: true),
                child: const Text('Share MP4'),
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
