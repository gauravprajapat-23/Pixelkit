import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixelkit/features/settings/settings_info.dart';

void main() {
  for (final hasOcr in [false, true]) {
    testWidgets('privacy matches the native OCR capability ($hasOcr)', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: SettingsInfo(hasOcr: hasOcr)),
        ),
      );
      await tester.tap(find.text('Privacy'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('The SDK may'),
        hasOcr ? findsOneWidget : findsNothing,
      );
      expect(find.text('This build does not show ads.'), findsOneWidget);
      expect(find.textContaining('Clearing History'), findsOneWidget);
      expect(find.textContaining('SDK can start'), findsNothing);
    });
  }

  testWidgets('debug consent disclosure is separate from ordinary file tools', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: SettingsInfo(hasOcr: false, hasTestAds: true)),
      ),
    );
    expect(find.text('Test ads'), findsOneWidget);
    await tester.tap(find.text('Privacy'));
    await tester.pumpAndSettle();
    expect(find.text('This build does not show ads.'), findsOneWidget);
    expect(find.textContaining('SDK can start'), findsOneWidget);
    expect(find.textContaining('can contact Google'), findsOneWidget);
    expect(find.textContaining('do not require these tools'), findsOneWidget);
  });

  testWidgets('help and licenses work on narrow screens at 2x text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: SettingsInfo(hasOcr: false)),
        ),
      ),
    );
    await tester.tap(find.text('File & export help'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Android’s picker'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    final legal = find.text('Open-source licenses');
    await tester.ensureVisible(legal);
    await tester.tap(legal);
    await tester.pumpAndSettle();
    expect(find.text('PixelKit'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
