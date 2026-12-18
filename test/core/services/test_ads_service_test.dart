import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixelkit/core/services/test_ads_service.dart';

Map<String, Object> snapshot(
  TestAdsStatus status,
  TestAdsOutcome outcome, {
  bool available = true,
  bool privacyRequired = false,
}) => {
  'available': available,
  'status': status.name,
  'privacyOptionsRequired': privacyRequired,
  'outcome': outcome.name,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('pixelkit/test_ads');
  const service = TestAdsService(channel: channel);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Matcher failure(TestAdsChannelError kind) =>
      throwsA(isA<TestAdsChannelFailure>().having((e) => e.kind, 'kind', kind));

  test('native debug capability query does not request consent, load, or send payload', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.arguments, isNull);
      expect(call.method, 'capabilities');
      return snapshot(TestAdsStatus.idle, TestAdsOutcome.ok);
    });
    expect(await service.available(), isTrue);
    final state = await service.capabilities();
    expect(state.canLoadTestAd, isFalse);
    expect(state.privacyOptionsRequired, isFalse);
  });

  test('methods use exact action names and accept typed status, never a show command', () async {
    final methods = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      methods.add(call.method);
      expect(call.arguments, isNull);
      return switch (call.method) {
        'requestConsent' => snapshot(
          TestAdsStatus.ready,
          TestAdsOutcome.ok,
          privacyRequired: true,
        ),
        'loadTestAd' => snapshot(
          TestAdsStatus.adReady,
          TestAdsOutcome.ok,
          privacyRequired: true,
        ),
        'showPrivacyOptions' => snapshot(
          TestAdsStatus.blocked,
          TestAdsOutcome.blocked,
          privacyRequired: true,
        ),
        'cancelPending' => snapshot(
          TestAdsStatus.idle,
          TestAdsOutcome.cancelled,
        ),
        _ => throw PlatformException(code: 'unexpected'),
      };
    });
    final fresh = await service.requestConsent();
    expect(fresh.privacyOptionsRequired, isTrue);
    expect(fresh.canLoadTestAd, isTrue);
    final loaded = await service.loadTestAd();
    expect(loaded.status, TestAdsStatus.adReady);
    expect(loaded.canLoadTestAd, isFalse);
    expect((await service.showPrivacyOptions()).canLoadTestAd, isFalse);
    expect((await service.cancelPending()).outcome, TestAdsOutcome.cancelled);
    expect(methods, [
      'requestConsent',
      'loadTestAd',
      'showPrivacyOptions',
      'cancelPending',
    ]);
  });

  test(
    'missing bridge makes capability unavailable without fabrication',
    () async {
      expect(await service.available(), isFalse);
      final state = await service.capabilities();
      expect(state.status, TestAdsStatus.unavailable);
      expect(state.privacyOptionsRequired, isFalse);
      await expectLater(
        service.loadTestAd(),
        failure(TestAdsChannelError.unavailable),
      );
    },
  );

  test('malformed, unknown and contradictory snapshots fail closed', () async {
    for (final payload in <Object?>[
      null,
      const [],
      {'available': true, 'status': 'ready'},
      {
        'available': true,
        'status': 'unknown',
        'privacyOptionsRequired': false,
        'outcome': 'ok',
      },
      {
        'available': true,
        'status': 'ready',
        'privacyOptionsRequired': false,
        'outcome': 'madeUp',
      },
      snapshot(TestAdsStatus.ready, TestAdsOutcome.ok, available: false),
      snapshot(TestAdsStatus.adReady, TestAdsOutcome.offline),
      snapshot(TestAdsStatus.ready, TestAdsOutcome.unavailable),
      snapshot(TestAdsStatus.unavailable, TestAdsOutcome.unavailable),
    ]) {
      messenger.setMockMethodCallHandler(channel, (_) async => payload);
      expect(await service.available(), isFalse);
      await expectLater(
        service.capabilities(),
        failure(TestAdsChannelError.malformed),
      );
    }
  });

  test(
    'retains the diagnostic receipt without allowing a repeated load',
    () async {
      for (final outcome in [
        TestAdsOutcome.busy,
        TestAdsOutcome.blocked,
        TestAdsOutcome.failed,
      ]) {
        messenger.setMockMethodCallHandler(
          channel,
          (_) async => snapshot(TestAdsStatus.adReady, outcome),
        );
        final result = await service.loadTestAd();
        expect(result.outcome, outcome);
        expect(result.status, TestAdsStatus.adReady);
        expect(result.canLoadTestAd, isFalse);
      }
    },
  );

  test('offline/stale load receipts are not authorized and no-fill can retry explicitly', () async {
    for (final outcome in TestAdsOutcome.values) {
      if (outcome == TestAdsOutcome.unavailable) continue;
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => snapshot(TestAdsStatus.ready, outcome),
      );
      final state = await service.capabilities();
      expect(
        state.canLoadTestAd,
        const [
          TestAdsOutcome.ok,
          TestAdsOutcome.noFill,
          TestAdsOutcome.failed,
        ].contains(outcome),
        reason: outcome.name,
      );
    }
  });

  test('does not expose raw native errors or diagnostics', () async {
    messenger.setMockMethodCallHandler(channel, (_) async {
      throw PlatformException(
        code: 'unexpected',
        message: 'raw device ID @ private-log',
        details: 'content://my-document/123',
      );
    });
    await expectLater(
      service.requestConsent(),
      throwsA(
        isA<TestAdsChannelFailure>()
            .having((e) => e.kind, 'kind', TestAdsChannelError.failed)
            .having(
              (e) => e.toString(),
              'diagnostic',
              isNot(contains('private-log')),
            ),
      ),
    );
  });
}
