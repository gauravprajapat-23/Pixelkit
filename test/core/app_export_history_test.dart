import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixelkit/core/files/file_export.dart';
import 'package:pixelkit/core/history/app_export_history.dart';
import 'package:pixelkit/features/history/history_panel.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('pixelkit/export_history');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory root;
  late String path;
  late AppExportHistory history;
  late int pathCalls;
  late Map<Object?, Object?>? opened;
  String? failure;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('pixelkit-app-history');
    path = '${root.path}/pixelkit_history/exports.v1.json';
    history = AppExportHistory(now: () => DateTime.utc(2026, 12, 16));
    opened = null;
    failure = null;
    pathCalls = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'journalPath':
          pathCalls++;
          if (failure == 'storage') throw PlatformException(code: failure!);
          return path;
        case 'open':
          opened = Map<Object?, Object?>.from(call.arguments as Map);
          if (failure != null) throw PlatformException(code: failure!);
          return null;
        default:
          fail('Unexpected method ${call.method}');
      }
    });
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  });

  Future<void> record() => history.recordVerified(
    operationId: 'save-1',
    toolId: 'image-compressor',
    destination: ExportDestination(
      uri: Uri.parse('content://media/output/1'),
      displayName: 'Actual file (1).png',
      mimeType: 'image/png',
      byteCount: 850,
    ),
  );

  test(
    'successful receipt uses provider name and actual output URI; no inputs',
    () async {
      await Future.wait([record(), record()]);
      final rows = await history.list();
      expect(pathCalls, 1);
      expect(rows, hasLength(1));
      expect(rows.single.displayName, 'Actual file (1).png');
      expect(rows.single.savedAt, DateTime.utc(2026, 12, 16));
      expect(await File(path).readAsString(), isNot(contains('source')));
      await history.open(rows.single);
      expect(opened, {
        'uri': 'content://media/output/1',
        'mimeType': 'image/png',
      });
    },
  );

  test('failed storage initialization is retryable', () async {
    failure = 'storage';
    await expectLater(history.list(), throwsA(isA<PlatformException>()));
    failure = null;
    expect(await history.list(), isEmpty);
    expect(pathCalls, 2);
  });

  test('missing, expired access and no viewer remain actionable', () async {
    await record();
    final row = (await history.list()).single;
    for (final kind in [
      HistoryOpenError.missing,
      HistoryOpenError.noViewer,
      HistoryOpenError.busy,
    ]) {
      failure = kind.name;
      await expectLater(
        history.open(row),
        throwsA(isA<HistoryOpenFailure>().having((f) => f.kind, 'kind', kind)),
      );
    }
  });

  testWidgets(
    'missing file notice, cancel clear, then confirm metadata-only clear',
    (tester) async {
      final original = await tester.runAsync(() async {
        await record();
        return File('${root.path}/keep.png').writeAsBytes([1, 2, 3]);
      });
      await tester.runAsync(() async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: HistoryPanel(history: history)),
          ),
        );
        for (
          var i = 0;
          i < 100 && find.text('Open saved file').evaluate().isEmpty;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
        }
      });
      expect(find.text('Actual file (1).png'), findsOneWidget);
      failure = 'missing';
      await tester.tap(find.text('Open saved file'));
      await tester.pumpAndSettle();
      expect(find.textContaining('This file may have moved'), findsOneWidget);
      await tester.tap(find.text('Clear history'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Keep history'));
      await tester.pumpAndSettle();
      expect(find.text('Actual file (1).png'), findsOneWidget);
      await tester.tap(find.text('Clear history'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('Clear history').last);
        for (
          var i = 0;
          i < 100 && find.text('No exports yet').evaluate().isEmpty;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump(const Duration(milliseconds: 16));
        }
      });
      expect(find.text('No exports yet'), findsOneWidget);
      expect(original!.readAsBytesSync(), [1, 2, 3]);
    },
  );
}
