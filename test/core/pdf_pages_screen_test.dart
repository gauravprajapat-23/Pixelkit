import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixelkit/core/files/file_export.dart';
import 'package:pixelkit/core/files/pdf_input.dart';
import 'package:pixelkit/core/history/app_export_history.dart';
import 'package:pixelkit/core/services/pdf_pages_service.dart';
import 'package:pixelkit/features/pdf_pages/pdf_pages_screen.dart';

const _one = '01000000-2222-3333-4444-555555555555';
const _two = '02000000-2222-3333-4444-555555555555';
const _out1 = 'cf000000-2222-3333-4444-555555555551';
const _out2 = 'cf000000-2222-3333-4444-555555555552';

Map<String, Object> _pdf(String token, String name) => {
  'token': token,
  'path': '/test/pixelkit_pdf_input/$token',
  'displayName': '$name.pdf',
  'mimeType': 'application/pdf',
  'byteCount': 1200,
};

PdfPagesOutput _output(String token, int count, [int bytes = 500]) =>
    PdfPagesOutput(
      stage: StagedExport(token: token, path: '/test/pixelkit_output/$token'),
      pageCount: count,
      byteCount: bytes,
    );

final class _FakePages implements PdfPagesBackend {
  _FakePages({required this.pageCount, this.onMerge, this.onSplit});

  final int Function(ImportedPdf) pageCount;
  final FutureOr<PdfPagesOutput> Function(List<ImportedPdf>)? onMerge;
  final FutureOr<List<PdfPagesOutput>> Function(List<PdfPageRange>, bool)?
  onSplit;
  final released = <String>[];
  int cancels = 0;

  @override
  Future<bool> available() async => true;

  @override
  Future<PdfDocumentInfo> inspect(ImportedPdf source) async =>
      PdfDocumentInfo(pageCount: pageCount(source));

  @override
  Future<PdfPagesOutput> merge(List<ImportedPdf> sources) async =>
      await onMerge!(sources);

  @override
  Future<List<PdfPagesOutput>> split(
    ImportedPdf source,
    List<PdfPageRange> ranges, {
    bool separate = false,
  }) async => await onSplit!(ranges, separate);

  @override
  Future<void> cancel() async {
    cancels++;
  }

