import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixelkit/core/files/file_input.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('pixelkit/file_input');
  const input = FileInput(channel: channel);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('cancellation is not surfaced as an inaccessible file', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'pickImage');
      expect(call.arguments, {'localOnly': false});
      return null;
    });
    expect(await input.pickImage(), isNull);
  });

  test(
    'local-only import conveys metadata and releases by opaque token',
    () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'pickImage') {
          expect(call.arguments, {'localOnly': true});
          return <String, Object>{
            'token': 'native-token',
            'path': '/private/cache/input/native-token',
            'displayName': 'selected.webp',
            'mimeType': 'image/webp',
            'byteCount': 1024,
            'width': 128,
            'height': 256,
          };
        }
        if (call.method == 'release') {
          expect(call.arguments, {'token': 'native-token'});
        }
        return null;
      });
      final selected = (await input.pickImage(localOnly: true))!;
      expect(selected.displayName, 'selected.webp');
      expect(selected.mimeType, 'image/webp');
      expect(
        (selected.byteCount, selected.width, selected.height),
        (1024, 128, 256),
      );
      await input.release(selected);
      await input.cancel();
      expect(calls, ['pickImage', 'release', 'cancel']);
    },
  );

  const first = '00000000-0000-4000-8000-000000000001';
  const second = '00000000-0000-4000-8000-000000000002';
  const third = '00000000-0000-4000-8000-000000000003';

  Map<String, Object> item(String token, String name, {int bytes = 2048}) => {
    'token': token,
    'path': '/private/cache/pixelkit_input/$token',
    'displayName': name,
    'mimeType': 'image/jpeg',
    'byteCount': bytes,
    'width': 128,
    'height': 256,
  };

  Matcher failure(FileInputError kind) =>
      throwsA(isA<FileInputFailure>().having((e) => e.kind, 'kind', kind));

  test('batch preserves provider order and local-only/limit options', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'pickImages');
      expect(call.arguments, {'localOnly': true, 'limit': 3});
      return [item(second, 'Z.jpg'), item(first, 'A.jpg')];
    });
    final result = (await input.pickImages(localOnly: true, limit: 3))!;
    expect(result.map((image) => image.displayName), ['Z.jpg', 'A.jpg']);
    expect(result.map((image) => image.token), [second, first]);
    expect(() => result.clear(), throwsUnsupportedError);
  });

  test(
    'cancelled batch returns null; no release or successful empty list',
    () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        expect(call.arguments, {'localOnly': false, 'limit': 8});
        return null;
      });
      expect(await input.pickImages(), isNull);
      expect(calls, ['pickImages']);
    },
  );

  test(
    'out-of-range count is rejected before invoking native picker',
    () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return null;
      });
      await expectLater(
        input.pickImages(limit: 0),
        failure(FileInputError.tooMany),
      );
      await expectLater(
        input.pickImages(limit: 9),
        failure(FileInputError.tooMany),
      );
      expect(calls, isEmpty);
    },
  );

  test('channel receipt beyond the requested count is not published', () async {
    final released = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'pickImages') {
        return [item(first, 'A.jpg'), item(second, 'B.jpg')];
      }
      expect(call.method, 'release');
      released.add(call.arguments['token'] as String);
      return null;
    });
    await expectLater(
      input.pickImages(limit: 1),
      failure(FileInputError.tooMany),
    );
    expect(released, [first, second]);
  });

  test('malformed second image releases only identifiable copies', () async {
    final released = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'pickImages') {
        return [
          item(first, 'good.jpg'),
          {...item(second, 'invalid.jpg'), 'width': 0},
          {...item(third, 'other.jpg'), 'path': '/outside/user/other.jpg'},
        ];
      }
      expect(call.method, 'release');
      released.add(call.arguments['token'] as String);
      return null;
    });
    await expectLater(input.pickImages(), failure(FileInputError.unavailable));
    expect(released, [first, second]);
  });

  test('batch bytes capped independently of per-file bytes', () async {
    final released = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'pickImages') {
        return [
          item(first, 'A.jpg', bytes: 32 * 1024 * 1024),
          item(second, 'B.jpg', bytes: 32 * 1024 * 1024),
          item(third, 'C.jpg', bytes: 1),
        ];
      }
      expect(call.method, 'release');
      released.add(call.arguments['token'] as String);
      return null;
    });
    await expectLater(
      input.pickImages(),
      failure(FileInputError.batchOversized),
    );
    expect(released, [first, second, third]);
  });

  test('native failures are typed and keep local retry action', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'pickImages');
      throw PlatformException(code: 'unavailable');
    });
    await expectLater(
      input.pickImages(),
      throwsA(
        isA<FileInputFailure>().having(
          (e) => e.canChooseLocal,
          'local retry',
          isTrue,
        ),
      ),
    );
  });

  for (final kind in FileInputError.values) {
    test('preserves ${kind.name} as a typed error', () async {
      messenger.setMockMethodCallHandler(channel, (_) async {
        throw PlatformException(code: kind.name);
      });
      await expectLater(
        input.pickImage(),
        throwsA(
          isA<FileInputFailure>()
              .having((failure) => failure.kind, 'kind', kind)
              .having(
                (failure) => failure.canChooseLocal,
                'local fallback',
                kind == FileInputError.unavailable ||
                    kind == FileInputError.denied,
              ),
        ),
      );
    });
  }

  test(
    'malformed native data cannot be confused for a successful selection',
    () async {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => {'token': 'one'},
      );
      await expectLater(input.pickImage(), throwsA(isA<FileInputFailure>()));
    },
  );
}
