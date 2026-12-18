import 'package:flutter_test/flutter_test.dart';
import 'package:pixelkit/features/video/video_edit_plan.dart';

Matcher problem(VideoPlanError kind) =>
    throwsA(isA<VideoPlanException>().having((e) => e.kind, 'kind', kind));

void main() {
  test('trim uses explicit exclusive end and exact requested milliseconds', () {
    final plan = TrimVideoPlan(
      sourceDurationMs: 3333,
      startMs: 247,
      endMs: 2025,
    );
    expect(plan.expectedDurationMs, 1778);
    expect(plan.toMessage(), {'kind': 'trim', 'startMs': 247, 'endMs': 2025});
  });
  test(
    'trim rejects zero, escaped or reversed range and too-short selection',
    () {
      expect(
        () => TrimVideoPlan(sourceDurationMs: 3000, startMs: 0, endMs: 0),
        problem(VideoPlanError.range),
      );
      expect(
        () => TrimVideoPlan(sourceDurationMs: 3000, startMs: -1, endMs: 1000),
        problem(VideoPlanError.range),
      );
      expect(
        () => TrimVideoPlan(sourceDurationMs: 3000, startMs: 500, endMs: 3001),
        problem(VideoPlanError.range),
      );
      expect(
        () => TrimVideoPlan(sourceDurationMs: 3000, startMs: 500, endMs: 749),
        problem(VideoPlanError.tooShort),
      );
      expect(
        TrimVideoPlan(
          sourceDurationMs: 3000,
          startMs: 500,
          endMs: 750,
        ).expectedDurationMs,
        250,
      );
    },
  );
  test(
    'compress preserves full source timeline and uses bits/sec on the wire',
    () {
      final plan = CompressVideoPlan(
        sourceDurationMs: 62001,
        displayedSourceHeight: 1080,
        maxDisplayedHeight: 480,
        videoBitrateKbps: 1850,
      );
      expect(plan.expectedDurationMs, 62001);
      expect(plan.toMessage(), {
        'kind': 'compress',
        'maxDisplayedHeight': 480,
        'videoBitrateBitsPerSecond': 1850000,
      });
    },
  );
  test('compress rejects unsupported sizes, implicit upscale and excessive bitrate', () {
    CompressVideoPlan p(int height, int bitrate) => CompressVideoPlan(
      sourceDurationMs: 3000,
      displayedSourceHeight: 720,
      maxDisplayedHeight: height,
      videoBitrateKbps: bitrate,
    );
    expect(() => p(1080, 1000), problem(VideoPlanError.upscaling));
    expect(() => p(721, 1000), problem(VideoPlanError.size));
    expect(() => p(480, 249), problem(VideoPlanError.bitrate));
    expect(() => p(480, 12001), problem(VideoPlanError.bitrate));
  });
  test('both are bounded to five-minute inputs', () {
    expect(
      () => TrimVideoPlan(sourceDurationMs: 300001, startMs: 0, endMs: 1000),
      problem(VideoPlanError.duration),
    );
    expect(
      () => CompressVideoPlan(
        sourceDurationMs: 0,
        displayedSourceHeight: 720,
        maxDisplayedHeight: 720,
        videoBitrateKbps: 1000,
      ),
      problem(VideoPlanError.duration),
    );
  });
}
