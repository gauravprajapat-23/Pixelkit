import 'dart:io';
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:pixelkit/features/image_pdf/image_pdf_screen.dart';
import 'package:pixelkit/features/image_pdf/image_pdf_engine.dart';
import 'package:pixelkit/features/passport/passport_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const input = MethodChannel('pixelkit/file_input');
  const output = MethodChannel('pixelkit/file_export');
  const firstId = '447f2a9a-9695-464e-88f1-debd86aab341';
  const secondId = '447f2a9a-9695-464e-88f1-debd86aab342';
  const stageId = '447f2a9a-9695-464e-88f1-debd86aab343';
  late Directory root;
  late File source;
  late File other;
  late File stage;
  late List<int> original;
  late List<int> secondBytes;
  late int allocations;
  late int shares;
  String? exportedMime;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('pixelkit-print-screen');
    final incoming = await Directory('${root.path}/pixelkit_input').create();
    final outgoing = await Directory('${root.path}/pixelkit_output').create();
    source = File('${incoming.path}/$firstId');
    other = File('${incoming.path}/$secondId');
    stage = File('${outgoing.path}/$stageId');
    original = img.encodePng(
      img.Image(width: 48, height: 64)..clear(img.ColorRgb8(220, 30, 20)),
    );
    secondBytes = img.encodePng(
      img.Image(width: 64, height: 48)..clear(img.ColorRgb8(20, 30, 220)),
    );
    await source.writeAsBytes(original);
    await other.writeAsBytes(secondBytes);
    allocations = shares = 0;
    exportedMime = null;

    final first = {
      'token': firstId,
      'path': source.path,
      'displayName': 'red.png',
      'mimeType': 'image/png',
      'byteCount': original.length,
      'width': 48,
      'height': 64,
    };
    final second = {
      'token': secondId,
      'path': other.path,
      'displayName': 'blue.png',
      'mimeType': 'image/png',
      'byteCount': secondBytes.length,
      'width': 64,
      'height': 48,
    };
    messenger.setMockMethodCallHandler(
      input,
      (call) async => switch (call.method) {
        'pickImage' => first,
        'pickImages' => [first, second],
        _ => null,
      },
    );
    messenger.setMockMethodCallHandler(output, (call) async {
      switch (call.method) {
        case 'allocate':
          allocations++;
          return {'token': stageId, 'path': stage.path};
        case 'canSaveToGallery':
          return false;
        case 'save':
          exportedMime = call.arguments['mimeType'] as String;
          return {
            'uri': 'content://files/verified',
            'displayName': call.arguments['displayName'],
            'mimeType': exportedMime,
            'byteCount': stage.lengthSync(),
          };
        case 'share':
          shares++;
          return null;
        default:
          return null;
      }
    });
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(input, null);
    messenger.setMockMethodCallHandler(output, null);
    await root.delete(recursive: true);
  });

  Future<void> launch(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(760, 1500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home: child));
  }

  Future<void> tap(WidgetTester tester, String name) async {
    final finder = find.text(name).last;
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pump();
  }

  Future<void> withRealIo(
    WidgetTester tester,
    String label,
    String result,
  ) async {
    await tester.runAsync(() async {
      await tap(tester, label);
      for (var i = 0; i < 240 && find.text(result).evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 15));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    expect(find.text(result), findsOneWidget);
  }

  testWidgets('manual dimensions and copies produce a real print PNG', (
    tester,
  ) async {
    await launch(tester, const PassportScreen());
    await tap(tester, 'Choose photo');
    await tester.pumpAndSettle();
    await tap(tester, 'Create print sheet');
    expect(find.textContaining('positive photo dimensions'), findsOneWidget);
    expect(allocations, 0);
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), '35');
    await tester.enterText(fields.at(1), '45');
    await tester.enterText(fields.at(2), '4');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await withRealIo(tester, 'Create print sheet', 'Result');
    final sheet = img.decodePng(stage.readAsBytesSync())!;
    expect((sheet.width, sheet.height), (1200, 1800));
    expect(sheet.getPixel(0, 0).r, 255);
    expect(original, orderedEquals(source.readAsBytesSync()));
    await tap(tester, 'Save image');
    await tester.pumpAndSettle();
    expect(exportedMime, 'image/png');
    expect(find.text('Saved as PixelKit-print-sheet.png'), findsOneWidget);
  });

  testWidgets('multi-selection reorder creates and saves actual PDF bytes', (
    tester,
  ) async {
    await launch(tester, const ImagePdfScreen());
    await tap(tester, 'Choose photos');
    await tester.pumpAndSettle();
    expect(find.text('Page 1 · red.png'), findsOneWidget);
    expect(find.text('Page 2 · blue.png'), findsOneWidget);
    final first = find.byTooltip('Move page 2 up');
    await tester.ensureVisible(first);
    await tester.tap(first);
    await tester.pumpAndSettle();
    expect(find.text('Page 1 · blue.png'), findsOneWidget);
    expect(find.text('Page 2 · red.png'), findsOneWidget);
    expect(find.text('First page layout'), findsOneWidget);
    await withRealIo(tester, 'Create PDF', 'PDF ready');
    expect(find.textContaining('2 pages · A4'), findsOneWidget);
    expect(String.fromCharCodes(stage.readAsBytesSync().take(5)), '%PDF-');
    expect(allocations, 1);
    await tap(tester, 'Save PDF');
    await tester.pumpAndSettle();
    expect(exportedMime, 'application/pdf');
    expect(find.text('Saved as PixelKit-images.pdf'), findsOneWidget);
    await tap(tester, 'Share PDF');
    expect(shares, 1);
    expect(source.readAsBytesSync(), orderedEquals(original));
    expect(other.readAsBytesSync(), orderedEquals(secondBytes));
  });

  testWidgets(
    'accepted PDF cancellation is announced and never stages output',
    (tester) async {
      final held = Completer<ImagePdfResult>();
      var workerStarts = 0;
      await launch(
        tester,
        ImagePdfScreen(
          worker: (_, _) {
            workerStarts++;
            return held.future;
          },
        ),
      );
      await tap(tester, 'Choose photos');
      await tester.pumpAndSettle();
      await tap(tester, 'Create PDF');
      expect(workerStarts, 1);
      await tap(tester, 'Cancel PDF');
      expect(find.textContaining('Cancelling…'), findsOneWidget);
      expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, 'Cancel PDF'))
            .onPressed,
        isNull,
      );
      expect(allocations, 0);

      held.complete(
        ImagePdfResult(
          bytes: Uint8List.fromList([1, 2, 3]),
          pageCount: 2,
          widthPt: 595,
          heightPt: 842,
          originalBytes: 100,
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('PDF creation cancelled. Your photos are unchanged.'),
        findsOneWidget,
      );
      expect(find.text('PDF ready'), findsNothing);
      expect(allocations, 0);
    },
  );
}
