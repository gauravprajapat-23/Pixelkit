import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:pixelkit/app/pixelkit_app.dart';
import 'package:pixelkit/app/preferences.dart';
import 'package:pixelkit/app/session.dart';
import 'package:pixelkit/features/watermark/watermark_engine.dart';

void main() {
  testWidgets(
    'Resizer: keyboard progresses from width to height and retains lock',
    (tester) async {
      final fixture = await _Fixture.create(tester);
      await _open(tester, 'Image Resizer');
      await _loadPhoto(tester);
      final lock = find.text('Lock aspect ratio');
      await _visible(tester, lock);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue,
      );
      final width = _field('Width (px)');
      final height = _field('Height (px)');

      await _enter(tester, width, '32', keyboard: true);
      expect(
        tester.widget<TextField>(width).textInputAction,
        TextInputAction.next,
      );
      await tester.testTextInput.receiveAction(TextInputAction.next);
      await tester.pumpAndSettle();
      final heightInput = find.descendant(
        of: height,
        matching: find.byType(EditableText),
      );
      expect(
        tester.widget<EditableText>(heightInput).focusNode.hasFocus,
        isTrue,
      );
      expect(tester.widget<TextField>(height).controller!.text, '24');
      await _enter(tester, height, '18', keyboard: true);
      await _hideKeyboard(tester);
      await _visible(tester, width);
      expect(tester.widget<TextField>(width).controller!.text, '24');

      await _tap(tester, lock);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse,
      );
      await _enter(tester, width, '17', keyboard: true);
      await _hideKeyboard(tester);
      await _visible(tester, height);
      expect(tester.widget<TextField>(height).controller!.text, '18');

      await _process(tester, fixture, 'Resize image');
      await _resultActions(tester, 'Save image', 'Share image');
      final result = img.decodePng(fixture.lastDraft.readAsBytesSync())!;
      expect((result.width, result.height), (17, 18));
      fixture.assertOriginalUnchanged();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Crop: preset + free vertical drag update the real file at 2×', (
    tester,
  ) async {
    final fixture = await _Fixture.create(tester);
    await _open(tester, 'Crop Photo');
    await _loadPhoto(tester);
    await _tap(tester, find.text('16:9'));
    final top = _field('Top (px)');
    await _visible(tester, top);
    expect(tester.widget<TextField>(top).controller!.text, '6');
    await _tap(tester, find.text('Free'));

    final frame = find.byKey(const ValueKey('crop-gesture-region'));
    await _visible(tester, frame);
    final page = tester.state<ScrollableState>(_pageScroll()).position;
    final pageBeforeFrameDrag = page.pixels;
    await tester.dragFrom(tester.getCenter(frame), const Offset(0, 32));
    await tester.pumpAndSettle();
    expect(page.pixels, closeTo(pageBeforeFrameDrag, .1));
    await _visible(tester, top);
    final draggedTop = int.parse(
      tester.widget<TextField>(top).controller!.text,
    );
    expect(
      draggedTop,
      greaterThan(6),
      reason: 'Drag should move the frame vertically.',
    );

    // A drag in the side gutter scrolls the editor rather than changing the crop.
    await _visible(tester, frame);
    final pageBeforeGutter = page.pixels;
    final viewport = tester.getRect(find.byType(ListView));
    await tester.dragFrom(
      Offset(viewport.left + 6, viewport.center.dy),
      const Offset(0, -96),
    );
    await tester.pumpAndSettle();
    expect(page.pixels, greaterThan(pageBeforeGutter));
    await _visible(tester, top);
    expect(tester.widget<TextField>(top).controller!.text, '$draggedTop');
    final left = _field('Left (px)');
    await _visible(tester, left);
    expect(tester.widget<TextField>(left).controller!.text, '0');

    await _visible(tester, frame);
    final region = tester.getRect(frame);
    final handleY = region.top + (draggedTop + 36) / 48 * region.height - 7;
    await tester.dragFrom(
      Offset(region.right - 7, handleY),
      const Offset(-44, -30),
    );
    await tester.pumpAndSettle();
    final width = _field('Crop width (px)');
    final height = _field('Crop height (px)');
    await _visible(tester, width);
    final croppedWidth = int.parse(
      tester.widget<TextField>(width).controller!.text,
    );
    await _visible(tester, height);
    final croppedHeight = int.parse(
      tester.widget<TextField>(height).controller!.text,
    );
    expect(croppedWidth, lessThan(64));
    expect(croppedHeight, lessThan(36));
    await _visible(tester, top);
    expect(tester.widget<TextField>(top).controller!.text, '$draggedTop');

    await _process(tester, fixture, 'Crop image');
    await _resultActions(tester, 'Save image', 'Share image');
    final result = img.decodePng(fixture.lastDraft.readAsBytesSync())!;
    expect((result.width, result.height), (croppedWidth, croppedHeight));
    expect(result.getPixel(0, 0).g, draggedTop * 4);
    fixture.assertOriginalUnchanged();
    expect(tester.takeException(), isNull);
  });

  testWidgets('Watermark: edit a JPEG, preview visible text, save and share', (
    tester,
  ) async {
    final fixture = await _Fixture.create(tester, jpeg: true);
    await _open(tester, 'Watermark');
    await _loadPhoto(tester);
    await _enter(tester, _field('Watermark text'), 'PK', keyboard: true);
    await _hideKeyboard(tester);
    final position = find.byType(DropdownButton<WatermarkPosition>);
    await _tap(tester, position);
    await tester.pumpAndSettle();
    final menu = find.byType(ListView).last;
    final topLeft = find.descendant(of: menu, matching: find.text('Top left'));
    final menuScroll = find.descendant(
      of: menu,
      matching: find.byType(Scrollable),
    );
    tester.state<ScrollableState>(menuScroll).position.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.ensureVisible(topLeft);
    expect(topLeft.hitTestable(), findsOneWidget);
    await tester.tap(topLeft);
    await tester.pumpAndSettle();

    await _process(tester, fixture, 'Apply watermark');
    final preview = find.byWidgetPredicate(
      (widget) =>
          widget is Image && widget.semanticLabel == 'Watermarked image',
    );
    await _visible(tester, preview);
    expect(preview.hitTestable(), findsOneWidget);
    final result = img.decodeJpg(fixture.lastDraft.readAsBytesSync())!;
    expect((result.width, result.height), (64, 48));
    expect(result.any((pixel) => pixel.r > 100 && pixel.b > 100), isTrue);

    await _resultActions(tester, 'Save image', 'Share image');
    await tester.runAsync(() async {
      await _tap(tester, find.text('Save image'));
      await _awaitIo(tester, () => fixture.journal.existsSync());
    });
    await tester.pumpAndSettle();
    final saved = find.text('Saved as PixelKit-watermarked.jpg');
    await _visible(tester, saved);
    expect(
      fixture.saved?.readAsBytesSync(),
      fixture.lastDraft.readAsBytesSync(),
    );
    await tester.runAsync(() async {
      await _tap(tester, find.text('Share image'));
      await _awaitIo(tester, () => fixture.shared == 1);
    });
    await tester.pumpAndSettle();
    expect(fixture.shared, 1);
    fixture.assertOriginalUnchanged();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'QR: generated PNG preview and delivery actions fit narrow layout',
    (tester) async {
      final fixture = await _Fixture.create(tester);
      await _open(tester, 'QR Generator');
      await _enter(
        tester,
        _field('Text or link'),
        'PixelKit sample',
        keyboard: true,
      );
      await _hideKeyboard(tester);
      await _process(tester, fixture, 'Generate QR');
      final preview = find.byWidgetPredicate(
        (widget) =>
            widget is Image && widget.semanticLabel == 'Generated QR code',
      );
      await _visible(tester, preview);
      expect(preview.hitTestable(), findsOneWidget);
      final info = find.text('512 × 512 px · PNG');
      await _visible(tester, info);
      expect(info.hitTestable(), findsOneWidget);
      final result = img.decodePng(fixture.lastDraft.readAsBytesSync())!;
      expect((result.width, result.height), (512, 512));
      expect(result.getPixel(0, 0).r, 255);
      expect(result.any((pixel) => pixel.r == 0), isTrue);
      await _resultActions(tester, 'Save PNG', 'Share QR');
      expect(tester.takeException(), isNull);
    },
  );
}

