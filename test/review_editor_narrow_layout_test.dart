import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixelkit/app/pixelkit_app.dart';
import 'package:pixelkit/app/pixelkit_theme.dart';
import 'package:pixelkit/app/preferences.dart';
import 'package:pixelkit/app/session.dart';
import 'package:pixelkit/core/services/pdf_pages_service.dart';
import 'package:pixelkit/features/pdf_pages/pdf_pages_screen.dart';

typedef _ReviewTool = ({
  String label,
  String title,
  String primary,
  String? method,
  String? picker,
});

const _photo = 'pixelkit/file_input';
const _pdf = 'pixelkit/pdf_input';
const _video = 'pixelkit/video_input';

_ReviewTool _photoEditor(String name) => (
  label: name,
  title: name,
  primary: 'Choose photo',
  method: 'pickImage',
  picker: _photo,
);

final _tools = <_ReviewTool>[
  _photoEditor('Image Compressor'),
  _photoEditor('Image Resizer'),
  _photoEditor('Image Converter'),
  _photoEditor('Crop Photo'),
  _photoEditor('Rotate & Flip'),
  _photoEditor('Watermark'),
  _photoEditor('Photo Filters'),
  _photoEditor('Passport Photo'),
  (
    label: 'Images to PDF',
    title: 'Images to PDF',
    primary: 'Choose photos',
    method: 'pickImages',
    picker: _photo,
  ),
  (
    label: 'PDF Merge',
    title: 'Merge PDFs',
    primary: 'Add PDFs',
    method: 'pickPdfs',
    picker: _pdf,
  ),
  (
    label: 'PDF Split',
    title: 'Split PDF',
    primary: 'Choose PDF',
    method: 'pickPdf',
    picker: _pdf,
  ),
  (
    label: 'Trim Video',
    title: 'Trim Video',
    primary: 'Choose MP4',
    method: 'pickVideo',
    picker: _video,
  ),
  (
    label: 'Compress Video',
    title: 'Compress Video',
    primary: 'Choose MP4',
    method: 'pickVideo',
    picker: _video,
  ),
  (
    label: 'Text from Image',
    title: 'Text from Image',
    primary: 'Choose photo',
    method: 'pickImage',
    picker: _photo,
  ),
  (
    label: 'QR Generator',
    title: 'QR Generator',
    primary: 'Generate QR',
    method: null,
    picker: null,
  ),
];

