import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixelkit/core/files/pdf_input.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('pixelkit/pdf_input');
  const picker = PdfInput(channel: channel);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const first = '00000000-0000-4000-8000-000000000001';
  const second = '00000000-0000-4000-8000-000000000002';
  const third = '00000000-0000-4000-8000-000000000003';

  Map<String, Object> item(String token, {int bytes = 128}) => {
    'token': token,
    'path': '/private/cache/pixelkit_pdf_input/$token',
    'displayName': 'document-${token.substring(token.length - 1)}.pdf',
    'mimeType': 'application/pdf',
    'byteCount': bytes,
  };
  Matcher fails(PdfInputError kind) => throwsA(
    isA<PdfInputFailure>().having((error) => error.kind, 'kind', kind),
  );

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'single PDF uses local-only picker and releases by token only',
    () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'pickPdf') {
          expect(call.arguments, {'localOnly': true});
          return item(first);
        }
        if (call.method == 'release') {
          expect(call.arguments, {'token': first});
        }
        return null;
      });
      final pdf = (await picker.pickPdf(localOnly: true))!;
      expect(pdf.displayName, 'document-1.pdf');
      expect(pdf.byteCount, 128);
      expect(pdf.mimeType, 'application/pdf');
      await picker.release(pdf);
      await picker.cancel();
      expect(calls, ['pickPdf', 'release', 'cancel']);
    },
  );

  test('batch sends limit and preserves provider order', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'pickPdfs');
      expect(call.arguments, {'localOnly': true, 'limit': 2});
      return [item(second), item(first)];
    });
    final result = (await picker.pickPdfs(localOnly: true, limit: 2))!;
    expect(result.map((pdf) => pdf.token), [second, first]);
    expect(() => result.clear(), throwsUnsupportedError);
  });

  test('picker cancellation does not report an incomplete PDF', () async {
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    expect(await picker.pickPdf(), isNull);
    expect(await picker.pickPdfs(), isNull);
  });

  test('request limits validated before native call', () async {
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return null;
    });
    await expectLater(picker.pickPdfs(limit: 0), fails(PdfInputError.tooMany));
    await expectLater(picker.pickPdfs(limit: 9), fails(PdfInputError.tooMany));
    expect(calls, isEmpty);
  });

  test('unknown provider paths are never released on invalid batch', () async {
    final released = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'pickPdfs') {
        return [
          item(first),
          {...item(second), 'path': '/user/source.pdf'},
          {...item(third), 'mimeType': 'image/jpeg'},
        ];
      }
      expect(call.method, 'release');
      released.add(call.arguments['token'] as String);
      return null;
    });
    await expectLater(picker.pickPdfs(), fails(PdfInputError.unavailable));
    expect(released, [first, third]);
  });

  test('malformed single result releases any verified private token', () async {
    final released = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'pickPdf') {
        return {...item(first), 'displayName': 'bad/file.pdf'};
      }
      expect(call.method, 'release');
      released.add(call.arguments['token'] as String);
      return null;
    });
    await expectLater(picker.pickPdf(), fails(PdfInputError.unavailable));
    expect(released, [first]);
  });

  test(
    'exact cumulative cap passes; larger batch is refused & released',
    () async {
      final released = <String>[];
      var overLimit = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'pickPdfs') {
          return [
            item(first, bytes: 16 * 1024 * 1024),
            item(second, bytes: 16 * 1024 * 1024),
            if (overLimit) item(third, bytes: 1),
          ];
        }
        expect(call.method, 'release');
        released.add(call.arguments['token'] as String);
        return null;
      });
      expect(await picker.pickPdfs(), hasLength(2));
      expect(released, isEmpty);
      overLimit = true;
      await expectLater(picker.pickPdfs(), fails(PdfInputError.batchOversized));
      expect(released, [first, second, third]);
    },
  );

  for (final kind in PdfInputError.values) {
    test('preserves typed ${kind.name} and correct local retry', () async {
      messenger.setMockMethodCallHandler(channel, (_) async {
        throw PlatformException(code: kind.name);
      });
      await expectLater(
        picker.pickPdfs(),
        throwsA(
          isA<PdfInputFailure>()
              .having((error) => error.kind, 'kind', kind)
              .having(
                (error) => error.canChooseLocal,
                'local retry',
                kind == PdfInputError.unavailable ||
                    kind == PdfInputError.denied,
              ),
        ),
      );
    });
  }
}
