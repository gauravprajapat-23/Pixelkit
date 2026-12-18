import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:pixelkit/features/compressor/compressor_screen.dart';
import 'package:pixelkit/core/history/app_export_history.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const intake = MethodChannel('pixelkit/file_input');
  const export = MethodChannel('pixelkit/file_export');
  const historyChannel = MethodChannel('pixelkit/export_history');
  const token = '33891b52-e434-4b3d-b082-5ab521afa951';
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory sandbox;
  late File input;
  late File stage;
  late List<int> original;
  late int pickAttempts;
  late int saveAttempts;
  late int shareAttempts;
  late int sourceReleased;
  late AppExportHistory history;
  late int gallerySaved;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('pixelkit_compressor');
    final source = img.Image(width: 24, height: 16)
      ..clear(img.ColorRgb8(150, 30, 220));
    original = img.encodePng(source);
    input = await File('${sandbox.path}/photo.png').writeAsBytes(original);
    final outputs = await Directory('${sandbox.path}/pixelkit_output').create();
    stage = File('${outputs.path}/$token');
    pickAttempts = saveAttempts = shareAttempts = sourceReleased =
        gallerySaved = 0;
    history = AppExportHistory();
    messenger.setMockMethodCallHandler(
      historyChannel,
      (_) async => '${sandbox.path}/pixelkit_history/exports.v1.json',
    );
    messenger.setMockMethodCallHandler(intake, (call) async {
      switch (call.method) {
        case 'pickImage':
          pickAttempts++;
          if (pickAttempts > 1) return null;
          return {
            'token': token,
            'path': input.path,
            'displayName': 'photo.png',
            'mimeType': 'image/png',
            'byteCount': original.length,
            'width': 24,
            'height': 16,
          };
        case 'release':
          sourceReleased++;
          return null;
        default:
          throw PlatformException(code: 'unexpected');
      }
    });
    messenger.setMockMethodCallHandler(export, (call) async {
      switch (call.method) {
        case 'allocate':
          return {'token': token, 'path': stage.path};
        case 'canSaveToGallery':
          return true;
        case 'saveToGallery':
          gallerySaved++;
          return {
            'uri': 'content://media/external_primary/images/media/2',
            'displayName': 'Galaxy gallery copy.png',
            'mimeType': 'image/png',
            'byteCount': stage.lengthSync(),
          };
        case 'save':
          saveAttempts++;
          if (saveAttempts == 1) return null;
          if (saveAttempts == 2) throw PlatformException(code: 'write');
          return {
            'uri': 'content://files/compressed',
            'displayName': 'PixelKit-compressed (1).png',
            'mimeType': 'image/png',
            'byteCount': stage.lengthSync(),
          };
        case 'share':
          shareAttempts++;
          expect(call.arguments['mimeType'], 'image/png');
          return null;
        case 'release':
          return null;
        default:
          throw PlatformException(code: 'unexpected');
      }
    });
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(intake, null);
    messenger.setMockMethodCallHandler(export, null);
    messenger.setMockMethodCallHandler(historyChannel, null);
    await sandbox.delete(recursive: true);
  });

  testWidgets(
    'real PNG result survives destination cancellation and failed save',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1350);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(home: CompressorScreen(history: history)),
      );
      await tester.tap(find.text('Choose photo'));
      await tester.pumpAndSettle();
      expect(find.text('photo.png'), findsOneWidget);
      expect(find.byType(Slider), findsNothing);

      Future<void> tapText(String name) async {
        final finder = find.text(name);
        if (finder.evaluate().isEmpty) {
          await tester.scrollUntilVisible(
            finder,
            240,
            scrollable: find.byType(Scrollable).first,
          );
        }
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pump();
      }

      await tapText('Choose another photo');
      await tester.pumpAndSettle();
      expect(pickAttempts, 2);
      expect(sourceReleased, 0);

      final target = find.byType(TextField);
      await tester.ensureVisible(target);
      await tester.enterText(target, '99999');
      await tapText('Compress image');
      expect(find.textContaining('Enter a target'), findsOneWidget);
      await tester.enterText(target, '');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      await tester.runAsync(() async {
        await tapText('Compress image');
        for (var i = 0; i < 100; i++) {
          if (find.text('Result').evaluate().isNotEmpty) return;
          await Future<void>.delayed(const Duration(milliseconds: 30));
          await tester.pump();
        }
      });
      expect(
        find.text('Result'),
        findsOneWidget,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((t) => t.data)
            .join(' / '),
      );
      expect(img.decodePng(stage.readAsBytesSync())!.width, 24);
      expect(input.readAsBytesSync(), orderedEquals(original));

      await tapText('Save image');
      await tester.pumpAndSettle();
      expect(find.textContaining('Saved as'), findsNothing);
      await tapText('Save image');
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Could not verify the saved copy'),
        findsOneWidget,
      );
      expect(find.text('Result'), findsOneWidget);
      expect(await tester.runAsync(history.list), isEmpty);
      // Bridge and journal writes complete asynchronously on real I/O.
      await tester.runAsync(() async {
        await tapText('Save image');
        for (var i = 0; i < 100; i++) {
          if ((await history.list()).length == 1) break;
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
        }
      });
      await tester.pumpAndSettle();
      expect(find.text('Saved as PixelKit-compressed (1).png'), findsOneWidget);

      await tapText('Share image');
      await tester.pumpAndSettle();
      expect(shareAttempts, 1);
      expect(saveAttempts, 3);
      expect(await tester.runAsync(history.list), hasLength(1));

      await tester.runAsync(() async {
        await tapText('Save to gallery');
        for (var i = 0; i < 100; i++) {
          if ((await history.list()).length == 2) break;
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
        }
      });
      await tester.pumpAndSettle();
      expect(find.text('Saved as Galaxy gallery copy.png'), findsOneWidget);
      expect(gallerySaved, 1);
      final records = (await tester.runAsync(history.list))!;
      expect(records.map((r) => r.outputUri.toString()), [
        'content://media/external_primary/images/media/2',
        'content://files/compressed',
      ]);
      expect(tester.takeException(), isNull);
    },
  );
}