  @override
  Future<void> release(PdfPagesOutput output) async {
    released.add(output.stage.token);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const input = MethodChannel('pixelkit/pdf_input');
  const exports = MethodChannel('pixelkit/file_export');
  const journal = MethodChannel('pixelkit/export_history');

  setUp(() {
    addTearDown(() {
      for (final channel in [input, exports, journal]) {
        messenger.setMockMethodCallHandler(channel, null);
      }
    });
  });

  Future<void> mount(WidgetTester test, Widget editor) async {
    test.view.physicalSize = const Size(620, 1400);
    test.view.devicePixelRatio = 1;
    addTearDown(test.view.resetPhysicalSize);
    addTearDown(test.view.resetDevicePixelRatio);
    await test.pumpWidget(MaterialApp(home: editor));
  }

  Future<void> tap(WidgetTester test, Finder finder) async {
    await test.ensureVisible(finder);
    await test.tap(finder);
    await test.pump();
  }

  testWidgets(
    'merge respects reordered PDFs and only confirmed file saves appear in History',
    (tester) async {
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('pixelkit-pdf-merge-widget'),
      ))!;
      addTearDown(() => dir.delete(recursive: true));
      final history = AppExportHistory();
      final sourceReleases = <String>[];
      var shares = 0;
      var saves = 0;
      var merged = 0;
      messenger.setMockMethodCallHandler(input, (call) async {
        if (call.method == 'pickPdfs') {
          return [_pdf(_one, 'First original'), _pdf(_two, 'Second original')];
        }
        if (call.method == 'release') {
          sourceReleases.add(call.arguments['token'] as String);
          return null;
        }
        throw PlatformException(code: 'unexpected');
      });
      final backend = _FakePages(
        pageCount: (file) => file.token == _one ? 3 : 2,
        onMerge: (files) {
          merged++;
          expect(files.map((file) => file.token), [_two, _one]);
          return _output(_out1, 5);
        },
      );
      messenger.setMockMethodCallHandler(exports, (call) async {
        expect(call.arguments['token'], _out1);
        expect(call.arguments['mimeType'], 'application/pdf');
        expect(call.arguments['displayName'], 'PixelKit-Merged.pdf');
        if (call.method == 'share') {
          shares++;
          return null;
        }
        if (call.method == 'save') {
          saves++;
          if (saves == 1) return null;
          return {
            'uri': 'content://documents/merged-confirmed',
            'displayName': 'PixelKit-Merged (1).pdf',
            'mimeType': 'application/pdf',
            'byteCount': 500,
          };
        }
        throw PlatformException(code: 'unexpected');
      });
      messenger.setMockMethodCallHandler(journal, (_) async {
        return '${dir.path}/pixelkit_history/exports.v1.json';
      });

      await mount(tester, PdfMergeScreen(history: history, pages: backend));
      await tap(tester, find.text('Add PDFs'));
      await tester.pumpAndSettle();
      expect(find.text('2 PDFs · 5 pages'), findsOneWidget);
      await tap(tester, find.byTooltip('Move Second original.pdf up'));
      await tap(tester, find.widgetWithText(FilledButton, 'Merge PDFs'));
      await tester.pumpAndSettle();
      expect(merged, 1);
      expect(find.text('Merged PDF'), findsOneWidget);
      await tap(tester, find.text('Share PDF'));
      await tester.pumpAndSettle();
      expect(shares, 1);
      expect((await tester.runAsync(history.list)), isEmpty);
      await tap(tester, find.text('Save PDF'));
      await tester.pumpAndSettle();
      expect(find.text('Save cancelled.'), findsOneWidget);
      expect((await tester.runAsync(history.list)), isEmpty);
      await tester.runAsync(() async {
        await tap(tester, find.text('Save PDF'));
        for (var i = 0; i < 50 && (await history.list()).isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 15));
          await tester.pump();
        }
      });
      await tester.pumpAndSettle();
      expect(find.text('Saved as PixelKit-Merged (1).pdf'), findsOneWidget);
      final record = (await tester.runAsync(history.list))!.single;
      expect(record.toolId, 'pdf-merge');
      expect(
        record.outputUri.toString(),
        'content://documents/merged-confirmed',
      );
      expect(
        File('${dir.path}/pixelkit_history/exports.v1.json').readAsStringSync(),
        isNot(contains('original')),
      );
      await tap(tester, find.byTooltip('Remove Second original.pdf'));
      await tester.pumpAndSettle();
      expect(find.text('Merged PDF'), findsNothing);
      expect(sourceReleases, [_two]);
      expect(backend.released, [_out1]);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      expect(sourceReleases, [_two, _one]);
    },
  );

  testWidgets(
    'split rejects overlapping ranges, keeps explicit order and supports verified per-range files',
    (tester) async {
      messenger.setMockMethodCallHandler(
        input,
        (call) async =>
            call.method == 'pickPdf' ? _pdf(_one, 'Private source') : null,
      );
      final splitCalls = <bool>[];
      final backend = _FakePages(
        pageCount: (_) => 8,
        onSplit: (ranges, separate) {
          splitCalls.add(separate);
          expect(ranges.map((range) => (range.first, range.last)), [
            (5, 5),
            (1, 2),
          ]);
          return separate
              ? [_output(_out1, 1), _output(_out2, 2)]
              : [_output(_out1, 3)];
        },
      );
      await mount(tester, PdfSplitScreen(pages: backend));
      await tap(tester, find.text('Choose PDF'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '1-3, 3');
      await tap(tester, find.widgetWithText(FilledButton, 'Split PDF'));
      expect(
        find.text('Remove overlapping ranges or repeated pages.'),
        findsOneWidget,
      );
      expect(splitCalls, isEmpty);
      await tester.enterText(find.byType(TextField), '5, 1-2');
      await tap(tester, find.widgetWithText(FilledButton, 'Split PDF'));
      await tester.pumpAndSettle();
      expect(splitCalls.single, isFalse);
      expect(find.text('Selected pages'), findsOneWidget);
      await tap(tester, find.text('One PDF per range'));
      expect(backend.released, [_out1]);
      expect(find.text('Selected pages'), findsNothing);
      await tap(tester, find.widgetWithText(FilledButton, 'Split PDF'));
      await tester.pumpAndSettle();
      expect(splitCalls.last, isTrue);
      expect(find.text('Range 1: Page 5'), findsOneWidget);
      expect(find.text('Range 2: Pages 1–2'), findsOneWidget);
      expect(find.text('Save PDF'), findsNWidgets(2));
      await tester.enterText(find.byType(TextField), '9');
      await tap(tester, find.widgetWithText(FilledButton, 'Split PDF'));
      expect(
        find.text('One or more pages are outside this document.'),
        findsOneWidget,
      );
      expect(find.text('Save PDF'), findsNothing);
      expect(backend.released, [_out1, _out1, _out2]);
    },
  );

  testWidgets(
    'late output after cancellation is cleaned and left unshareable',
    (tester) async {
      final merge = Completer<PdfPagesOutput>();
      messenger.setMockMethodCallHandler(input, (call) async {
        return call.method == 'pickPdfs'
            ? [_pdf(_one, 'First'), _pdf(_two, 'Second')]
            : null;
      });
      final backend = _FakePages(
        pageCount: (_) => 1,
        onMerge: (_) => merge.future,
      );
      await mount(tester, PdfMergeScreen(pages: backend));
      await tap(tester, find.text('Add PDFs'));
      await tester.pumpAndSettle();
      await tap(tester, find.widgetWithText(FilledButton, 'Merge PDFs'));
      await tap(tester, find.text('Cancel operation'));
      expect(backend.cancels, 1);
      expect(find.text('Cancelling…'), findsOneWidget);
      merge.complete(_output(_out1, 2));
      await tester.pumpAndSettle();
      expect(find.text('Operation cancelled.'), findsOneWidget);
      expect(find.text('Share PDF'), findsNothing);
      expect(backend.released, [_out1]);
    },
  );
  testWidgets(
    'a protected source is rejected before merge and its batch is cleaned',
    (tester) async {
      final released = <String>[];
      messenger.setMockMethodCallHandler(input, (call) async {
        if (call.method == 'pickPdfs') {
          return [_pdf(_one, 'Regular'), _pdf(_two, 'Protected')];
        }
        if (call.method == 'release') {
          released.add(call.arguments['token'] as String);
          return null;
        }
        throw PlatformException(code: 'unexpected');
      });
      const reason = PdfPagesFailure(PdfPagesError.protectedPdf);
      final backend = _FakePages(
        pageCount: (file) {
          if (file.token == _two) throw reason;
          return 1;
        },
      );

      await mount(tester, PdfMergeScreen(pages: backend));
      await tap(tester, find.text('Add PDFs'));
      await tester.pumpAndSettle();
      expect(find.text(reason.message), findsOneWidget);
      expect(find.text('Regular.pdf'), findsNothing);
      expect(find.text('Protected.pdf'), findsNothing);
      expect(released, [_one, _two]);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Merge PDFs'),
            )
            .onPressed,
        isNull,
      );
    },
  );
}
