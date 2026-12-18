import 'package:flutter/services.dart';

/// A private, bounded copy. Track metadata does not guarantee device playback
/// or hardware encoding support. Release it when the editor no longer needs it.
final class ImportedVideo {
  const ImportedVideo({
    required this.token,
    required this.path,
    required this.displayName,
    required this.mimeType,
    required this.byteCount,
    required this.durationMs,
    required this.width,
    required this.height,
    required this.rotationDegrees,
    required this.videoMimeType,
    required this.audioMimeType,
  });

  final String token, path, displayName, mimeType;
  final String videoMimeType;
  final String? audioMimeType;
  final int byteCount, durationMs, width, height, rotationDegrees;

  bool get hasAudio => audioMimeType != null;
  bool get isAvcAacBaseline =>
      videoMimeType == 'video/avc' &&
      (!hasAudio || audioMimeType == 'audio/mp4a-latm');
  bool get _sideways => rotationDegrees == 90 || rotationDegrees == 270;
  int get displayWidth => _sideways ? height : width;
  int get displayHeight => _sideways ? width : height;
}

enum VideoInputError {
  busy,
  unavailable,
  denied,
  oversized,
  unsupported,
  corrupt,
  storage,
  protectedMedia,
}

final class VideoInputFailure implements Exception {
  const VideoInputFailure(this.kind);
  final VideoInputError kind;

  bool get canChooseLocal =>
      kind == VideoInputError.unavailable || kind == VideoInputError.denied;

  String get message => switch (kind) {
    VideoInputError.busy => 'Finish choosing the current video first.',
    VideoInputError.unavailable || VideoInputError.denied =>
      'This video is unavailable. Choose a local MP4 to continue.',
    VideoInputError.oversized =>
      'Choose a video up to 64 MiB, five minutes, and 3840 × 2160 pixels.',
    VideoInputError.unsupported =>
      'Choose an MP4 with one video track and at most one audio track.',
    VideoInputError.corrupt => 'This MP4 looks incomplete or damaged.',
    VideoInputError.storage =>
      'Could not prepare the video. Check available storage.',
    VideoInputError.protectedMedia => 'Protected videos cannot be imported.',
  };
}

final class VideoInput {
  const VideoInput({
    this.channel = const MethodChannel('pixelkit/video_input'),
  });

  static const maxBytes = 64 * 1024 * 1024;
  static const maxDurationMs = 5 * 60 * 1000;
  static const _mime = 'video/mp4';
  static final _tokenPattern = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  static final _unsafeName = RegExp(r'[\x00-\x1f\x7f/\\]');
  static final _codec = RegExp(r'^(audio|video)/[a-z0-9.+-]{1,64}$');

  final MethodChannel channel;

  Future<T> _call<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on PlatformException catch (e) {
      throw VideoInputFailure(switch (e.code) {
        'busy' => VideoInputError.busy,
        'denied' => VideoInputError.denied,
        'oversized' => VideoInputError.oversized,
        'unsupported' => VideoInputError.unsupported,
        'corrupt' => VideoInputError.corrupt,
        'storage' => VideoInputError.storage,
        'protected' => VideoInputError.protectedMedia,
        _ => VideoInputError.unavailable,
      });
    } on MissingPluginException {
      throw const VideoInputFailure(VideoInputError.unavailable);
    }
  }

  /// Opens Android's document picker. Cancellation returns null.
  Future<ImportedVideo?> pickVideo({bool localOnly = false}) => _call(() async {
    final result = await channel.invokeMapMethod<String, Object?>('pickVideo', {
      'localOnly': localOnly,
    });
    if (result == null) return null;
    try {
      return _decode(result);
    } on VideoInputFailure {
      final token = _ownedToken(result);
      if (token != null) {
        try {
          await channel.invokeMethod<void>('release', {'token': token});
        } on PlatformException {
          // Native startup pruning remains the fallback.
        } on MissingPluginException {
          // The malformed receipt is still never published.
        }
      }
      rethrow;
    }
  });

  String? _ownedToken(Map<String, Object?> result) {
    final token = result['token'];
    final path = result['path'];
    return token is String &&
            _tokenPattern.hasMatch(token) &&
            path is String &&
            path.startsWith('/') &&
            path.endsWith('/pixelkit_video_input/$token')
        ? token
        : null;
  }

  ImportedVideo _decode(Map<String, Object?> result) {
    final token = _ownedToken(result);
    final path = result['path'];
    final name = result['displayName'];
    final size = result['byteCount'];
    final duration = result['durationMs'];
    final width = result['width'];
    final height = result['height'];
    final rotation = result['rotationDegrees'];
    final video = result['videoMimeType'];
    final audio = result['audioMimeType'];
    if (token == null ||
        path is! String ||
        name is! String ||
        name.trim().length <= 4 ||
        name.length > 90 ||
        !name.toLowerCase().endsWith('.mp4') ||
        _unsafeName.hasMatch(name) ||
        result['mimeType'] != _mime ||
        size is! int ||
        size <= 0 ||
        duration is! int ||
        duration <= 0 ||
        width is! int ||
        width <= 0 ||
        height is! int ||
        height <= 0 ||
        rotation is! int ||
        !const {0, 90, 180, 270}.contains(rotation) ||
        video is! String ||
        !video.startsWith('video/') ||
        !_codec.hasMatch(video) ||
        !result.containsKey('audioMimeType') ||
        (audio != null &&
            (audio is! String ||
                !audio.startsWith('audio/') ||
                !_codec.hasMatch(audio)))) {
      throw const VideoInputFailure(VideoInputError.unavailable);
    }
    if (size > maxBytes ||
        duration > maxDurationMs ||
        width > 3840 ||
        height > 3840 ||
        (width > 2160 && height > 2160)) {
      throw const VideoInputFailure(VideoInputError.oversized);
    }
    return ImportedVideo(
      token: token,
      path: path,
      displayName: name,
      mimeType: _mime,
      byteCount: size,
      durationMs: duration,
      width: width,
      height: height,
      rotationDegrees: rotation,
      videoMimeType: video,
      audioMimeType: audio as String?,
    );
  }

  Future<void> cancel() => _call(() => channel.invokeMethod<void>('cancel'));

  Future<void> release(ImportedVideo video) => _call(
    () => channel.invokeMethod<void>('release', {'token': video.token}),
  );
}
