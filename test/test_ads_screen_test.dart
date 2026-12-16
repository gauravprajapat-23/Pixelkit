import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixelkit/features/settings/test_ads_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('pixelkit/test_ads');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Map<String, Object> native(
    String status, {
    String outcome = 'ok',
    bool privacy = false,
    bool available = true,
  }) => {
    'available': available,
    'status': status,
    'privacyOptionsRequired': privacy,
    'outcome': outcome,
  };

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<void> mount(WidgetTester tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.view.physicalSize = const Size(520, 980);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: TestAdsScreen()));
    await tester.pumpAndSettle();
  }

  Future<void> tap(
    WidgetTester tester,
    String label, {
    bool settle = true,
  }) async {
    final finder = find.text(label);
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pump();
    if (settle) await tester.pumpAndSettle();
  }

  bool canLoad(WidgetTester tester) =>
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Load sample ad'),
          )
          .onPressed !=
      null;

  testWidgets(
    'mount probes only; consent, demo load and privacy are separate user actions',
    (tester) async {
      final calls = <String>[];
      var loads = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.arguments, isNull);
        calls.add(call.method);
        return switch (call.method) {
          'capabilities' => native('idle'),
          'requestConsent' => native('ready', privacy: true),
          'loadTestAd' =>
            ++loads == 1
                ? native('ready', outcome: 'noFill', privacy: true)
                : native('adReady', privacy: true),
          'showPrivacyOptions' => native(
            'blocked',
            outcome: 'blocked',
            privacy: true,
          ),
          'cancelPending' => native('idle', outcome: 'cancelled'),
          _ => throw PlatformException(code: 'unexpected'),
        };
      });

      await mount(tester);
      expect(calls, ['capabilities']);
      expect(find.text('Privacy choices'), findsNothing);
      expect(canLoad(tester), isFalse);
      await tap(tester, 'Check ad consent');
      expect(canLoad(tester), isTrue);
      expect(find.text('Privacy choices'), findsOneWidget);
      await tap(tester, 'Load sample ad');
      expect(
        find.text('No sample ad was available. Try again later.'),
        findsOneWidget,
      );
      expect(canLoad(tester), isTrue);
      await tap(tester, 'Load sample ad');
      expect(find.text('Test ad loaded (not shown)'), findsOneWidget);
      expect(canLoad(tester), isFalse);
      expect(find.text('Show ad'), findsNothing);
      expect(find.text('Watch ad'), findsNothing);
      await tap(tester, 'Privacy choices');
      expect(find.text('Test ad loaded (not shown)'), findsNothing);
      expect(
        find.text('A test ad request is not permitted right now.'),
        findsOneWidget,
      );
      expect(canLoad(tester), isFalse);
      expect(calls, [
        'capabilities',
        'requestConsent',
        'loadTestAd',
        'loadTestAd',
        'showPrivacyOptions',
      ]);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(calls.last, 'cancelPending');
    },
  );

  testWidgets(
    'malformed data clears the last ready state; disabled build makes no request',
    (tester) async {
      final calls = <String>[];
      var probes = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return switch (call.method) {
          'capabilities' =>
            ++probes == 1
                ? native('idle')
                : native(
                    'unavailable',
                    available: false,
                    outcome: 'unavailable',
                  ),
          'requestConsent' => native('ready'),
          'loadTestAd' => {'status': 'adReady'},
          'cancelPending' => native('idle', outcome: 'cancelled'),
          _ => throw PlatformException(code: 'unexpected'),
        };
      });
      await mount(tester);
      await tap(tester, 'Check ad consent');
      expect(canLoad(tester), isTrue);
      await tap(tester, 'Load sample ad');
      expect(
        find.text('Could not confirm the test ads status.'),
        findsOneWidget,
      );
      expect(find.text('Test ad loaded (not shown)'), findsNothing);
      expect(find.text('Load sample ad'), findsNothing);
      await tap(tester, 'Check availability');
      expect(
        find.text('Test ads are unavailable in this build.'),
        findsOneWidget,
      );
      expect(find.text('Check ad consent'), findsNothing);
      expect(find.text('Privacy choices'), findsNothing);
      expect(calls, [
        'capabilities',
        'requestConsent',
        'loadTestAd',
        'capabilities',
      ]);
    },
  );

  testWidgets(
    'background invalidates a late loaded ad and resumes with a passive check only',
    (tester) async {
      final calls = <String>[];
      final loading = Completer<Object?>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return switch (call.method) {
          'capabilities' => native('idle'),
          'requestConsent' => native('ready'),
          'loadTestAd' => await loading.future,
          'cancelPending' => native('idle', outcome: 'cancelled'),
          _ => throw PlatformException(code: 'unexpected'),
        };
      });
      await mount(tester);
      await tap(tester, 'Check ad consent');
      expect(canLoad(tester), isTrue);
      await tap(tester, 'Load sample ad', settle: false);
      await tester.pump(const Duration(milliseconds: 20));
      expect(calls.last, 'loadTestAd');
      expect(find.text('Loading sample ad…'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(calls.last, 'cancelPending');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(calls.last, 'capabilities');
      loading.complete(native('adReady'));
      await tester.pumpAndSettle();
      expect(find.text('Test ad loaded (not shown)'), findsNothing);
      expect(
        find.text('Check ad consent before loading a sample.'),
        findsOneWidget,
      );
      expect(canLoad(tester), isFalse);
      expect(calls, [
        'capabilities',
        'requestConsent',
        'loadTestAd',
        'cancelPending',
        'capabilities',
      ]);
    },
  );

  testWidgets(
    'offline status is non-blocking and pop discards a pending consent result',
    (tester) async {
      final wait = Completer<Object?>();
      final calls = <String>[];
      var requests = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return switch (call.method) {
          'capabilities' => native('idle'),
          'requestConsent' =>
            ++requests == 1
                ? native('blocked', outcome: 'offline')
                : await wait.future,
          'cancelPending' => native('idle', outcome: 'cancelled'),
          _ => throw PlatformException(code: 'unexpected'),
        };
      });
      await mount(tester);
      await tap(tester, 'Check ad consent');
      expect(
        find.text('You’re offline. Your file tools still work.'),
        findsOneWidget,
      );
      expect(canLoad(tester), isFalse);
      await tap(tester, 'Check ad consent', settle: false);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      wait.complete(native('ready'));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(calls, [
        'capabilities',
        'requestConsent',
        'requestConsent',
        'cancelPending',
      ]);
    },
  );
}
