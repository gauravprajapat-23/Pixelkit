import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixelkit/core/files/video_input.dart';
import 'package:pixelkit/core/services/video_edit_service.dart';
import 'package:pixelkit/features/video/video_edit_plan.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('pixelkit/video_edit');
  const service = VideoEditService(channel: channel);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const sourceToken = '00000000-0000-4000-8000-000000000001';
  const resultToken = '00000000-0000-4000-8000-000000000002';

  ImportedVideo source({
    String token = sourceToken,
    String codec = 'video/avc',
    String? audio = 'audio/mp4a-latm',
  }) => ImportedVideo(
    token: token,
    path: '/private/cache/pixelkit_video_input/$sourceToken',
    displayName: 'source.mp4',
    mimeType: 'video/mp4',
    byteCount: 9831,
    durationMs: 4000,
    width: 1920,
    height: 1080,
    rotationDegrees: 0,
    videoMimeType: codec,
    audioMimeType: audio,
  );

  TrimVideoPlan trim() =>
      TrimVideoPlan(sourceDurationMs: 4000, startMs: 250, endMs: 2250);

  CompressVideoPlan compress() => CompressVideoPlan(
    sourceDurationMs: 4000,
    displayedSourceHeight: 1080,
    maxDisplayedHeight: 720,
    videoBitrateKbps: 1100,
  );

  Map<String, Object?> receipt({int durationMs = 2030, bool hasAudio = true}) =>
      {
        'token': resultToken,
        'path': '/private/cache/pixelkit_output/$resultToken',
        'mimeType': 'video/mp4',
        'byteCount': 7123,
        'durationMs': durationMs,
        'width': 1280,
        'height': 720,
        'hasAudio': hasAudio,
      };

  Matcher failure(VideoEditError expected) =>
      throwsA(isA<VideoEditFailure>().having((e) => e.kind, 'kind', expected));
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'an ordinary build without native registration remains unavailable',
    () async {
      expect(await service.available(), isFalse);
      await expectLater(
        service.edit(source(), trim()),
        failure(VideoEditError.unavailable),
      );
    },
  );

  test(
    'capability can be true even when a real edit reports hardware failure',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'available') return true;
        throw PlatformException(code: 'unsupported');
      });
      expect(await service.available(), isTrue);
      await expectLater(
        service.edit(source(), trim()),
        failure(VideoEditError.unsupported),
      );
    },
  );

  test(
    'trim sends only a source UUID plus times; returns actual native receipt',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'release') {
          expect(call.arguments, {'token': resultToken});
          return null;
        }
        expect(call.method, 'edit');
        expect(call.arguments, {
          'sourceToken': sourceToken,
          'plan': {'kind': 'trim', 'startMs': 250, 'endMs': 2250},
        });
        return receipt();
      });

      final result = await service.edit(source(), trim());
      expect(result.stage.token, resultToken);
      expect(result.stage.path, '/private/cache/pixelkit_output/$resultToken');
      expect(result.byteCount, 7123);
      expect(result.durationMs, 2030);
      expect((result.displayWidth, result.displayHeight), (1280, 720));
      expect(result.hasAudio, isTrue);
      await service.release(result);
    },
  );

  test(
    'silent compress sends height and bitrate; no fabricated audio track',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.arguments, {
          'sourceToken': sourceToken,
          'plan': {
            'kind': 'compress',
            'maxDisplayedHeight': 720,
            'videoBitrateBitsPerSecond': 1100000,
          },
        });
        return receipt(durationMs: 4000, hasAudio: false);
      });
      final result = await service.edit(source(audio: null), compress());
      expect(result.hasAudio, isFalse);
      expect(result.mimeType, 'video/mp4');
    },
  );

  test(
    'edit cannot use a caller path as token or treat HEVC as verified',
    () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return null;
      });
      await expectLater(
        service.edit(source(token: '/sdcard/other.mp4'), trim()),
        failure(VideoEditError.invalidSource),
      );
      await expectLater(
        service.edit(source(codec: 'video/hevc'), trim()),
        failure(VideoEditError.unsupported),
      );
      expect(calls, isEmpty);
    },
  );

  test(
    'silent, off-duration or oversized output never gets a Save receipt',
    () async {
      final released = <String>[];
      for (final bad in [
        {'hasAudio': false},
        {'height': 1080},
        {'durationMs': 4500},
        {'byteCount': videoEditMaxBytes + 1},
        {'mimeType': 'video/quicktime'},
      ]) {
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'edit') {
            return {...receipt(durationMs: 4000), ...bad};
          }
          expect(call.method, 'release');
          released.add(call.arguments['token'] as String);
          return null;
        });
        await expectLater(
          service.edit(source(), compress()),
          failure(VideoEditError.verification),
        );
      }
      expect(released, List.filled(5, resultToken));
    },
  );

  test(
    'an arbitrary output path cannot expose or delete an existing file',
    () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return {...receipt(), 'path': '/sdcard/video/preexisting.mp4'};
      });
      await expectLater(
        service.edit(source(), trim()),
        failure(VideoEditError.verification),
      );
      expect(calls, ['edit']);
    },
  );

  test('cancellation stays typed and cannot produce a receipt', () async {
    final pending = Completer<Object?>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'edit') return pending.future;
      expect(call.method, 'cancel');
      pending.completeError(PlatformException(code: 'cancelled'));
      return null;
    });
    final running = service.edit(source(), trim());
    final checked = expectLater(running, failure(VideoEditError.cancelled));
    await service.cancel();
    await checked;
  });

  for (final code in ['busy', 'invalidRequest', 'storage', 'failed']) {
    test('native $code is typed and safe to display', () async {
      messenger.setMockMethodCallHandler(channel, (_) async {
        throw PlatformException(code: code, message: '/private/provider/path');
      });
      await expectLater(
        service.edit(source(), trim()),
        throwsA(
          isA<VideoEditFailure>()
              .having((e) => e.kind.name, 'kind', code)
              .having(
                (e) => e.message.contains('/private/'),
                'has raw path',
                false,
              ),
        ),
      );
    });
  }
}
