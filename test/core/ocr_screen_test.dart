import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:pixelkit/core/history/app_export_history.dart';
import 'package:pixelkit/features/ocr/ocr_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const files = MethodChannel('pixelkit/file_input');
  const ocr = MethodChannel('pixelkit/text_recognition');
  const exports = MethodChannel('pixelkit/file_export');
  const historyPort = MethodChannel('pixelkit/export_history');
  const token = '0682cbe7-fee8-4ac1-b045-026083df934b';
  const nextToken = '0682cbe7-fee8-4ac1-b045-026083df934c';
  const exportToken = '0892cbe7-fee8-4ac1-b045-026083df934b';

  setUp(() {
    addTearDown(() {
      for (final channel in [
        files,
        ocr,
        exports,
        historyPort,
        SystemChannels.platform,
      ]) {
        messenger.setMockMethodCallHandler(channel, null);
      }
    });
  });

  Future<Directory> makeSandbox(WidgetTester tester) async {
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('pixelkit-ocr-screen'),
    ))!;
    addTearDown(() => dir.delete(recursive: true));
    final imageDir = Directory('${dir.path}/pixelkit_input')..createSync();
    final tiny = img.encodePng(img.Image(width: 1, height: 1));
    for (final id in [token, nextToken]) {
      File('${imageDir.path}/$id').writeAsBytesSync(tiny);
    }
    return dir;
  }

  Map<String, Object> photo(Directory dir, String id) => {
    'token': id,
    'path': '${dir.path}/pixelkit_input/$id',
    'displayName': id == token ? 'Private photo.png' : 'Another photo.png',
    'mimeType': 'image/png',
    'byteCount': 69,
    'width': 1,
    'height': 1,
  };

  Future<void> launch(WidgetTester tester, {AppExportHistory? history}) async {
    tester.view.physicalSize = const Size(520, 1120);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home: OcrScreen(history: history)));
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final finder = find.text(label);
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pump();
  }

  testWidgets(
    'selectable result, explicit copy, verified UTF-8 save and private History',
    (tester) async {
      final dir = await makeSandbox(tester);
      const text = '  École 123\nSecond line!  ';
      final stageDir = Directory('${dir.path}/pixelkit_output')..createSync();
      final stage = File('${stageDir.path}/$exportToken');
      final journal = File('${dir.path}/pixelkit_history/exports.v1.json');
      final history = AppExportHistory();
      var copied = 0;
      var staged = 0;
      var saves = 0;
      var released = 0;
      var copiedImports = 0;
      messenger.setMockMethodCallHandler(files, (call) async {
        if (call.method == 'release') {
          copiedImports++;
          expect(call.arguments, {'token': token});
          return null;
        }
        expect(call.method, 'pickImage');
        return photo(dir, token);
      });
      messenger.setMockMethodCallHandler(ocr, (call) async {
        expect(call.method, 'recognize');
        expect(call.arguments, {'token': token});
        return text;
      });
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          expect(call.arguments, {'text': text});
          copied++;
        }
        return null;
      });
      messenger.setMockMethodCallHandler(historyPort, (call) async {
        expect(call.method, 'journalPath');
        return journal.path;
      });
      messenger.setMockMethodCallHandler(exports, (call) async {
        switch (call.method) {
          case 'allocate':
            staged++;
            return {'token': exportToken, 'path': stage.path};
          case 'save':
            saves++;
            expect(call.arguments, {
              'token': exportToken,
              'displayName': 'PixelKit-Text.txt',
              'mimeType': 'text/plain',
            });
            expect(stage.readAsBytesSync(), utf8.encode(text));
            return {
              'uri': 'content://documents/verified-ocr',
              'displayName': 'PixelKit-Text (1).txt',
              'mimeType': 'text/plain',
              'byteCount': stage.lengthSync(),
            };
          case 'release':
            released++;
            if (stage.existsSync()) stage.deleteSync();
            return null;
        }
        throw PlatformException(code: 'unexpected');
      });

      await launch(tester, history: history);
      await tap(tester, 'Choose photo');
      await tap(tester, 'Recognize text');
      final widget = tester.widget<SelectableText>(find.byType(SelectableText));
      expect(widget.data, text);
      expect(staged, 0);
      expect(copied, 0);
      expect(saves, 0);
      expect(journal.existsSync(), isFalse);
      await tap(tester, 'Copy text');
      expect(copied, 1);
      expect(find.text('Text copied.'), findsOneWidget);
      await tester.runAsync(() async {
        await tap(tester, 'Save TXT');
        for (var i = 0; i < 100 && released < 1; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
        }
      });
      await tester.pumpAndSettle();
      expect(find.text('Saved as PixelKit-Text (1).txt'), findsOneWidget);
      expect(saves, 1);
      expect(released, 1);
      expect(stage.existsSync(), isFalse);
      final records = (await tester.runAsync(history.list))!;
      expect(records.single.toolId, 'ocr');
      expect(
        records.single.outputUri.toString(),
        'content://documents/verified-ocr',
      );
      final raw = journal.readAsStringSync();
      expect(raw, isNot(contains('École')));
      expect(raw, isNot(contains('Private photo.png')));
      expect(raw, isNot(contains('pixelkit_input')));
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(copiedImports, 1);
    },
  );

  testWidgets(
    'cancellation suppresses late text and changing photo releases the old import',
    (tester) async {
      final dir = await makeSandbox(tester);
      final delayed = Completer<String?>();
      var picks = 0;
      var calls = 0;
      var cancelled = 0;
      final released = <String>[];
      messenger.setMockMethodCallHandler(files, (call) async {
        if (call.method == 'release') {
          released.add(call.arguments['token'] as String);
          return null;
        }
        expect(call.method, 'pickImage');
        return photo(dir, picks++ == 0 ? token : nextToken);
      });
      messenger.setMockMethodCallHandler(ocr, (call) async {
        if (call.method == 'cancel') {
          cancelled++;
          return null;
        }
        calls++;
        return switch (calls) {
          1 => 'previous result',
          2 => delayed.future,
          _ => '',
        };
      });

      await launch(tester);
      await tap(tester, 'Choose photo');
      await tap(tester, 'Recognize text');
      expect(find.text('previous result'), findsOneWidget);
      await tap(tester, 'Recognize text');
      expect(find.text('previous result'), findsNothing);
      expect(find.text('Recognizing text…'), findsOneWidget);
      await tap(tester, 'Cancel recognition');
      expect(cancelled, 1);
      expect(find.text('Cancelling recognition…'), findsOneWidget);
      delayed.complete('late discarded text');
      await tester.pumpAndSettle();
      expect(find.text('late discarded text'), findsNothing);
      expect(find.text('Recognition cancelled.'), findsOneWidget);
      expect(find.byType(SelectableText), findsNothing);
      await tap(tester, 'Change photo');
      expect(released, [token]);
      await tap(tester, 'Recognize text');
      expect(
        find.text('No Latin text found. Try a clearer photo.'),
        findsOneWidget,
      );
      expect(find.text('Save TXT'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(released, [token, nextToken]);
    },
  );

  testWidgets(
    'unavailable picker fallback and missing OCR never claim a result',
    (tester) async {
      final dir = await makeSandbox(tester);
      final requests = <bool>[];
      messenger.setMockMethodCallHandler(files, (call) async {
        if (call.method == 'release') return null;
        final localOnly = call.arguments['localOnly'] as bool;
        requests.add(localOnly);
        if (!localOnly) throw PlatformException(code: 'unavailable');
        return photo(dir, token);
      });
      await launch(tester);
      await tap(tester, 'Choose photo');
      expect(find.text('Choose a local photo'), findsOneWidget);
      await tap(tester, 'Choose a local photo');
      expect(requests, [false, true]);
      messenger.setMockMethodCallHandler(ocr, (_) async {
        throw MissingPluginException('isolated test build');
      });
      await tap(tester, 'Recognize text');
      await tester.pumpAndSettle();
      expect(
        find.text(
          'The Latin text recognizer is unavailable on this device or build.',
        ),
        findsOneWidget,
      );
      expect(find.byType(SelectableText), findsNothing);
    },
  );

  testWidgets(
    'cancelled save releases the private text stage without recording History',
    (tester) async {
      final dir = await makeSandbox(tester);
      final stageDir = Directory('${dir.path}/pixelkit_output')..createSync();
      final stage = File('${stageDir.path}/$exportToken');
      var releases = 0;
      var journalCalls = 0;
      messenger.setMockMethodCallHandler(
        files,
        (call) async => call.method == 'pickImage' ? photo(dir, token) : null,
      );
      messenger.setMockMethodCallHandler(
        ocr,
        (_) async => 'Only local until saved',
      );
      messenger.setMockMethodCallHandler(historyPort, (_) async {
        journalCalls++;
        return '${dir.path}/pixelkit_history/exports.v1.json';
      });
      messenger.setMockMethodCallHandler(exports, (call) async {
        if (call.method == 'allocate') {
          return {'token': exportToken, 'path': stage.path};
        }
        if (call.method == 'save') return null;
        if (call.method == 'release') {
          releases++;
          if (stage.existsSync()) stage.deleteSync();
          return null;
        }
        throw PlatformException(code: 'unexpected');
      });
      await launch(tester, history: AppExportHistory());
      await tap(tester, 'Choose photo');
      await tap(tester, 'Recognize text');
      await tester.runAsync(() async {
        await tap(tester, 'Save TXT');
        for (var i = 0; i < 100 && releases < 1; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
        }
      });
      await tester.pumpAndSettle();
      expect(find.text('Save cancelled.'), findsOneWidget);
      expect(journalCalls, 0);
      expect(releases, 1);
      expect(stage.existsSync(), isFalse);
      expect(find.byType(SelectableText), findsOneWidget);
    },
  );
}
