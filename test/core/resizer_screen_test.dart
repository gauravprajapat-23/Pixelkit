import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:pixelkit/core/history/app_export_history.dart';
import 'package:pixelkit/features/resizer/resizer_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const input = MethodChannel('pixelkit/file_input');
  const output = MethodChannel('pixelkit/file_export');
  const journal = MethodChannel('pixelkit/export_history');
  const token = '4e43af17-ff63-4dfc-94b2-474d615b0cfe';
  late Directory directory;
  late File original;
  late File draft;
  late List<int> originalBytes;
  late int allocated;
  late int shares;
  late int picks;
  late AppExportHistory history;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('pixelkit_resizer');
    final image = img.Image(width: 30, height: 20, numChannels: 4)
      ..clear(img.ColorRgba8(40, 150, 230, 170));
    originalBytes = img.encodePng(image);
    original = await File('${directory.path}/test-original.png')
        .writeAsBytes(originalBytes);
    final staging = await Directory('${directory.path}/pixelkit_output')
        .create();
    draft = File('${staging.path}/$token');
    allocated = shares = picks = 0;
    history = AppExportHistory();
    messenger.setMockMethodCallHandler(
      journal,
      (_) async => '${directory.path}/pixelkit_history/exports.v1.json',
    );
    messenger.setMockMethodCallHandler(input, (call) async {
      if (call.method != 'pickImage') return null;
      picks++;
      if (picks > 1) return null;
      return {
        'token': token,
        'path': original.path,
        'displayName': 'test-original.png',
        'mimeType': 'image/png',
        'byteCount': originalBytes.length,
        'width': 30,
        'height': 20,
      };
    });
    messenger.setMockMethodCallHandler(output, (call) async {
      return switch (call.method) {
        'allocate' => () {
          allocated++;
          return {'token': token, 'path': draft.path};
        }(),
        'canSaveToGallery' => false,
        'save' => {
          'uri': 'content://files/resized',
          'displayName': 'Resized (1).png',
          'mimeType': 'image/png',
          'byteCount': draft.lengthSync(),
        },
        'share' => () {
          shares++;
          return null;
        }(),
        'release' => null,
        _ => throw PlatformException(code: 'unexpected'),
      };
    });
  });

  tearDown(() async {
    for (final channel in [input, output, journal]) {
      messenger.setMockMethodCallHandler(channel, null);
    }
    await directory.delete(recursive: true);
  });

  testWidgets(
    'aspect lock both axes, invalid size, real result, save and share',
    (tester) async {
      tester.view.physicalSize = const Size(850, 1550);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(home: ResizerScreen(history: history)),
      );
      Future<void> tap(String label) async {
        final found = find.text(label);
        await tester.ensureVisible(found);
        await tester.tap(found);
        await tester.pump();
      }

      Future<void> useRealIo(String label, String until) async {
        await tester.runAsync(() async {
          await tap(label);
          for (var i = 0; i < 150 && find.text(until).evaluate().isEmpty; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 15));
            await tester.pump();
          }
        });
        await tester.pumpAndSettle();
        expect(find.text(until), findsOneWidget);
      }

      await useRealIo('Choose photo', 'Original dimensions · 30 × 20 px');
      final width = find.byType(TextField).first;
      final height = find.byType(TextField).last;
      String current(Finder field) =>
          tester.widget<TextField>(field).controller!.text;
      expect((current(width), current(height)), ('30', '20'));
      await tester.enterText(width, '15');
      expect(current(height), '10');
      await tester.enterText(height, '8');
      expect(current(width), '12');
      await tap('Choose another photo');
      await tester.pumpAndSettle();
      expect((current(width), current(height)), ('12', '8'));

      await tester.enterText(width, '8193');
      await tap('Resize image');
      expect(find.textContaining('Enter valid width'), findsOneWidget);
      expect(allocated, 0);
      await tap('Reset settings');
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      await tester.enterText(width, '9');
      await tester.enterText(height, '7');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await useRealIo('Resize image', 'Result');
      final resized = img.decodePng(draft.readAsBytesSync())!;
      expect((resized.width, resized.height), (9, 7));
      expect(resized.getPixel(1, 1).a, 170);
      expect(original.readAsBytesSync(), orderedEquals(originalBytes));
      expect(find.text('Save to gallery'), findsNothing);
      await tester.runAsync(() async {
        await tap('Save image');
        for (var i = 0; i < 150; i++) {
          if ((await history.list()).isNotEmpty) break;
          await Future<void>.delayed(const Duration(milliseconds: 15));
          await tester.pump();
        }
      });
      await tester.pumpAndSettle();
      expect(find.text('Saved as Resized (1).png'), findsOneWidget);
      await tap('Share image');
      expect(shares, 1);
      final records = (await tester.runAsync(history.list))!;
      expect(records.single.toolId, 'image-resizer');
      expect(allocated, 1);
      expect(tester.takeException(), isNull);
    },
  );
}
