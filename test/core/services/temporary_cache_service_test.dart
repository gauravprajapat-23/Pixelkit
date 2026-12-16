import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixelkit/core/services/temporary_cache_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('pixelkit/temporary_cache');
  const service = TemporaryCacheService(channel: channel);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const result = {
    'filesRemoved': 2,
    'bytesRemoved': 557,
    'failedFiles': 1,
    'scanIncomplete': true,
  };

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'availability is passive; cleanup never accepts a path, filter or token',
    () async {
      final methods = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.arguments, isNull);
        methods.add(call.method);
        return call.method == 'available' ? true : result;
      });
      expect(await service.available(), isTrue);
      expect(methods, ['available']);
      final receipt = await service.clearExpired();
      expect(
        (
          receipt.filesRemoved,
          receipt.bytesRemoved,
          receipt.failedFiles,
          receipt.scanIncomplete,
        ),
        (2, 557, 1, true),
      );
      expect(methods, ['available', 'clearExpired']);
    },
  );

  test(
    'malformed and contradictory cleanup receipts do not claim success',
    () async {
      for (final invalid in <Object?>[
        null,
        [],
        {...result, 'scanIncomplete': 'false'},
        {...result, 'filesRemoved': -1},
        {...result, 'filesRemoved': 0},
        {...result, 'filesRemoved': 4096},
        {...result, 'bytesRemoved': -2},
        {...result, 'failedFiles': -2},
      ]) {
        messenger.setMockMethodCallHandler(channel, (_) async => invalid);
        await expectLater(
          service.clearExpired(),
          throwsA(
            isA<TemporaryCacheFailure>().having(
              (e) => e.kind,
              'kind',
              TemporaryCacheError.invalidReceipt,
            ),
          ),
        );
      }
    },
  );

  test('unavailable bridge and busy worker produce typed failures', () async {
    expect(await service.available(), isFalse);
    await expectLater(
      service.clearExpired(),
      throwsA(
        isA<TemporaryCacheFailure>().having(
          (e) => e.kind,
          'kind',
          TemporaryCacheError.unavailable,
        ),
      ),
    );
    messenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(
        code: 'busy',
        message: 'never display native files',
      );
    });
    await expectLater(
      service.clearExpired(),
      throwsA(
        isA<TemporaryCacheFailure>().having(
          (e) => e.kind,
          'kind',
          TemporaryCacheError.busy,
        ),
      ),
    );
  });
}
