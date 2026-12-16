import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixelkit/core/files/video_input.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('pixelkit/video_input');
  const input = VideoInput(channel: channel);
  const token = '00000000-0000-4000-8000-000000000011';
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Map<String, Object?> valid() => {
    'token': token,
    'path': '/private/cache/pixelkit_video_input/$token',
    'displayName': 'fixture.mp4',
    'mimeType': 'video/mp4',
    'byteCount': 2704,
    'durationMs': 2560,
    'width': 1920,
    'height': 1080,
    'rotationDegrees': 90,
    'videoMimeType': 'video/avc',
    'audioMimeType': 'audio/mp4a-latm',
  };

  Matcher failure(VideoInputError kind) =>
      throwsA(isA<VideoInputFailure>().having((e) => e.kind, 'kind', kind));

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'audio/video codecs, duration and rotation come from a native probe',
    () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'pickVideo') {
          expect(call.arguments, {'localOnly': true});
          return valid();
        }
        if (call.method == 'release') {
          expect(call.arguments, {'token': token});
        }
        return null;
      });
      final result = (await input.pickVideo(localOnly: true))!;
      expect((result.width, result.height), (1920, 1080));
      expect((result.displayWidth, result.displayHeight), (1080, 1920));
      expect(result.durationMs, 2560);
      expect(result.hasAudio, isTrue);
      expect(result.isAvcAacBaseline, isTrue);
      await input.release(result);
      await input.cancel();
      expect(calls, ['pickVideo', 'release', 'cancel']);
    },
  );

  test('silent AVC is a baseline pair; HEVC and non-AAC are not', () async {
    for (final (video, audio, baseline) in [
      ('video/avc', null, true),
      ('video/hevc', 'audio/mp4a-latm', false),
      ('video/avc', 'audio/ac3', false),
    ]) {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => {
          ...valid(),
          'videoMimeType': video,
          'audioMimeType': audio,
        },
      );
      final result = (await input.pickVideo())!;
      expect(result.hasAudio, audio != null);
      expect(result.isAvcAacBaseline, baseline);
    }
  });

  test('cancel returns null rather than a failed import', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    expect(await input.pickVideo(), isNull);
  });

  test(
    'limits reject native over-cap receipts and release verified stage',
    () async {
      final released = <String>[];
      for (final over in [
        {'byteCount': VideoInput.maxBytes + 1},
        {'durationMs': VideoInput.maxDurationMs + 1},
        {'width': 2304, 'height': 2304},
        {'width': 3841},
      ]) {
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'pickVideo') return {...valid(), ...over};
          expect(call.method, 'release');
          released.add(call.arguments['token'] as String);
          return null;
        });
        await expectLater(
          input.pickVideo(),
          failure(VideoInputError.oversized),
        );
      }
      expect(released, [token, token, token, token]);
    },
  );

  test(
    'malformed results do not expose a video or release arbitrary files',
    () async {
      final released = <String>[];
      for (final corrupt in [
        {'path': '/user/videos/original.mp4'},
        {'rotationDegrees': 45},
        {'mimeType': 'video/quicktime'},
        {'videoMimeType': 'audio/ac3'},
        {'audioMimeType': 'video/avc'},
        {'displayName': '../fixture.mp4'},
      ]) {
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'pickVideo') return {...valid(), ...corrupt};
          expect(call.method, 'release');
          released.add(call.arguments['token'] as String);
          return null;
        });
        await expectLater(
          input.pickVideo(),
          failure(VideoInputError.unavailable),
        );
      }
      expect(released, List.filled(5, token));
    },
  );

  for (final kind in VideoInputError.values) {
    test(
      'preserves typed ${kind.name} and explicit local retry state',
      () async {
        messenger.setMockMethodCallHandler(channel, (_) async {
          throw PlatformException(
            code: kind == VideoInputError.protectedMedia
                ? 'protected'
                : kind.name,
          );
        });
        await expectLater(
          input.pickVideo(),
          throwsA(
            isA<VideoInputFailure>()
                .having((error) => error.kind, 'kind', kind)
                .having(
                  (error) => error.canChooseLocal,
                  'local retry',
                  kind == VideoInputError.unavailable ||
                      kind == VideoInputError.denied,
                ),
          ),
        );
      },
    );
  }
}
