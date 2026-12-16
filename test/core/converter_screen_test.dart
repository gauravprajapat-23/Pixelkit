import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:pixelkit/features/compressor/compressor_engine.dart';
import 'package:pixelkit/features/converter/converter_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const input = MethodChannel('pixelkit/file_input');
  const output = MethodChannel('pixelkit/file_export');
  const token = '568e2f5a-368d-4e42-b84f-b0ac42def7e2';

  testWidgets('transparent PNG needs white matte approval before JPEG save', (
    tester,
  ) async {
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('pixelkit_convert'),
    ))!;
    addTearDown(() => directory.delete(recursive: true));
    final root = Directory('${directory.path}/pixelkit_output')..createSync();
    final draft = File('${root.path}/$token');
    final source = File('${directory.path}/transparent.png');
    final image = img.Image(width: 24, height: 18, numChannels: 4)
      ..clear(img.ColorRgba8(0, 0, 0, 0));
    final bytes = img.encodePng(image);
    source.writeAsBytesSync(bytes);
    var allocated = 0;
    String? exportedMime;
    String? exportedName;

    addTearDown(() {
      messenger.setMockMethodCallHandler(input, null);
      messenger.setMockMethodCallHandler(output, null);
    });
    messenger.setMockMethodCallHandler(input, (call) async {
      if (call.method != 'pickImage') return null;
      return {
        'token': token,
        'path': source.path,
        'displayName': 'transparent.png',
        'mimeType': 'image/png',
        'byteCount': bytes.length,
        'width': 24,
        'height': 18,
      };
    });
    messenger.setMockMethodCallHandler(output, (call) async {
      switch (call.method) {
        case 'allocate':
          allocated++;
          return {'token': token, 'path': draft.path};
        case 'save':
          exportedMime = call.arguments['mimeType'] as String?;
          exportedName = call.arguments['displayName'] as String?;
          return {
            'uri': 'content://files/converted',
            'displayName': 'Verified JPEG.jpg',
            'mimeType': exportedMime,
            'byteCount': draft.lengthSync(),
          };
        case 'canSaveToGallery':
          return false;
        default:
          return null;
      }
    });
    tester.view.physicalSize = const Size(780, 1370);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: ConverterScreen()));

    Future<void> tap(String label) async {
      final finder = find.text(label).last;
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pump();
    }

    Future<void> realIo(String label, Matcher found, Finder finder) async {
      await tester.runAsync(() async {
        await tap(label);
        for (var i = 0; i < 150 && finder.evaluate().isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 15));
          await tester.pump();
        }
      });
      await tester.pumpAndSettle();
      expect(finder, found);
    }

    await tap('Choose photo');
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<CompressionFormat>));
    await tester.pumpAndSettle();
    await tap('JPEG');
    await tester.pumpAndSettle();
    expect(find.textContaining('cannot keep transparency'), findsOneWidget);
    await realIo(
      'Convert image',
      findsOneWidget,
      find.textContaining('This image is transparent.'),
    );
    expect(allocated, 0);
    expect(find.text('Save image'), findsNothing);

    await tap('Allow white background');
    await tester.pumpAndSettle();
    await realIo(
      'Convert image',
      findsOneWidget,
      find.text('Transparency was replaced with a white background.'),
    );
    expect(allocated, 1);
    final reopened = img.decodeJpg(draft.readAsBytesSync())!;
    expect((reopened.width, reopened.height), (24, 18));
    expect(reopened.getPixel(2, 2).r, greaterThan(240));
    expect(source.readAsBytesSync(), orderedEquals(bytes));
    await tap('Save image');
    await tester.pumpAndSettle();
    expect(exportedMime, 'image/jpeg');
    expect(exportedName, 'PixelKit-converted.jpg');
    expect(find.text('Saved as Verified JPEG.jpg'), findsOneWidget);
  });
}
