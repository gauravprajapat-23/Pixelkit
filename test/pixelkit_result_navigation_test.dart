import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:pixelkit/app/pixelkit_app.dart';
import 'package:pixelkit/features/catalog/tool_catalog.dart';

void main() {
  testWidgets('offline result can explicitly finish and browse without ads', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(480, 1480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final sandbox = Directory.systemTemp.createTempSync('pixelkit_result_nav');
    addTearDown(() => sandbox.delete(recursive: true));
    final bytes = img.encodePng(
      img.Image(width: 24, height: 16)..clear(img.ColorRgb8(140, 23, 210)),
    );
    final image = File('${sandbox.path}/source.png')..writeAsBytesSync(bytes);
    const token = '33891b52-e434-4b3d-b082-5ab521afa951';
    final outputDir = Directory('${sandbox.path}/pixelkit_output')
      ..createSync();
    final stage = File('${outputDir.path}/$token');
    final exportCalls = <String>[];
    final adsCalls = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const input = MethodChannel('pixelkit/file_input');
    const export = MethodChannel('pixelkit/file_export');
    const ads = MethodChannel('pixelkit/test_ads');
    addTearDown(() {
      for (final channel in [input, export, ads]) {
        messenger.setMockMethodCallHandler(channel, null);
      }
    });
    messenger.setMockMethodCallHandler(input, (call) async {
      if (call.method == 'pickImage') {
        return {
          'token': token,
          'path': image.path,
          'displayName': 'source.png',
          'mimeType': 'image/png',
          'byteCount': bytes.length,
          'width': 24,
          'height': 16,
        };
      }
      if (call.method == 'release') return null;
      fail('unexpected intake call: ${call.method}');
    });
    messenger.setMockMethodCallHandler(export, (call) async {
      exportCalls.add(call.method);
      return switch (call.method) {
        'allocate' => {'token': token, 'path': stage.path},
        'canSaveToGallery' => false,
        'release' => null,
        _ => fail('unexpected export method: ${call.method}'),
      };
    });
    messenger.setMockMethodCallHandler(ads, (call) async {
      adsCalls.add(call.method);
      if (call.method != 'capabilities') fail('unexpected ads request');
      return {
        'available': false,
        'status': 'unavailable',
        'privacyOptionsRequired': false,
        'outcome': 'unavailable',
      };
    });

    Future<void> tapText(String label) async {
      final finder = find.text(label);
      if (finder.evaluate().isEmpty) {
        await tester.scrollUntilVisible(
          finder,
          180,
          scrollable: find.byType(Scrollable).first,
        );
      }
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pump();
    }

    await tester.pumpWidget(
      const ProviderScope(child: PixelKitApp(enableToolPreview: true)),
    );
    await tapText('Get started');
    await tester.pumpAndSettle();
    await tapText('Image Compressor');
    await tester.pumpAndSettle();
    await tapText('Choose photo');
    await tester.pumpAndSettle();
    expect(find.text('Browse tools'), findsNothing);

    await tester.runAsync(() async {
      await tapText('Compress image');
      for (var tries = 0; tries < 100; tries++) {
        if (find.text('Result').evaluate().isNotEmpty) return;
        await Future<void>.delayed(const Duration(milliseconds: 30));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    expect(find.text('Result'), findsOneWidget);
    await tapText('Browse tools');
    await tester.pumpAndSettle();
    expect(find.text('Discard and browse'), findsOneWidget);
    await tapText('Discard and browse');
    await tester.pumpAndSettle();

    expect(find.byType(ToolCatalog), findsOneWidget);
    expect(find.text('Result'), findsNothing);
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      1,
    );
    expect(adsCalls, ['capabilities']);
    expect(exportCalls, contains('allocate'));
    expect(exportCalls, isNot(contains('save')));
    expect(image.readAsBytesSync(), orderedEquals(bytes));
  });
}
