import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixelkit/app/pixelkit_app.dart';
import 'package:pixelkit/app/preferences.dart';
import 'package:pixelkit/app/session.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('stored settings restore and ordered changes persist', () async {
    SharedPreferences.setMockInitialValues({
      'onboarding.complete.v1': true,
      'appearance.theme.v1': 'dark',
    });
    final preferences = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        preferenceStoreProvider.overrideWithValue(
          DevicePreferences(preferences),
        ),
      ],
    );
    addTearDown(container.dispose);
    expect(container.read(appSessionProvider).introComplete, isTrue);
    expect(container.read(appSessionProvider).appearance, ThemeMode.dark);
    final controller = container.read(appSessionProvider.notifier);
    controller.setAppearance(ThemeMode.light);
    controller.setAppearance(ThemeMode.system);
    await Future<void>.delayed(Duration.zero);
    await preferences.reload();
    expect(DevicePreferences(preferences).appearance, ThemeMode.system);
    expect(preferences.getString('appearance.theme.v1'), 'system');
  });

  test('invalid stored preferences fall back to safe defaults', () async {
    SharedPreferences.setMockInitialValues({
      'onboarding.complete.v1': 'bad',
      'appearance.theme.v1': 123,
    });
    final store = DevicePreferences(await SharedPreferences.getInstance());
    expect(store.introComplete, isFalse);
    expect(store.appearance, ThemeMode.system);
  });

  testWidgets('onboarding, tools and history expose honest empty states', (
    tester,
  ) async {
    await tester.pumpWidget(const ProviderScope(child: PixelKitApp()));
    expect(find.text('Get started'), findsOneWidget);
    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('View tools'));
    await tester.pumpAndSettle();
    expect(find.text('No tools released in this build'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.history_outlined));
    await tester.pumpAndSettle();
    expect(find.text('No exports yet'), findsOneWidget);
  });

  testWidgets('review route opens a separate compressor editor', (
    tester,
  ) async {
    await tester.pumpWidget(
      const ProviderScope(child: PixelKitApp(enableToolPreview: true)),
    );
    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('All tools'));
    await tester.tap(find.text('All tools'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Image Compressor'));
    await tester.tap(find.text('Image Compressor'));
    await tester.pumpAndSettle();
    expect(find.text('Choose photo'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Image Compressor'), findsOneWidget);
    final search = find.byType(TextField);
    await tester.ensureVisible(search);
    await tester.enterText(search, 'pixels');
    await tester.pumpAndSettle();
    expect(find.text('Image Compressor'), findsNothing);
    await tester.ensureVisible(find.text('Image Resizer'));
    await tester.tap(find.text('Image Resizer'));
    await tester.pumpAndSettle();
    expect(find.text('Resize to exact pixels'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.ensureVisible(search);
    await tester.enterText(search, 'webp');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Image Converter'));
    await tester.tap(find.text('Image Converter'));
    await tester.pumpAndSettle();
    expect(find.text('Convert to another format'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.ensureVisible(search);
    await tester.enterText(search, 'crop');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Crop Photo'));
    await tester.tap(find.text('Crop Photo'));
    await tester.pumpAndSettle();
    expect(find.text('Crop to the frame you want'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.ensureVisible(search);
    await tester.enterText(search, 'mirror');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Rotate & Flip'));
    await tester.tap(find.text('Rotate & Flip'));
    await tester.pumpAndSettle();
    expect(find.text('Rotate or mirror your photo'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.ensureVisible(search);
    await tester.enterText(search, 'stamp');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Watermark'));
    await tester.tap(find.text('Watermark'));
    await tester.pumpAndSettle();
    expect(find.text('Add a text or photo watermark'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.ensureVisible(search);
    await tester.enterText(search, 'mono');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Photo Filters'));
    await tester.tap(find.text('Photo Filters'));
    await tester.pumpAndSettle();
    expect(find.text('Adjust the look of your photo'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.ensureVisible(search);
    await tester.enterText(search, 'print sheet');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Passport Photo'));
    await tester.tap(find.text('Passport Photo'));
    await tester.pumpAndSettle();
    expect(find.text('Arrange a print sheet'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.ensureVisible(search);
    await tester.enterText(search, 'pictures to document');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Images to PDF'));
    await tester.tap(find.text('Images to PDF'));
    await tester.pumpAndSettle();
    expect(find.text('One photo per page'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.ensureVisible(search);
    await tester.enterText(search, 'barcode');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('QR Generator'));
    await tester.tap(find.text('QR Generator'));
    await tester.pumpAndSettle();
    expect(find.text('Turn text or a link into a QR code'), findsOneWidget);
  });

  testWidgets(
    'native review tools need registration and device video capabilities',
    (tester) async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const flag = MethodChannel('pixelkit/native_preview');
      const video = MethodChannel('pixelkit/video_edit');
      var ready = false;
      messenger.setMockMethodCallHandler(
        flag,
        (_) async => {'ocr': true, 'video': true},
      );
      messenger.setMockMethodCallHandler(video, (_) async => ready);
      addTearDown(() {
        messenger.setMockMethodCallHandler(flag, null);
        messenger.setMockMethodCallHandler(video, null);
      });

      Future<void> openCatalog({required Key key, required bool review}) async {
        await tester.pumpWidget(
          ProviderScope(
            key: key,
            child: PixelKitApp(enableToolPreview: review),
          ),
        );
        await tester.tap(find.text('Get started'));
        await tester.pumpAndSettle();
        final browse = find.text(review ? 'All tools' : 'View tools');
        await tester.ensureVisible(browse);
        await tester.tap(browse);
        await tester.pumpAndSettle();
      }

      await openCatalog(key: const ValueKey(1), review: false);
      expect(find.text('No tools released in this build'), findsOneWidget);
      await openCatalog(key: const ValueKey(2), review: true);
      await tester.enterText(find.byType(TextField), 'video');
      await tester.pumpAndSettle();
      expect(find.text('No matching tools'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Latin');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Text from Image'));
      await tester.tap(find.text('Text from Image'));
      await tester.pumpAndSettle();
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.text('Text from Image'), findsOneWidget);

      ready = true;
      await openCatalog(key: const ValueKey(3), review: true);
      await tester.enterText(find.byType(TextField), 'cut mp4');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Trim Video'));
      await tester.tap(find.text('Trim Video'));
      await tester.pumpAndSettle();
      expect(find.text('Choose MP4'), findsOneWidget);
    },
  );

  testWidgets('PDF editors stay hidden if the native PDF gate is absent', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const pdfPages = MethodChannel('pixelkit/pdf_pages');
    final checks = <String>[];
    messenger.setMockMethodCallHandler(pdfPages, (call) async {
      checks.add(call.method);
      return false;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(pdfPages, null));
    await tester.pumpWidget(
      const ProviderScope(child: PixelKitApp(enableToolPreview: true)),
    );
    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('All tools'));
    await tester.tap(find.text('All tools'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'PDF');
    await tester.pumpAndSettle();

    expect(checks, ['available']);
    expect(find.text('Images to PDF'), findsOneWidget);
    expect(find.text('PDF Merge'), findsNothing);
    expect(find.text('PDF Split'), findsNothing);
  });

  testWidgets('Test ads is debug opt-in and Settings probes passively', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('pixelkit/test_ads');
    final calls = <String>[];
    var nativeReady = false;
    var pageKey = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (!nativeReady) return {'available': true};
      return <String, Object>{
        'available': true,
        'status': 'idle',
        'privacyOptionsRequired': false,
        'outcome': 'ok',
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Future<void> openSettings({required bool preview}) async {
      await tester.pumpWidget(
        ProviderScope(
          key: ValueKey(++pageKey),
          child: PixelKitApp(enableToolPreview: preview),
        ),
      );
      await tester.tap(find.text('Get started'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();
    }

    await openSettings(preview: false);
    expect(calls, isEmpty);
    expect(find.text('Test ads'), findsNothing);

    await openSettings(preview: true);
    expect(find.text('Test ads'), findsNothing);
    expect(tester.takeException(), isNull);

    nativeReady = true;
    await openSettings(preview: true);
    final testAds = find.text('Test ads');
    await tester.ensureVisible(testAds);
    await tester.tap(testAds);
    await tester.pumpAndSettle();
    expect(find.text('Test ads'), findsOneWidget);
    expect(calls, isNotEmpty);
    expect(calls.every((method) => method == 'capabilities'), isTrue);
  });

  testWidgets('temporary files route only appears for a native capability', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('pixelkit/temporary_cache');
    final calls = <String>[];
    var available = false;
    var pageKey = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      expect(call.method, 'available');
      return available;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    Future<void> openSettings() async {
      await tester.pumpWidget(
        ProviderScope(key: ValueKey(++pageKey), child: const PixelKitApp()),
      );
      await tester.tap(find.text('Get started'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();
    }

    await openSettings();
    expect(find.text('Temporary files'), findsNothing);
    available = true;
    await openSettings();
    final temporary = find.text('Temporary files');
    await tester.ensureVisible(temporary);
    await tester.tap(temporary);
    await tester.pumpAndSettle();
    expect(find.text('Clear expired files'), findsOneWidget);
    expect(calls, ['available', 'available', 'available']);
  });

  testWidgets('packaged PDFium notices are independent of the PDF tool gate', (
    tester,
  ) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const notices = MethodChannel('pixelkit/pdfium_notices');
    const pages = MethodChannel('pixelkit/pdf_pages');
    var hasPackage = false;
    var noticesQueries = 0;
    var pagesQueries = 0;
    messenger.setMockMethodCallHandler(notices, (call) async {
      expect(call.method, 'available');
      noticesQueries++;
      return hasPackage;
    });
    messenger.setMockMethodCallHandler(pages, (_) async {
      pagesQueries++;
      return false;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(notices, null);
      messenger.setMockMethodCallHandler(pages, null);
    });

    Future<void> settings({required bool bundled}) async {
      hasPackage = bundled;
      await tester.pumpWidget(
        ProviderScope(
          key: ValueKey(bundled),
          child: const PixelKitApp(enableToolPreview: false),
        ),
      );
      await tester.tap(find.text('Get started'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.settings_outlined));
      await tester.pumpAndSettle();
    }

    await settings(bundled: false);
    expect(find.text('PDFium native notices'), findsNothing);
    await settings(bundled: true);
    expect(find.text('PDFium native notices'), findsOneWidget);
    expect(find.text('Open-source licenses'), findsOneWidget);
    expect(noticesQueries, 2);
    expect(pagesQueries, 0);
  });

  testWidgets('wide devices get a navigation rail and theme selection works', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const ProviderScope(child: PixelKitApp()));
    await tester.tap(find.text('Skip introduction'));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationRail), findsOneWidget);
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use device setting'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark').last);
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );
  });

  testWidgets('narrow onboarding scrolls at 2x text scale', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 480);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(const ProviderScope(child: PixelKitApp()));
    await tester.ensureVisible(find.text('Get started'));
    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
