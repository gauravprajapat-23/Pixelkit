import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:pixelkit/app/pixelkit_app.dart';
import 'package:pixelkit/app/preferences.dart';
import 'package:pixelkit/app/session.dart';
import 'package:pixelkit/features/photo_editor/photo_editor.dart';

const _portrait = Size(430, 800);
const _wide = Size(900, 440);
final _editor = find.byType(PhotoEditorScreen);

void main() {
  testWidgets(
    'retains verified result, controls and source across layout and app lifecycle',
    (tester) async {
      final flow = await _Flow.mount(tester);
      await _choose(tester);
      await _enter(tester, 'Width (px)', '16');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await _tap(tester, 'Resize image');
      await _until(tester, () => flow.events.contains('out.canSaveToGallery'));
      await tester.pumpAndSettle();

      final state = tester.state(_editor);
      final png = flow.stage.readAsBytesSync();
      final decoded = img.decodePng(png)!;
      expect((decoded.width, decoded.height), (16, 12));
      expect(flow.cache.readAsBytesSync(), flow.master.readAsBytesSync());
      final baseline = List<String>.of(flow.events);
      expect(baseline, contains('ads.capabilities'));
      expect(baseline.where((e) => e == 'in.pickImage'), hasLength(1));
      expect(baseline.where((e) => e == 'out.allocate'), hasLength(1));

      for (final size in [_wide, _portrait]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(identical(tester.state(_editor), state), isTrue);
        expect(MediaQuery.sizeOf(tester.element(_editor)), size);
        await _assertControlsAndResult(tester);
        expect(tester.takeException(), isNull);
      }

      for (final phase in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(phase);
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(tester.binding.lifecycleState, AppLifecycleState.resumed);
      expect(identical(tester.state(_editor), state), isTrue);
      await _assertControlsAndResult(tester);
      expect(flow.stage.readAsBytesSync(), png);
      expect(flow.cache.readAsBytesSync(), flow.master.readAsBytesSync());
      // Reflow and resume neither reopen the picker nor contact ad controls,
      // allocate again, publish/share the draft, or touch the export journal.
      expect(flow.events, baseline);
      expect(flow.events.where((e) => e.startsWith('ads.')), [
        'ads.capabilities',
      ]);
      expect(tester.takeException(), isNull);

      _removeEditor(tester);
      await tester.pumpAndSettle();
      await _until(tester, () => flow.events.contains('out.release'));
      expect(flow.events.where((e) => e == 'in.release'), hasLength(1));
      expect(flow.events.where((e) => e == 'out.release'), hasLength(1));
      flow.expectNoPublication();
    },
  );

  testWidgets(
    'late picker success after route removal releases only its input',
    (tester) async {
      final picker = Completer<void>();
      final flow = await _Flow.mount(tester, pickerGate: picker.future);
      await _tap(tester, 'Choose photo');
      await tester.pump();
      expect(flow.events.where((e) => e == 'in.pickImage'), hasLength(1));
      expect(flow.cache.existsSync(), isFalse);

      // Busy editing guards normal Back. Explicit route removal exercises a
      // different route teardown without falsely treating Back as available.
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(_editor, findsOneWidget);
      _removeEditor(tester);
      await tester.pumpAndSettle();
      expect(_editor, findsNothing);
      expect(flow.events.where((e) => e == 'in.cancel'), hasLength(1));
      expect(flow.events, isNot(contains('in.release')));

      // SDK/system replies can race the cancellation. Deliver a real imported
      // copy after disposal, with the app-owned token; it must not be adopted.
      picker.complete();
      await _until(tester, () => flow.events.contains('in.release'));
      await tester.pumpAndSettle();
      expect(flow.events.where((e) => e == 'in.release'), hasLength(1));
      expect(flow.cache.existsSync(), isFalse);
      expect(flow.stage.existsSync(), isFalse);
      expect(flow.events, isNot(contains('out.allocate')));
      flow.expectNoPublication();
      await _openResizer(tester);
      expect(find.text('Choose photo'), findsOneWidget);
      expect(find.text('Choose another photo'), findsNothing);
      expect(find.text('Result'), findsNothing);
      expect(flow.events.where((e) => e == 'in.pickImage'), hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'canceled job releases late allocation once after editor removal',
    (tester) async {
      final allocation = Completer<void>();
      final flow = await _Flow.mount(tester, allocationGate: allocation.future);
      await _choose(tester);
      final originalBytes = flow.cache.readAsBytesSync();
      await _tap(tester, 'Resize image');
      await _until(tester, () => flow.events.contains('out.allocate'));
      // Actual encoder has completed before requesting this private stage.
      expect(flow.stage.existsSync(), isTrue);
      expect(flow.stage.lengthSync(), 0);
      expect(find.text('Result'), findsNothing);

      await _tap(tester, 'Cancel resize');
      await tester.pump();
      expect(
        find.text('Cancelling after the current codec step…'),
        findsOneWidget,
      );
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(_editor, findsOneWidget);
      _removeEditor(tester);
      await tester.pumpAndSettle();

      // Even a removed editor does not remove a source while the job owns it.
      expect(flow.cache.readAsBytesSync(), originalBytes);
      expect(flow.stage.existsSync(), isTrue);
      expect(flow.events, isNot(contains('out.release')));
      expect(flow.events, isNot(contains('in.release')));
      allocation.complete();
      await _until(tester, () => flow.events.contains('in.release'));
      await tester.pumpAndSettle();
      expect(flow.events.where((e) => e == 'out.release'), hasLength(1));
      expect(flow.events.where((e) => e == 'in.release'), hasLength(1));
      expect(
        flow.events.indexOf('out.release'),
        lessThan(flow.events.indexOf('in.release')),
      );
      expect(flow.cache.existsSync(), isFalse);
      expect(flow.stage.existsSync(), isFalse);
      expect(flow.events, isNot(contains('out.canSaveToGallery')));
      expect(find.text('Result'), findsNothing);
      flow.expectNoPublication();
      expect(tester.takeException(), isNull);
    },
  );
}

class _Flow {
  _Flow(this.master, this.cache, this.stage);

  final File master;
  final File cache;
  final File stage;
  final events = <String>[];

  static const _inputToken = '4e43af17-ff63-4dfc-94b2-474d615b0cfe';
  static const _outputToken = '5e61cb72-986c-4c8c-ba03-000000000001';

  static Future<_Flow> mount(
    WidgetTester tester, {
    Future<void>? pickerGate,
    Future<void>? allocationGate,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = _portrait;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final root = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('pixelkit-editor-lifecycle-'),
    ))!;
    final image = img.Image(width: 32, height: 24, numChannels: 4);
    for (final p in image) {
      p.setRgba(12 + p.x, 32 + p.y, 120, 230);
    }
    final master = File('${root.path}/not-a-pixelkit-cache-user-fixture.png')
      ..writeAsBytesSync(img.encodePng(image));
    Directory('${root.path}/pixelkit_input').createSync();
    Directory('${root.path}/pixelkit_output').createSync();
    final flow = _Flow(
      master,
      File('${root.path}/pixelkit_input/$_inputToken'),
      File('${root.path}/pixelkit_output/$_outputToken'),
    );

    final messenger = tester.binding.defaultBinaryMessenger;
    void mock(String name, Future<Object?> Function(MethodCall) handler) {
      final channel = MethodChannel(name);
      messenger.setMockMethodCallHandler(channel, handler);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }

    addTearDown(() async {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await root.delete(recursive: true);
    });
    mock('pixelkit/file_input', (call) async {
      flow.events.add('in.${call.method}');
      switch (call.method) {
        case 'pickImage':
          if (pickerGate != null) await pickerGate;
          master.copySync(flow.cache.path);
          return {
            'token': _inputToken,
            'path': flow.cache.path,
            'displayName': 'lifecycle-fixture.png',
            'mimeType': 'image/png',
            'width': 32,
            'height': 24,
            'byteCount': flow.cache.lengthSync(),
          };
        case 'cancel':
          return null;
        case 'release':
          expect(call.arguments, {'token': _inputToken});
          expect(flow.cache.existsSync(), isTrue);
          flow.cache.deleteSync();
          return null;
        default:
          throw PlatformException(code: 'unexpected');
      }
    });
    mock('pixelkit/file_export', (call) async {
      flow.events.add('out.${call.method}');
      switch (call.method) {
        case 'allocate':
          flow.stage.createSync();
          if (allocationGate != null) await allocationGate;
          return {'token': _outputToken, 'path': flow.stage.path};
        case 'canSaveToGallery':
          return false;
        case 'release':
          expect(call.arguments, {'token': _outputToken});
          expect(flow.stage.existsSync(), isTrue);
          flow.stage.deleteSync();
          return null;
        default:
          throw PlatformException(code: 'unexpected');
      }
    });
    mock('pixelkit/export_history', (call) async {
      flow.events.add('history.${call.method}');
      throw PlatformException(code: 'unexpected');
    });
    mock('pixelkit/test_ads', (call) async {
      flow.events.add('ads.${call.method}');
      return {
        'available': true,
        'status': 'idle',
        'privacyOptionsRequired': false,
        'outcome': 'ok',
      };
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
    await _openResizer(tester);
    return flow;
  }

  void expectNoPublication() {
    expect(events.where((e) => e.startsWith('history.')), isEmpty);
    expect(
      events.where(
        (e) => e == 'out.save' || e == 'out.share' || e == 'out.saveToGallery',
      ),
      isEmpty,
    );
    expect(
      events.where((e) => e.startsWith('ads.') && e != 'ads.capabilities'),
      isEmpty,
    );
    expect(master.existsSync(), isTrue);
  }
}

Future<void> _openResizer(WidgetTester tester) async {
  final search = find.byType(TextField);
  await tester.ensureVisible(search);
  await tester.enterText(search, 'Image Resizer');
  await tester.pumpAndSettle();
  final name = find.byWidgetPredicate(
    (w) => w is Text && w.data == 'Image Resizer',
  );
  await tester.ensureVisible(name);
  await tester.tap(name);
  await tester.pumpAndSettle();
  expect(_editor, findsOneWidget);
}

Future<void> _choose(WidgetTester tester) async {
  await _tap(tester, 'Choose photo');
  await _until(
    tester,
    () => find.text('Choose another photo').evaluate().isNotEmpty,
  );
  await tester.pumpAndSettle();
}

void _removeEditor(WidgetTester tester) {
  final context = tester.element(_editor);
  Navigator.of(context).removeRoute(ModalRoute.of(context)!);
}

Finder _field(String label) => find.byWidgetPredicate(
  (w) => w is TextField && w.decoration?.labelText == label,
);

Future<void> _enter(WidgetTester tester, String name, String value) async {
  final field = _field(name);
  await _scroll(tester, field);
  await tester.enterText(field, value);
  await tester.pumpAndSettle();
}

Future<void> _assertControlsAndResult(WidgetTester tester) async {
  await _scroll(tester, _field('Width (px)'), reset: true);
  expect(tester.widget<TextField>(_field('Width (px)')).controller?.text, '16');
  await _scroll(tester, _field('Height (px)'));
  expect(
    tester.widget<TextField>(_field('Height (px)')).controller?.text,
    '12',
  );
  final lock = find.byType(SwitchListTile);
  await _scroll(tester, lock);
  expect(tester.widget<SwitchListTile>(lock).value, isTrue);
  final result = find.textContaining('16 × 12 · ');
  await _scroll(tester, result);
  expect(result.hitTestable(), findsOneWidget);
  final save = find.widgetWithText(FilledButton, 'Save image');
  await _scroll(tester, save);
  expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
}

Future<void> _scroll(
  WidgetTester tester,
  Finder target, {
  bool reset = false,
}) async {
  final page = find
      .descendant(of: find.byType(ListView), matching: find.byType(Scrollable))
      .first;
  if (reset || target.evaluate().isEmpty) {
    tester.state<ScrollableState>(page).position.jumpTo(0);
    await tester.pump();
  }
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(target, 120, scrollable: page);
  }
  await tester.ensureVisible(target);
  await tester.pump();
}

Future<void> _tap(WidgetTester tester, String name) async {
  final button = find.text(name);
  await _scroll(tester, button);
  expect(button.hitTestable(), findsOneWidget);
  await tester.tap(button);
  // A real codec start may render an indeterminate progress indicator until
  // the controlled barrier completes; don't try to settle it before then.
  await tester.pump();
}

Future<void> _until(WidgetTester tester, bool Function() terminal) async {
  // Platform barriers are controlled by Completers; this bounded polling just
  // lets Flutter pump while real codec/file-operation futures finish on host.
  final reached = await tester.runAsync(() async {
    for (var attempt = 0; attempt < 240 && !terminal(); attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 12));
      await tester.pump();
    }
    return terminal();
  });
  expect(reached, isTrue);
}
