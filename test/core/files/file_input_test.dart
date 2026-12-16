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
