import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:pixelkit/features/filters/filter_screen.dart';
import 'package:pixelkit/features/watermark/watermark_engine.dart';
import 'package:pixelkit/features/watermark/watermark_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const inputChannel = MethodChannel('pixelkit/file_input');
  const outputChannel = MethodChannel('pixelkit/file_export');
  late Directory sandbox;
  late File source;
  late File logo;
  late List<int> original;
  late List<int> overlayOriginal;
  late List<File> stages;
  late int pickCount;
  String? mime;

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('pixelkit-effects');
    final canvas = img.Image(width: 64, height: 48, numChannels: 4)
      ..clear(img.ColorRgba8(24, 90, 178, 200));
    final overlay = img.Image(width: 12, height: 8, numChannels: 4)
      ..clear(img.ColorRgba8(255, 20, 10, 180));
    original = img.encodePng(canvas);
    overlayOriginal = img.encodePng(overlay);
    source = await File('${sandbox.path}/original.png').writeAsBytes(original);
    logo = await File('${sandbox.path}/logo.png').writeAsBytes(overlayOriginal);
    await Directory('${sandbox.path}/pixelkit_output').create();
    stages = [];
    pickCount = 0;
    mime = null;

    messenger.setMockMethodCallHandler(inputChannel, (call) async {
      if (call.method != 'pickImage') return null;
      final photo = pickCount++ == 0;
      return {
        'token': photo ? 'base' : 'logo',
        'path': photo ? source.path : logo.path,
        'displayName': photo ? 'original.png' : 'logo.png',
        'mimeType': 'image/png',
        'byteCount': photo ? original.length : overlayOriginal.length,
        'width': photo ? 64 : 12,
        'height': photo ? 48 : 8,
      };
    });
    messenger.setMockMethodCallHandler(outputChannel, (call) async {
      switch (call.method) {
        case 'allocate':
          final suffix = stages.length.toString().padLeft(12, '0');
          final token = '5e61cb72-986c-4c8c-ba03-$suffix';
          final stage = File('${sandbox.path}/pixelkit_output/$token');
          stages.add(stage);
          return {'token': token, 'path': stage.path};
        case 'canSaveToGallery':
          return false;
        case 'save':
          mime = call.arguments['mimeType'] as String;
          return {
            'uri': 'content://files/effect',
            'displayName': call.arguments['displayName'],
            'mimeType': mime,
            'byteCount': stages.last.lengthSync(),
          };
        default:
          return null;
      }
    });
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(inputChannel, null);
    messenger.setMockMethodCallHandler(outputChannel, null);
    await sandbox.delete(recursive: true);
  });

  Future<void> launch(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(780, 1650);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home: child));
  }

  Future<void> tap(WidgetTester tester, String text) async {
    final finder = find.text(text).last;
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pump();
  }

  Future<void> runIo(
    WidgetTester tester,
    Future<void> Function() action,
    bool Function() done,
  ) async {
    await tester.runAsync(() async {
      await action();
      for (var i = 0; i < 180 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 15));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    expect(done(), isTrue);
  }

  testWidgets('text and image watermarks use one verified compositing flow', (
    tester,
  ) async {
    await launch(tester, const WatermarkScreen());
    await tap(tester, 'Choose photo');
    await tester.pumpAndSettle();
    expect(find.text('Watermark text'), findsOneWidget);
    await tap(tester, 'Apply watermark');
    expect(find.textContaining('Enter a short text'), findsOneWidget);
    expect(stages, isEmpty);
    await tester.enterText(find.byType(TextField), 'PixelKit');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await runIo(
      tester,
      () => tap(tester, 'Apply watermark'),
      () => stages.length == 1 && find.text('Result').evaluate().isNotEmpty,
    );
    final textLayer = img.decodePng(stages.single.readAsBytesSync())!;
    expect(textLayer.any((pixel) => pixel.r != 24), isTrue);

    await tap(tester, 'Photo watermark');
    await tap(tester, 'Choose watermark photo');
    await tester.pumpAndSettle();
    expect(find.text('logo.png'), findsOneWidget);
    await tester.ensureVisible(find.byType(DropdownButton<WatermarkPosition>));
    await tester.tap(find.byType(DropdownButton<WatermarkPosition>));
    await tester.pumpAndSettle();
    await tap(tester, 'Top left');
    await tester.pumpAndSettle();
    await runIo(
      tester,
      () => tap(tester, 'Apply watermark'),
      () =>
          stages.length == 2 &&
          stages.last.existsSync() &&
          find
              .widgetWithText(FilledButton, 'Save image')
              .evaluate()
              .isNotEmpty &&
          tester
                  .widget<FilledButton>(
                    find.widgetWithText(FilledButton, 'Save image'),
                  )
                  .onPressed !=
              null,
    );
    final marked = img.decodePng(stages.last.readAsBytesSync())!;
    expect(marked.getPixel(8, 6).r, greaterThan(24));
    expect(marked.getPixel(8, 6).a, greaterThan(200));
    expect(marked.getPixel(55, 35).r, 24);
    expect(source.readAsBytesSync(), orderedEquals(original));
    expect(logo.readAsBytesSync(), orderedEquals(overlayOriginal));
    await tap(tester, 'Save image');
    await tester.pumpAndSettle();
    expect(mime, 'image/png');
    expect(find.text('Saved as PixelKit-watermarked.png'), findsOneWidget);
  });

  testWidgets(
    'filter preview shows before/after and applied mono preserves alpha',
    (tester) async {
      await launch(tester, const FilterScreen());
      final preview = find.byWidgetPredicate(
        (widget) => widget is Image && widget.semanticLabel == 'Filter preview',
      );
      await runIo(
        tester,
        () => tap(tester, 'Choose photo'),
        () => preview.evaluate().isNotEmpty,
      );
      await runIo(tester, () => tap(tester, 'Mono'), () {
        final images = preview.evaluate().toList();
        if (images.isEmpty) return false;
        final provider = (images.single.widget as Image).image as MemoryImage;
        final decoded = img.decodePng(provider.bytes)!;
        final pixel = decoded.getPixel(0, 0);
        return pixel.r == pixel.g && pixel.g == pixel.b;
      });
      await tap(tester, 'Show original');
      expect(
        find.byWidgetPredicate(
          (w) => w is Image && w.semanticLabel == 'Before filter',
        ),
        findsOneWidget,
      );
      await runIo(
        tester,
        () => tap(tester, 'Apply filter'),
        () => stages.length == 1 && find.text('Result').evaluate().isNotEmpty,
      );
      final output = img.decodePng(stages.single.readAsBytesSync())!;
      final pixel = output.getPixel(5, 5);
      expect((output.width, output.height, pixel.a), (64, 48, 200));
      expect(pixel.r, pixel.g);
      expect(pixel.g, pixel.b);
      expect(source.readAsBytesSync(), orderedEquals(original));
    },
  );
}
