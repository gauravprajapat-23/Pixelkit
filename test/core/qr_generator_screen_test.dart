import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:pixelkit/core/history/app_export_history.dart';
import 'package:pixelkit/features/qr_generator/qr_generator_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const exportChannel = MethodChannel('pixelkit/file_export');
  const historyChannel = MethodChannel('pixelkit/export_history');

  testWidgets(
    'real QR PNG, private payload, save/share and edits invalidate old result',
    (tester) async {
      final sandbox = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('pixelkit-qr-screen'),
      ))!;
      addTearDown(() => sandbox.delete(recursive: true));
      final dir = Directory('${sandbox.path}/pixelkit_output')..createSync();
      const token = '0692cbe7-fee8-4ac1-b045-026083df934b';
      final file = File('${dir.path}/$token');
      var allocations = 0;
      var releases = 0;
      var shares = 0;
      addTearDown(() {
        messenger.setMockMethodCallHandler(exportChannel, null);
        messenger.setMockMethodCallHandler(historyChannel, null);
      });
      messenger.setMockMethodCallHandler(
        historyChannel,
        (_) async => '${sandbox.path}/pixelkit_history/exports.v1.json',
      );
      final history = AppExportHistory();
      messenger.setMockMethodCallHandler(exportChannel, (call) async {
        switch (call.method) {
          case 'allocate':
            allocations++;
            return {'token': token, 'path': file.path};
          case 'canSaveToGallery':
            return true;
          case 'save':
            expect(call.arguments['mimeType'], 'image/png');
            return {
              'uri': 'content://files/qr',
              'displayName': 'My QR.png',
              'mimeType': 'image/png',
              'byteCount': file.lengthSync(),
            };
          case 'share':
            shares++;
            return null;
          case 'release':
            releases++;
            return null;
          default:
            throw PlatformException(code: 'unexpected');
        }
      });

      tester.view.physicalSize = const Size(750, 1260);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(home: QrGeneratorScreen(history: history)),
      );

      Future<void> tap(String label) async {
        final finder = find.text(label).last;
        await tester.ensureVisible(finder);
        await tester.tap(finder);
        await tester.pump();
      }

      await tap('Generate QR');
      expect(find.text('Enter text or a link first.'), findsOneWidget);
      expect(allocations, 0);
      const payload = 'नमस्ते https://example.test/qr 🔒';
      await tester.enterText(find.byType(TextField), payload);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tap('Generate QR');
        for (
          var i = 0;
          i < 100 && find.text('QR ready').evaluate().isEmpty;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 15));
          await tester.pump();
        }
      });
      await tester.pumpAndSettle();
      expect(find.text('QR ready'), findsOneWidget);
      expect(allocations, 1);
      final png = img.decodePng(file.readAsBytesSync())!;
      expect((png.width, png.height), (512, 512));
      expect(png.getPixel(0, 0).r, 255);
      expect(png.any((p) => p.r == 0), isTrue);

      await tester.runAsync(() async {
        await tap('Save PNG');
        for (var i = 0; i < 100 && (await history.list()).isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 15));
          await tester.pump();
        }
      });
      await tester.pumpAndSettle();
      expect(find.text('Saved as My QR.png'), findsOneWidget);
      await tap('Share QR');
      expect(shares, 1);
      final records = (await tester.runAsync(history.list))!;
      expect(records.single.toolId, 'qr-generator');
      final raw = File('${sandbox.path}/pixelkit_history/exports.v1.json')
          .readAsStringSync();
      expect(raw, isNot(contains(payload)));
      expect(raw, isNot(contains('example.test')));

      await tester.enterText(find.byType(TextField), 'changed');
      await tester.pumpAndSettle();
      expect(find.text('Save PNG'), findsNothing);
      expect(releases, greaterThanOrEqualTo(1));
    },
  );
}
