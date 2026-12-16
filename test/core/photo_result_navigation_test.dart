import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:pixelkit/features/photo_editor/photo_result_navigation.dart';
import 'package:pixelkit/features/resizer/resizer_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const input = MethodChannel('pixelkit/file_input');
  const output = MethodChannel('pixelkit/file_export');
  const sourceToken = '4e43af17-ff63-4dfc-94b2-474d615b0cfe';
  late Directory directory;
  late Directory staging;
  late File original;
  late File savedFile;
  late List<int> originalBytes;
  late List<PhotoVerifiedResultReceipt> receipts;
  late List<PhotoVerifiedResultReceipt> departures;
  late List<String> allocations;
  late List<String> releases;
  late GlobalKey<NavigatorState> navigator;
  late bool allowSave;
  late bool failAllocation;
  late Completer<void>? allocatePause;
  late int shares;

  File stage(String token) => File('${staging.path}/$token');

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('pixelkit_result_nav');
    staging = await Directory('${directory.path}/pixelkit_output').create();
    originalBytes = img.encodePng(
      img.Image(width: 30, height: 20, numChannels: 4)
        ..clear(img.ColorRgba8(40, 150, 230, 170)),
    );
    original = await File('${directory.path}/pretend-private-name.png')
        .writeAsBytes(originalBytes);
    savedFile = File('${directory.path}/Saved copy.png');
    navigator = GlobalKey<NavigatorState>();
    receipts = [];
    departures = [];
    allocations = [];
    releases = [];
    allowSave = false;
    failAllocation = false;
    allocatePause = null;
    shares = 0;
    messenger.setMockMethodCallHandler(input, (call) async {
      if (call.method != 'pickImage') return null;
      return {
        'token': sourceToken,
        'path': original.path,
        'displayName': 'pretend-private-name.png',
        'mimeType': 'image/png',
        'byteCount': originalBytes.length,
        'width': 30,
        'height': 20,
      };
    });
    messenger.setMockMethodCallHandler(output, (call) async {
      final args = call.arguments as Map<Object?, Object?>?;
      switch (call.method) {
        case 'allocate':
          if (failAllocation) throw PlatformException(code: 'storage');
          final id = (allocations.length + 1).toString().padLeft(12, '0');
          final token = '2df2ca40-5645-4c4c-a88e-$id';
          allocations.add(token);
          if (allocatePause case final wait?) await wait.future;
          return {'token': token, 'path': stage(token).path};
        case 'release':
          final token = args!['token'] as String;
          releases.add(token);
          if (stage(token).existsSync()) stage(token).deleteSync();
          return null;
        case 'canSaveToGallery':
          return false;
        case 'share':
          shares++;
          return null;
        case 'save':
          if (!allowSave) return null;
          final selected = stage(args!['token'] as String);
          selected.copySync(savedFile.path);
          return {
            'uri': 'content://synthetic.saved/result',
            'displayName': 'Saved copy.png',
            'mimeType': 'image/png',
            'byteCount': savedFile.lengthSync(),
          };
        default:
          throw PlatformException(code: 'unexpected');
      }
    });
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(input, null);
    messenger.setMockMethodCallHandler(output, null);
    await directory.delete(recursive: true);
  });

  Future<void> tap(WidgetTester tester, String label) async {
    final target = find.text(label);
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pump();
  }

  Future<void> realOperation(
    WidgetTester tester,
    String label,
    bool Function() complete,
  ) async {
    await tester.runAsync(() async {
      await tap(tester, label);
      for (var tries = 0; tries < 250 && !complete(); tries++) {
        await Future<void>.delayed(const Duration(milliseconds: 12));
        await tester.pump();
      }
    });
    expect(
      complete(),
      isTrue,
      reason: '$label did not reach its terminal state',
    );
    await tester.pumpAndSettle();
  }

  Future<void> setupEditor(WidgetTester tester) async {
    tester.view.physicalSize = const Size(780, 1550);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => PhotoResultNavigationScope(
                    onVerified: receipts.add,
                    onBrowseTools: (editorContext, receipt) {
                      departures.add(receipt);
                      Navigator.of(editorContext).pop();
                    },
                    child: const ResizerScreen(),
                  ),
                ),
              ),
              child: const Text('Open photo tool'),
            ),
          ),
        ),
      ),
    );
    await tap(tester, 'Open photo tool');
    await tester.pumpAndSettle();
    expect(find.text('Browse tools'), findsNothing);
    await realOperation(
      tester,
      'Choose photo',
      () => find.text('Original dimensions · 30 × 20 px').evaluate().isNotEmpty,
    );
    expect(receipts, isEmpty);
    expect(find.text('Browse tools'), findsNothing);
  }

  Future<void> apply(WidgetTester tester, int expected) async {
    await realOperation(
      tester,
      'Resize image',
      () => receipts.length == expected,
    );
    expect(find.text('Result'), findsOneWidget);
    expect(find.text('Browse tools'), findsOneWidget);
  }

  testWidgets(
    'unsaved cancel, Share and cancelled Save cannot mark a result saved',
    (tester) async {
      await setupEditor(tester);
      await apply(tester, 1);
      await tap(tester, 'Share image');
      await tester.pumpAndSettle();
      expect(shares, 1);
      await tap(tester, 'Save image');
      await tester.pumpAndSettle();
      expect(savedFile.existsSync(), isFalse);
      expect(departures, isEmpty);
      expect(receipts, hasLength(1));

      await tap(tester, 'Browse tools');
      await tester.pumpAndSettle();
      expect(find.text('Discard unsaved result?'), findsOneWidget);
      await tap(tester, 'Keep editing');
      await tester.pumpAndSettle();
      expect(find.text('Discard unsaved result?'), findsNothing);
      expect(departures, isEmpty);
      expect(stage(allocations.single).existsSync(), isTrue);
      expect(releases, isEmpty);

      allowSave = true;
      await tap(tester, 'Save image');
      await tester.pumpAndSettle();
      expect(find.text('Saved as Saved copy.png'), findsOneWidget);
      expect(departures, isEmpty);
      expect(
        savedFile.readAsBytesSync(),
        orderedEquals(stage(allocations.single).readAsBytesSync()),
      );
      await tap(tester, 'Browse tools');
      await tester.pumpAndSettle();
      expect(find.text('Discard unsaved result?'), findsNothing);
      expect(find.text('Open photo tool'), findsOneWidget);
      expect(departures.single, same(receipts.single));
      expect(releases, orderedEquals(allocations));
      expect(savedFile.existsSync(), isTrue);
      expect(original.readAsBytesSync(), orderedEquals(originalBytes));
    },
  );

  testWidgets(
    'covered route and rapid presses do not issue extra browse calls',
    (tester) async {
      await setupEditor(tester);
      await apply(tester, 1);
      final button = find.widgetWithText(TextButton, 'Browse tools');
      final press = tester.widget<TextButton>(button).onPressed!;
      unawaited(
        navigator.currentState!.push<void>(
          MaterialPageRoute(
            builder: (_) => const Scaffold(body: Text('Cover route')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      press();
      await tester.pumpAndSettle();
      expect(find.text('Discard unsaved result?'), findsNothing);
      expect(departures, isEmpty);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();

      press();
      press();
      await tester.pumpAndSettle();
      expect(find.text('Discard unsaved result?'), findsOneWidget);
      final confirm = tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Discard and browse'),
          )
          .onPressed!;
      confirm();
      confirm();
      await tester.pumpAndSettle();
      expect(find.text('Open photo tool'), findsOneWidget);
      expect(departures.single, same(receipts.single));
      expect(releases, orderedEquals(allocations));
      expect(savedFile.existsSync(), isFalse);
    },
  );

  testWidgets(
    'dirty, failed, and cancelled reruns keep old Save but never browse',
    (tester) async {
      await setupEditor(tester);
      await apply(tester, 1);
      final old = receipts.single;
      final width = find.byType(TextField).first;
      await tester.enterText(width, '8193');
      await tester.pumpAndSettle();
      expect(find.text('Browse tools'), findsNothing);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Save image'),
            )
            .onPressed,
        isNotNull,
      );
      await tap(tester, 'Resize image');
      await tester.pumpAndSettle();
      expect(find.textContaining('Enter valid width'), findsOneWidget);
      expect(receipts, hasLength(1));
      expect(stage(allocations.first).existsSync(), isTrue);

      await tester.enterText(width, '20');
      failAllocation = true;
      await realOperation(
        tester,
        'Resize image',
        () => find
            .textContaining('Could not create an output')
            .evaluate()
            .isNotEmpty,
      );
      expect(find.text('Browse tools'), findsNothing);
      expect(find.text('Save image'), findsOneWidget);
      expect(receipts, hasLength(1));
      expect(departures, isEmpty);

      failAllocation = false;
      final blocker = allocatePause = Completer<void>();
      await tester.runAsync(() async {
        await tap(tester, 'Resize image');
        for (var i = 0; i < 250 && allocations.length < 2; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 12));
          await tester.pump();
        }
        expect(allocations, hasLength(2));
        await tap(tester, 'Cancel resize');
        blocker.complete();
        for (var i = 0; i < 250 && releases.isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 12));
          await tester.pump();
        }
      });
      allocatePause = null;
      await tester.pumpAndSettle();
      expect(releases, [allocations[1]]);
      expect(find.textContaining('Resize cancelled'), findsOneWidget);
      expect(find.text('Browse tools'), findsNothing);
      expect(find.text('Save image'), findsOneWidget);
      expect(receipts, hasLength(1));

      await apply(tester, 2);
      expect(receipts.last, isNot(same(old)));
      expect(releases, [allocations[1], allocations.first]);
      expect(find.text('Save image'), findsOneWidget);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(departures, isEmpty);
      expect(releases, [allocations[1], allocations.first, allocations.last]);
    },
  );
}