class _Fixture {
  _Fixture(this.root, this.original, this.originalBytes, this.jpeg);

  final Directory root;
  final File original;
  final List<int> originalBytes;
  final bool jpeg;
  final drafts = <File>[];
  File? saved;
  int shared = 0;
  File get lastDraft => drafts.last;
  File get journal => File('${root.path}/pixelkit_history/exports.v1.json');

  static Future<_Fixture> create(
    WidgetTester tester, {
    bool jpeg = false,
  }) async {
    final root = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('pixelkit-loaded-layout-'),
    ))!;
    final source = img.Image(width: 64, height: 48, numChannels: jpeg ? 3 : 4);
    for (final pixel in source) {
      pixel.setRgba(24, pixel.y * 4, 62, 255);
    }
    final bytes = jpeg
        ? img.encodeJpg(source, quality: 95)
        : img.encodePng(source);
    final original = File('${root.path}/fixture.${jpeg ? 'jpg' : 'png'}')
      ..writeAsBytesSync(bytes);
    Directory('${root.path}/pixelkit_output').createSync();
    final fixture = _Fixture(root, original, bytes, jpeg);
    final messenger = tester.binding.defaultBinaryMessenger;
    const input = MethodChannel('pixelkit/file_input');
    const output = MethodChannel('pixelkit/file_export');
    const history = MethodChannel('pixelkit/export_history');
    addTearDown(() async {
      messenger.setMockMethodCallHandler(input, null);
      messenger.setMockMethodCallHandler(output, null);
      messenger.setMockMethodCallHandler(history, null);
      await root.delete(recursive: true);
    });
    messenger.setMockMethodCallHandler(history, (call) async {
      expect(call.method, 'journalPath');
      return fixture.journal.path;
    });
    messenger.setMockMethodCallHandler(input, (call) async {
      if (call.method == 'release') return null;
      expect(call.method, 'pickImage');
      return {
        'token': '4e43af17-ff63-4dfc-94b2-474d615b0cfe',
        'path': original.path,
        'displayName': original.uri.pathSegments.last,
        'mimeType': jpeg ? 'image/jpeg' : 'image/png',
        'byteCount': bytes.length,
        'width': 64,
        'height': 48,
      };
    });
    messenger.setMockMethodCallHandler(output, (call) async {
      switch (call.method) {
        case 'allocate':
          final token =
              '5e61cb72-986c-4c8c-ba03-${fixture.drafts.length.toString().padLeft(12, '0')}';
          final staged = File('${root.path}/pixelkit_output/$token');
          fixture.drafts.add(staged);
          return {'token': token, 'path': staged.path};
        case 'canSaveToGallery':
          return false;
        case 'save':
          final args = call.arguments as Map;
          final name = args['displayName'] as String;
          fixture.saved = fixture.lastDraft.copySync('${root.path}/$name');
          return {
            'uri': 'content://files/$name',
            'displayName': name,
            'mimeType': args['mimeType'],
            'byteCount': fixture.saved!.lengthSync(),
          };
        case 'share':
          expect(fixture.lastDraft.lengthSync(), greaterThan(0));
          fixture.shared++;
          return null;
        case 'release':
          return null;
        default:
          throw PlatformException(code: 'unexpected');
      }
    });
    return fixture;
  }

  void assertOriginalUnchanged() =>
      expect(original.readAsBytesSync(), originalBytes);
}

