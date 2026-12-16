import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixelkit/core/files/file_input.dart';
import 'package:pixelkit/core/services/text_recognition.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const native = MethodChannel('pixelkit/text_recognition');
  const ocr = TextRecognitionService(channel: native);
  const imported = ImportedImage(
    token: '11111111-2222-3333-4444-555555555555',
    path: '/private/not-to-be-sent',
    displayName: 'private-photo.jpg',
    mimeType: 'image/jpeg',
    byteCount: 803,
    width: 1024,
    height: 720,
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(native, null));

  Matcher code(TextRecognitionError value) => throwsA(
    isA<TextRecognitionException>().having((e) => e.code, 'code', value),
  );

  test(
    'passes the opaque input token only and preserves local result text',
    () async {
      messenger.setMockMethodCallHandler(native, (call) async {
        expect(call.method, 'recognize');
        expect(call.arguments, {'token': imported.token});
        return '  Áccent\nLine two!  ';
      });
      expect(await ocr.recognize(imported), '  Áccent\nLine two!  ');
    },
  );

  test('no text and cancellation are distinct outcomes', () async {
    var invocation = 0;
    messenger.setMockMethodCallHandler(native, (_) async {
      invocation++;
      return invocation == 1 ? '' : null;
    });
    expect(await ocr.recognize(imported), '');
    expect(await ocr.recognize(imported), isNull);
  });

  test(
    'cancel dispatches without sending image path, URI, or result text',
    () async {
      messenger.setMockMethodCallHandler(native, (call) async {
        expect(call.method, 'cancel');
        expect(call.arguments, isNull);
        return null;
      });
      await ocr.cancel();
    },
  );

  test('missing channel is an explicit unavailable state', () async {
    await expectLater(
      ocr.recognize(imported),
      code(TextRecognitionError.unavailable),
    );
  });

  for (final error in TextRecognitionError.values) {
    test('maps ${error.name} without exposing native details', () async {
      messenger.setMockMethodCallHandler(native, (_) async {
        throw PlatformException(
          code: error.name,
          message: 'do not surface private-photo.jpg',
          details: 'never surface recognized text',
        );
      });
      await expectLater(ocr.recognize(imported), code(error));
    });
  }

  test('unknown channel error is mapped to recognitionFailed', () async {
    messenger.setMockMethodCallHandler(native, (_) async {
      throw PlatformException(code: 'unknown');
    });
    await expectLater(
      ocr.recognize(imported),
      code(TextRecognitionError.recognitionFailed),
    );
  });

  test(
    'cannot mistake malformed native response or over-limit text for success',
    () async {
      var invocation = 0;
      messenger.setMockMethodCallHandler(native, (_) async {
        invocation++;
        return invocation == 1
            ? {'text': 'wrong response structure'}
            : 'a' * (maxRecognizedTextUnits + 1);
      });
      await expectLater(
        ocr.recognize(imported),
        code(TextRecognitionError.recognitionFailed),
      );
      await expectLater(
        ocr.recognize(imported),
        code(TextRecognitionError.resultTooLong),
      );
    },
  );
}
