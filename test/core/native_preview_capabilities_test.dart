import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixelkit/app/native_preview_capabilities.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('pixelkit/native_preview');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('missing plugin keeps both optional capabilities hidden', () async {
    final found = await NativePreviewCapabilities.read();
    expect(found.video, isFalse);
    expect(found.ocr, isFalse);
  });

  test(
    'only actual boolean registrations are accepted independently',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'capabilities');
        return {'video': true, 'ocr': 'true'};
      });
      final found = await NativePreviewCapabilities.read();
      expect(found.video, isTrue);
      expect(found.ocr, isFalse);
    },
  );

  test(
    'native exceptions and malformed capabilities do not unlock features',
    () async {
      for (final reply in [null, 'available']) {
        messenger.setMockMethodCallHandler(channel, (_) async => reply);
        final found = await NativePreviewCapabilities.read();
        expect(found.video || found.ocr, isFalse);
      }
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(code: 'unavailable'),
      );
      final found = await NativePreviewCapabilities.read();
      expect(found.video || found.ocr, isFalse);
    },
  );
}