Finder _field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

Future<void> _open(WidgetTester tester, String tool) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 480);
  tester.platformDispatcher.textScaleFactorTestValue = 2;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.view.resetViewInsets();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
  final prefs = SessionPreferences()
    ..introComplete = true
    ..appearance = ThemeMode.dark;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [preferenceStoreProvider.overrideWithValue(prefs)],
      child: const PixelKitApp(enableToolPreview: true),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.byIcon(Icons.grid_view_outlined));
  await tester.pumpAndSettle();
  await tester.enterText(_field('Search tools'), tool);
  await tester.pumpAndSettle();
  final tile = find.byWidgetPredicate(
    (widget) => widget is Text && widget.data == tool,
  );
  await tester.ensureVisible(tile);
  await tester.tap(tile);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Finder _pageScroll() => find
    .descendant(of: find.byType(ListView), matching: find.byType(Scrollable))
    .first;

Future<void> _visible(WidgetTester tester, Finder target) async {
  if (target.evaluate().isEmpty) {
    final scroll = _pageScroll();
    tester.state<ScrollableState>(scroll).position.jumpTo(0);
    await tester.pumpAndSettle();
    if (target.evaluate().isEmpty) {
      // Move through the editor gutter, outside interactive image controls.
      final viewport = tester.getRect(find.byType(ListView));
      for (var i = 0; i < 30 && target.evaluate().isEmpty; i++) {
        await tester.dragFrom(
          Offset(viewport.left + 6, viewport.center.dy),
          const Offset(0, -115),
        );
        await tester.pumpAndSettle();
      }
    }
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await _visible(tester, target);
  expect(target.hitTestable(), findsOneWidget);
  await tester.tap(target);
  await tester.pump();
}

Future<void> _loadPhoto(WidgetTester tester) async {
  await tester.runAsync(() async {
    await _tap(tester, find.text('Choose photo'));
    await _awaitIo(
      tester,
      () => find.text('Choose another photo').evaluate().isNotEmpty,
    );
  });
  await tester.pumpAndSettle();
  expect(find.text('Choose another photo'), findsOneWidget);
}

Future<void> _enter(
  WidgetTester tester,
  Finder field,
  String value, {
  required bool keyboard,
}) async {
  await _visible(tester, field);
  if (keyboard) {
    await tester.showKeyboard(field);
    tester.view.viewInsets = const FakeViewPadding(bottom: 180);
  }
  await tester.enterText(field, value);
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
}

Future<void> _hideKeyboard(WidgetTester tester) async {
  await tester.testTextInput.receiveAction(TextInputAction.done);
  tester.view.resetViewInsets();
  await tester.pumpAndSettle();
}

Future<void> _process(
  WidgetTester tester,
  _Fixture fixture,
  String label,
) async {
  await tester.runAsync(() async {
    await _tap(tester, find.text(label));
    await _awaitIo(
      tester,
      () => fixture.drafts.isNotEmpty && fixture.lastDraft.existsSync(),
    );
  });
  expect(fixture.drafts, hasLength(1));
  await tester.pumpAndSettle();
}

Future<void> _awaitIo(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 240 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 15));
    await tester.pump();
  }
  // Update the widget tree after atomic output verification has completed.
  await Future<void>.delayed(const Duration(milliseconds: 30));
  await tester.pump();
  expect(done(), isTrue);
}

Future<void> _resultActions(
  WidgetTester tester,
  String save,
  String share,
) async {
  for (final label in [save, share]) {
    final target = find.text(label);
    await _visible(tester, target);
    expect(target.hitTestable(), findsOneWidget);
    final button = find.ancestor(
      of: target,
      matching: find.byWidgetPredicate(
        (widget) => widget is OutlinedButton || widget is FilledButton,
      ),
    );
    expect(tester.widget<ButtonStyleButton>(button).onPressed, isNotNull);
    expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
  }
}
