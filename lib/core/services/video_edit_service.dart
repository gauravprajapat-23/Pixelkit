import 'package:flutter/services.dart';

import '../../features/video/video_edit_plan.dart';
import '../files/file_export.dart';
import '../files/video_input.dart';

/// Verified, private MP4 staging result. It has not been saved or shared yet.
final class EditedVideo {
  const EditedVideo({
    required this.stage,
    required this.byteCount,
    required this.durationMs,
    required this.width,
    required this.height,
    required this.hasAudio,
  });

  final StagedExport stage;
  final int byteCount, durationMs, width, height;
  final bool hasAudio;
  String get mimeType => 'video/mp4';
  int get displayWidth => width;
  int get displayHeight => height;
}

enum VideoEditError {
  unavailable,
  busy,
  invalidRequest,
  invalidSource,
  unsupported,
  storage,
  cancelled,
  verification,
  failed,
}

final class VideoEditFailure implements Exception {
  const VideoEditFailure(this.kind);
  final VideoEditError kind;

  bool get cancelled => kind == VideoEditError.cancelled;
  String get message => switch (kind) {
    VideoEditError.unavailable =>
      'Video editing is not available in this build.',
    VideoEditError.busy =>
      'Wait for the current video job to finish or recover.',
    VideoEditError.invalidRequest =>
      'Choose a supported duration and output size.',
    VideoEditError.invalidSource => 'Choose the source MP4 again.',
    VideoEditError.unsupported =>
      'This video or device does not support the selected edit.',
    VideoEditError.storage => 'Not enough temporary space for this video edit.',
    VideoEditError.cancelled => 'Video edit cancelled.',
    VideoEditError.verification =>
      'The output could not be verified. No export was saved.',
    VideoEditError.failed => 'Could not finish editing this video.',
  };
}

final class VideoEditService {
  const VideoEditService({
    this.channel = const MethodChannel('pixelkit/video_edit'),
  });

  final MethodChannel channel;
  static final _token = RegExp(
    r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
  );

  /// A development adapter and baseline AVC/AAC codecs are present. This does
  /// not predict support for a specific profile, frame size or media job.
  Future<bool> available() async {
    try {
      return await channel.invokeMethod<bool>('available') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<T> _call<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on MissingPluginException {
      throw const VideoEditFailure(VideoEditError.unavailable);
    } on PlatformException catch (error) {
      throw VideoEditFailure(switch (error.code) {
        'busy' => VideoEditError.busy,
        'invalidRequest' => VideoEditError.invalidRequest,
        'invalidSource' => VideoEditError.invalidSource,
        'unsupported' => VideoEditError.unsupported,
        'storage' => VideoEditError.storage,
        'cancelled' => VideoEditError.cancelled,
        'verification' => VideoEditError.verification,
        'unavailable' || 'closed' => VideoEditError.unavailable,
        _ => VideoEditError.failed,
      });
    }
  }

  /// Runs one native edit. Only the opaque source UUID is passed across the
  /// channel; native code opens its own cache copy and checks actual metadata.
  Future<EditedVideo> edit(ImportedVideo source, VideoEditPlan plan) =>
      _call(() async {
        if (!_token.hasMatch(source.token)) {
          throw const VideoEditFailure(VideoEditError.invalidSource);
        }
        if (!source.isAvcAacBaseline) {
          throw const VideoEditFailure(VideoEditError.unsupported);
        }
        final receipt = await channel.invokeMapMethod<String, Object?>('edit', {
          'sourceToken': source.token,
          'plan': plan.toMessage(),
        });
        final stage = _stageFrom(receipt);
        try {
          final bytes = receipt?['byteCount'];
          final width = receipt?['width'];
          final height = receipt?['height'];
          final duration = receipt?['durationMs'];
          final hasAudio = receipt?['hasAudio'];
          if (stage == null ||
              receipt?['mimeType'] != 'video/mp4' ||
              bytes is! int ||
              bytes < 1 ||
              bytes > videoEditMaxBytes ||
              width is! int ||
              height is! int ||
              width < 1 ||
              height < 1 ||
              width > 3840 ||
              height > 3840 ||
              (width > 2160 && height > 2160) ||
              duration is! int ||
              duration < 1 ||
              duration > videoEditMaxDurationMs + 350 ||
              (duration - plan.expectedDurationMs).abs() > 350 ||
              hasAudio is! bool ||
              hasAudio != source.hasAudio ||
              (plan is CompressVideoPlan && height > plan.maxDisplayedHeight)) {
            throw const VideoEditFailure(VideoEditError.verification);
          }
          return EditedVideo(
            stage: stage,
            byteCount: bytes,
            durationMs: duration,
            width: width,
            height: height,
            hasAudio: hasAudio,
          );
        } on VideoEditFailure {
          if (stage != null) await _discardMalformedStage(stage);
          rethrow;
        }
      });

  StagedExport? _stageFrom(Map<String, Object?>? result) {
    final token = result?['token'];
    final path = result?['path'];
    if (token is! String ||
        !_token.hasMatch(token) ||
        path is! String ||
        !path.startsWith('/') ||
        !path.endsWith('/pixelkit_output/$token')) {
      return null;
    }
    return StagedExport(token: token, path: path);
  }

  Future<void> _discardMalformedStage(StagedExport stage) async {
    try {
      await channel.invokeMethod<void>('release', {'token': stage.token});
    } on PlatformException {
      // App-private stage pruning is a fallback.
    } on MissingPluginException {
      // No receipt is exposed to the editor.
    }
  }

  /// Requests cancellation of the active job; the edit future then throws
  /// VideoEditFailure(cancelled) once the current native stage is cleaned up.
  Future<void> cancel() => _call(() => channel.invokeMethod<void>('cancel'));

  Future<void> release(EditedVideo result) => _call(
    () => channel.invokeMethod<void>('release', {'token': result.stage.token}),
  );
}
