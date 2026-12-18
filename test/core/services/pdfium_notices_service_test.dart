import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixelkit/core/services/pdfium_notices_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('pixelkit/pdfium_notices');
  const service = PdfiumNoticesService();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final names = ['LICENSE', for (var i = 0; i < 21; i++) 'notice$i.txt'];

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('passive capability rejects missing, errors and non-booleans', () async {
    expect(await service.available(), isFalse);
    for (final result in [null, 'true', 1, false, true]) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'available');
        expect(call.arguments, isNull);
        return result;
      });
      expect(await service.available(), result == true);
    }
    messenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(code: 'unavailable');
    });
    expect(await service.available(), isFalse);
  });

  test(
    'lists ordered safe names and reads only explicit names verbatim',
    () async {
      const original = 'Copyright 2026\r\n   original line\n\n';
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'list':
            expect(call.arguments, isNull);
            return names;
          case 'read':
            expect(call.arguments, {'name': 'LICENSE'});
            return original;
          default:
            throw StateError('Unexpected method');
        }
      });
      expect(await service.notices(), names);
      expect(await service.notice('LICENSE'), original);
      for (final name in [
        '../LICENSE',
        'licenses/icu.txt',
        'LICENSE\n',
        'file:///LICENSE',
      ]) {
        await expectLater(
          service.notice(name),
          throwsA(isA<PdfiumNoticesFailure>()),
        );
      }
    },
  );

  test('fails closed for unsafe, duplicate or partial inventory', () async {
    for (final result in [
      names.take(21).toList(),
      [for (var i = 0; i < 22; i++) 'LICENSE'],
      [...names.take(21), '../invalid.txt'],
      [...names.take(21), 'with space.txt'],
      [...names.take(21), 1],
    ]) {
      messenger.setMockMethodCallHandler(channel, (_) async => result);
      await expectLater(
        service.notices(),
        throwsA(isA<PdfiumNoticesFailure>()),
      );
    }
  });

  test('never returns a malformed, empty or oversized read', () async {
    for (final result in [null, '', 'x' * 32769, '💾' * 9000, <String>[]]) {
      messenger.setMockMethodCallHandler(channel, (_) async => result);
      await expectLater(
        service.notice('LICENSE'),
        throwsA(isA<PdfiumNoticesFailure>()),
      );
    }
  });
}
