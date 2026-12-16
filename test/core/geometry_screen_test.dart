import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:pixelkit/features/geometry/crop_screen.dart';
import 'package:pixelkit/features/geometry/rotate_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const input = MethodChannel('pixelkit/file_input');
  const output = MethodChannel('pixelkit/file_export');
  const token = '134f0aaa-128c-4fb8-8948-7a1098c92771';
  late Directory root;
  late File original;
  late File staged;
  late List<int> bytes;
  String? exportedName;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('pixelkit_geometry_screen');
    final dir = await Directory('${root.path}/pixelkit_output').create();
    staged = File('${dir.path}/$token');
    final image = img.Image(width: 20, height: 12, numChannels: 4);
    for (final pixel in image) {
      pixel.setRgba(pixel.x * 10, pixel.y * 12, 50, 170);
    }
    bytes = img.encodePng(image);
    original = await File('${root.path}/source.png').writeAsBytes(bytes);
    exportedName = null;
    messenger.setMockMethodCallHandler(input, (call) async {
      if (call.method != 'pickImage') return null;
      return {
        'token': token,
        'path': original.path,
        'displayName': 'source.png',
        'mimeType': 'image/png',
        'byteCount': bytes.length,
        'width': 20,
        'height': 12,
      };
    });
    messenger.setMockMethodCallHandler(output, (call) async {
      switch (call.method) {
        case 'allocate':
          return {'token': token, 'path': staged.path};
        case 'canSaveToGallery':
          return false;
        case 'save':
          exportedName = call.arguments['displayName'] as String;
          return {
            'uri': 'content://files/geometry',
            'displayName': exportedName,
            'mimeType': 'image/png',
            'byteCount': staged.lengthSync(),
          };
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

  Future<void> configure(WidgetTester tester, Widget screen) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1600);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home: screen));
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final finder = find.text(label).last;
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pump();
  }

  Future<void> tapWithIo(
    WidgetTester tester,
    String label,
    Finder until,
  ) async {
    await tester.runAsync(() async {
      await tap(tester, label);
      for (var i = 0; i < 150 && until.evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 15));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    expect(until, findsOneWidget);
  }

  testWidgets(
    'crop preset, drag and exact accessible bounds drive real output',
    (tester) async {
      await configure(tester, const CropScreen());
      await tapWithIo(tester, 'Choose photo', find.text('Crop width (px)'));
      Finder field(int index) => find.byType(TextField).at(index);
      String value(int index) =>
          tester.widget<TextField>(field(index)).controller!.text;
      await tap(tester, '1:1');
      expect([value(0), value(1), value(2), value(3)], ['4', '0', '12', '12']);

      final surface = find.byKey(const ValueKey('crop-gesture-region'));
      await tester.dragFrom(tester.getCenter(surface), const Offset(80, 0));
      await tester.pumpAndSettle();
      expect(int.parse(value(0)), greaterThan(4));

      await tester.enterText(field(0), '19');
      await tester.pump();
      expect(find.textContaining('Enter bounds inside'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Crop image'),
            )
            .onPressed,
        isNull,
      );

      await tester.enterText(field(0), '2');
      await tester.enterText(field(3), '4');
      await tester.enterText(field(1), '1');
      await tester.enterText(field(2), '6');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tapWithIo(tester, 'Crop image', find.text('Result'));
      final decoded = img.decodePng(staged.readAsBytesSync())!;
      expect((decoded.width, decoded.height), (6, 4));
      expect(
        (
          decoded.getPixel(0, 0).r,
          decoded.getPixel(0, 0).g,
          decoded.getPixel(0, 0).a,
        ),
        (20, 12, 170),
      );
      expect(original.readAsBytesSync(), orderedEquals(bytes));
      await tap(tester, 'Save image');
      await tester.pumpAndSettle();
      expect(exportedName, 'PixelKit-cropped.png');
      expect(find.text('Saved as PixelKit-cropped.png'), findsOneWidget);
    },
  );

  testWidgets(
    'rotate plus both flips swap dimensions, match output and reset',
    (tester) async {
      await configure(tester, const RotateScreen());
      await tapWithIo(
        tester,
        'Choose photo',
        find.textContaining('Preview · 0°'),
      );
      await tap(tester, 'Rotate right 90°');
      expect(find.text('Preview · 90° · 12 × 20 px'), findsOneWidget);
      await tap(tester, 'Flip horizontally');
      await tap(tester, 'Flip vertically');
      await tapWithIo(tester, 'Apply transforms', find.text('Result'));
      final decoded = img.decodePng(staged.readAsBytesSync())!;
      expect((decoded.width, decoded.height), (12, 20));
      expect((decoded.getPixel(0, 0).r, decoded.getPixel(0, 0).g), (190, 0));
      expect(original.readAsBytesSync(), orderedEquals(bytes));
      await tap(tester, 'Reset settings');
      expect(find.text('Preview · 0° · 20 × 12 px'), findsOneWidget);
      for (final toggle in tester.widgetList<SwitchListTile>(
        find.byType(SwitchListTile),
      )) {
        expect(toggle.value, isFalse);
      }
    },
  );
}