void main() {
  for (final tool in _tools) {
    testWidgets('${tool.label}: 320×480, 2× dark, reachable empty primary', (
      tester,
    ) async {
      final calls = <MethodCall>[];
      await _openEditor(tester, tool, calls);
      final bar = find.byType(AppBar);
      expect(
        find.descendant(of: bar, matching: find.text(tool.title)),
        findsOneWidget,
      );
      final context = tester.element(bar);
      expect(MediaQuery.sizeOf(context), const Size(320, 480));
      expect(MediaQuery.textScalerOf(context).scale(18), 36);
      expect(Theme.of(context).brightness, Brightness.dark);
      expect(find.byType(NavigationBar), findsNothing);
      expect(tester.takeException(), isNull);
      expect(calls, isEmpty, reason: 'No picker should start before a tap.');

      final button = await _reachableAction(tester, tool.primary);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(bar, findsOneWidget);

      if (tool.method != null) {
        expect(calls.single.method, tool.method);
        expect((calls.single.arguments as Map)['localOnly'], false);
        // A canceled native picker never leaves the screen busy or starts processing.
        await _reachableAction(tester, tool.primary);
      } else {
        expect(calls, isEmpty);
        final validation = find.text('Enter text or a link first.');
        await _scrollTo(tester, validation);
        expect(validation.hitTestable(), findsOneWidget);
        expect(find.text('QR ready'), findsNothing);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'QR editor scrolls to actions around a simulated small keyboard',
    (tester) async {
      await _openEditor(tester, _tools.last, []);
      final input = find.byType(TextField);
      await _scrollTo(tester, input);
      await tester.showKeyboard(input);
      tester.view.viewInsets = const FakeViewPadding(bottom: 190);
      await tester.pumpAndSettle();
      expect(
        MediaQuery.viewInsetsOf(tester.element(find.byType(AppBar))).bottom,
        190,
      );
      await tester.enterText(input, 'PixelKit sample');
      await tester.pumpAndSettle();
      expect(find.text('15 / 1024 UTF-8 bytes'), findsOneWidget);
      await _reachableAction(tester, 'Generate QR');
      expect(tester.takeException(), isNull);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}

Future<void> _openEditor(
  WidgetTester tester,
  _ReviewTool tool,
  List<MethodCall> calls,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(320, 480);
  tester.platformDispatcher.textScaleFactorTestValue = 2;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.view.resetViewInsets();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
  final messenger = tester.binding.defaultBinaryMessenger;
  void mock(String name, Future<Object?> Function(MethodCall) handler) {
    final channel = MethodChannel(name);
    messenger.setMockMethodCallHandler(channel, handler);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }

  mock('pixelkit/native_preview', (call) async => {'ocr': true, 'video': true});
  mock('pixelkit/video_edit', (call) async {
    expect(call.method, 'available');
    return true;
  });
  mock('pixelkit/pdf_pages', (call) async {
    expect(call.method, 'available');
    return true;
  });
  if (tool.picker case final String picker) {
    mock(picker, (call) async {
      calls.add(call);
      return null;
    });
  }

  final pdfEditor = tool.picker == _pdf;
  if (pdfEditor && !await const PdfPagesService().available()) {
    expect(
      Platform.environment['PIXELKIT_QA_REQUIRE_PDFIUM'],
      isNot('1'),
      reason: 'The integrated PDF review audit needs the pinned host PDFium runtime.',
    );
    // Normal Flutter test machines do not need a native download. In that case
    // test the exact editor and theme directly, not a bypass of the app gate.
    // With the pinned Linux fixture on LD_LIBRARY_PATH, the actual app route below is used.
    final page = tool.method == 'pickPdfs'
        ? const PdfMergeScreen()
        : const PdfSplitScreen();
    await tester.pumpWidget(
      MaterialApp(theme: pixelKitTheme(Brightness.dark), home: page),
    );
    await tester.pumpAndSettle();
    return;
  }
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
  final search = find.byType(TextField);
  await tester.ensureVisible(search);
  await tester.enterText(search, tool.label);
  await tester.pumpAndSettle();
  final tile = find.byWidgetPredicate(
    (widget) => widget is Text && widget.data == tool.label,
  );
  expect(tile, findsOneWidget);
  await tester.ensureVisible(tile);
  expect(tile.hitTestable(), findsOneWidget);
  await tester.tap(tile);
  await tester.pumpAndSettle();
}

Future<Finder> _reachableAction(WidgetTester tester, String label) async {
  final text = find.text(label);
  await _scrollTo(tester, text);
  final button = find.ancestor(
    of: text,
    matching: find.byWidgetPredicate(
      (widget) => widget is OutlinedButton || widget is FilledButton,
    ),
  );
  expect(button, findsOneWidget);
  expect(button.hitTestable(), findsOneWidget);
  expect(tester.getSize(button).height, greaterThanOrEqualTo(48));
  expect((tester.widget(button) as ButtonStyleButton).onPressed, isNotNull);
  return button;
}

Future<void> _scrollTo(WidgetTester tester, Finder target) async {
  if (target.evaluate().isEmpty) {
    // The QR TextField has its own Scrollable. Move the surrounding editor,
    // not the input's internal caret/text viewport.
    final scrollable = find
        .descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(target, 130, scrollable: scrollable);
  } else {
    await tester.ensureVisible(target);
  }
  await tester.pumpAndSettle();
}
