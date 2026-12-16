/// Shared editor/native export contract. Times are integer milliseconds.
enum VideoPlanError { duration, range, tooShort, size, bitrate, upscaling }

final class VideoPlanException implements Exception {
  const VideoPlanException(this.kind);
  final VideoPlanError kind;
  String get message => switch (kind) {
    VideoPlanError.duration => 'Choose a video up to five minutes long.',
    VideoPlanError.range => 'Choose a start and end inside the video.',
    VideoPlanError.tooShort =>
      'Keep at least 250 milliseconds between start and end.',
    VideoPlanError.size => 'Choose a supported output size.',
    VideoPlanError.bitrate => 'Choose a bitrate from 250 to 12,000 kbps.',
    VideoPlanError.upscaling =>
      'Choose a size no larger than the original video.',
  };
}

const videoEditMaxDurationMs = 300000;
const videoEditMinimumClipMs = 250;
const videoEditMaxBytes = 64 * 1024 * 1024;

/// Not a codec promise: these controls are useful only once the device's
/// decoder/encoder capabilities have been verified by the native worker.
sealed class VideoEditPlan {
  const VideoEditPlan();
  int get expectedDurationMs;
  Map<String, Object> toMessage();
}

/// End-exclusive range in the source timeline. Never assumes trim is bit-exact
/// or at a particular keyframe. The native worker must report actual output.
final class TrimVideoPlan extends VideoEditPlan {
  factory TrimVideoPlan({
    required int sourceDurationMs,
    required int startMs,
    required int endMs,
  }) {
    _validateDuration(sourceDurationMs);
    if (startMs < 0 || endMs > sourceDurationMs || startMs >= endMs) {
      throw const VideoPlanException(VideoPlanError.range);
    }
    if (endMs - startMs < videoEditMinimumClipMs) {
      throw const VideoPlanException(VideoPlanError.tooShort);
    }
    return TrimVideoPlan._(startMs, endMs);
  }

  const TrimVideoPlan._(this.startMs, this.endMs);
  final int startMs, endMs;

  @override
  int get expectedDurationMs => endMs - startMs;

  @override
  Map<String, Object> toMessage() => {
    'kind': 'trim',
    'startMs': startMs,
    'endMs': endMs,
  };
}

/// Fit inside the requested display height, preserving orientation and aspect.
/// The encoder may adjust an edge for alignment; actual dimensions are reported.
final class CompressVideoPlan extends VideoEditPlan {
  factory CompressVideoPlan({
    required int sourceDurationMs,
    required int displayedSourceHeight,
    required int maxDisplayedHeight,
    required int videoBitrateKbps,
  }) {
    _validateDuration(sourceDurationMs);
    if (displayedSourceHeight < 1 ||
        !const {360, 480, 720, 1080}.contains(maxDisplayedHeight)) {
      throw const VideoPlanException(VideoPlanError.size);
    }
    if (maxDisplayedHeight > displayedSourceHeight) {
      throw const VideoPlanException(VideoPlanError.upscaling);
    }
    if (videoBitrateKbps < 250 || videoBitrateKbps > 12000) {
      throw const VideoPlanException(VideoPlanError.bitrate);
    }
    return CompressVideoPlan._(
      sourceDurationMs,
      maxDisplayedHeight,
      videoBitrateKbps,
    );
  }

  const CompressVideoPlan._(
    this.expectedDurationMs,
    this.maxDisplayedHeight,
    this.videoBitrateKbps,
  );
  @override
  final int expectedDurationMs;
  final int maxDisplayedHeight, videoBitrateKbps;

  @override
  Map<String, Object> toMessage() => {
    'kind': 'compress',
    'maxDisplayedHeight': maxDisplayedHeight,
    'videoBitrateBitsPerSecond': videoBitrateKbps * 1000,
  };
}

void _validateDuration(int value) {
  if (value < 1 || value > videoEditMaxDurationMs) {
    throw const VideoPlanException(VideoPlanError.duration);
  }
}
