import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pixelkit/core/files/file_export.dart';
import 'package:pixelkit/core/files/pdf_input.dart';
import 'package:pixelkit/core/services/pdf_pages_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('pixelkit/pdf_pages');
  const exports = MethodChannel('pixelkit/file_export');
  const service = PdfPagesService(
    channel: channel,
    exporter: FileExport(channel: exports),
  );
  const lease = '00000000-0000-4000-8000-000000000009';
  const first = '00000000-0000-4000-8000-000000000001';
  const second = '00000000-0000-4000-8000-000000000002';

  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final enableHost =
      Platform.environment['PIXELKIT_RUN_PDFIUM_HOST'] == 'yes' &&
      Platform.isLinux;

  Matcher failure(PdfPagesError kind) =>
      throwsA(isA<PdfPagesFailure>().having((e) => e.kind, 'kind', kind));

  ImportedPdf input(
    String token, {
    int bytes = 100,
    String path = '/untrusted/original.pdf',
  }) => ImportedPdf(
    token: token,
    path: path,
    displayName: 'specimen.pdf',
    mimeType: 'application/pdf',
    byteCount: bytes,
  );

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(exports, null);
  });

  test(
    'catalog availability only asks for configuration, not a PDF lease',
    () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return true;
      });
      expect(await service.available(), isTrue);
      expect(calls, ['available']);
    },
  );

  test('missing or malformed feature gate is strictly unavailable', () async {
    expect(await service.available(), isFalse);
    for (final invalid in [
      null,
      'true',
      1,
      {'available': true},
    ]) {
      messenger.setMockMethodCallHandler(channel, (_) async => invalid);
      expect(await service.available(), isFalse);
    }
  });

  test(
    'input UUID, aggregate bytes, and ordered range caps precede native work',
    () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return null;
      });
      await expectLater(
        service.inspect(input('/sdcard/source.pdf')),
        failure(PdfPagesError.invalidSource),
      );
      await expectLater(
        service.merge([
          input(first, bytes: 32 * 1024 * 1024),
          input(second, bytes: 1),
        ]),
        failure(PdfPagesError.resourceLimit),
      );
      await expectLater(
        service.split(input(first), [const PdfPageRange(4, 3)]),
        failure(PdfPagesError.invalidRange),
      );
      await expectLater(
        service.split(
          input(first),
          List.filled(9, const PdfPageRange(1, 1)),
          separate: true,
        ),
        failure(PdfPagesError.resourceLimit),
      );
      expect(calls, isEmpty);
    },
  );

  test('pending lease is exclusive, cancellable, and never allocates output on cancel', () async {
    final acquisition = Completer<Object?>();
    final timeline = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      timeline.add(call.method);
      if (call.method == 'acquire') return acquisition.future;
      expect(call.arguments, {'lease': lease});
      return null;
    });
    messenger.setMockMethodCallHandler(exports, (call) async {
      fail('No stage allocation expected: ${call.method}');
    });
    final operation = service.merge([input(first), input(second)]);
    final cancelled = expectLater(operation, failure(PdfPagesError.cancelled));
    await expectLater(
      service.inspect(input(first)),
      failure(PdfPagesError.busy),
    );
    await service.cancel();
    acquisition.complete({
      'lease': lease,
      'inputRoot': '/private/pixelkit_pdf_input',
      'outputRoot': '/private/pixelkit_output',
    });
    await cancelled;
    expect(timeline, ['acquire', 'release']);
  });

  test(
    'unpaired cache roots release known lease, never inspect foreign paths',
    () async {
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'acquire') {
          return {
            'lease': lease,
            'inputRoot': '/private/pixelkit_pdf_input',
            'outputRoot': '/different/pixelkit_output',
          };
        }
        expect(call.arguments, {'lease': lease});
        return null;
      });
      await expectLater(
        service.inspect(input(first)),
        failure(PdfPagesError.unavailable),
      );
      expect(calls, ['acquire', 'release']);
    },
  );

  test('host PDFium worker: inspect, ordered merge, range split, cleanup, and reusable lease', () async {
    final folder = await Directory.systemTemp.createTemp(
      'pixelkit_pdf_service_',
    );
    addTearDown(() => folder.delete(recursive: true));
    final root = await folder.resolveSymbolicLinks();
    final inbound = await Directory('$root/pixelkit_pdf_input').create();
    final outgoing = await Directory('$root/pixelkit_output').create();
    var active = false;
    var leaseCount = 0;
    var outputs = 0;
    var invalidStage = false;
    Completer<void>? readyToRelease;
    Completer<void>? allowRelease;
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'available':
          return true;
        case 'acquire':
          expect(active, isFalse);
          active = true;
          leaseCount++;
          return {
            'lease': lease,
            'inputRoot': inbound.path,
            'outputRoot': outgoing.path,
          };
        case 'release':
          expect(active, isTrue);
          expect(call.arguments, {'lease': lease});
          if (readyToRelease != null) {
            readyToRelease.complete();
            await allowRelease!.future;
          }
          active = false;
          return null;
        default:
          fail('Unexpected lease method');
      }
    });
    messenger.setMockMethodCallHandler(exports, (call) async {
      switch (call.method) {
        case 'allocate':
          expect(active, isTrue);
          outputs++;
          final suffix = outputs.toString().padLeft(12, '0');
          final token = '00000000-0000-4000-8001-$suffix';
          final stage = await File('${outgoing.path}/$token').create();
          if (invalidStage) await stage.writeAsBytes([0]);
          return {'token': token, 'path': stage.path};
        case 'release':
          final path = '${outgoing.path}/${call.arguments['token']}';
          final stage = File(path);
          if (await stage.exists()) await stage.delete();
          return null;
        default:
          fail('Unexpected output method');
      }
    });

    Future<ImportedPdf> create(String token, List<String> pages) async {
      final document = pw.Document();
      for (final text in pages) {
        document.addPage(pw.Page(build: (_) => pw.Text(text)));
      }
      final data = await document.save();
      await File('${inbound.path}/$token').writeAsBytes(data);
      // An arbitrary caller path may not override the native private root.
      return input(token, bytes: data.length);
    }

    final a = await create(first, ['ALPHA FIRST', 'ALPHA SECOND']);
    final b = await create(second, ['BRAVO THIRD']);
    final originalA = await File('${inbound.path}/$first').readAsBytes();
    final originalB = await File('${inbound.path}/$second').readAsBytes();
    expect(await service.available(), isTrue);
    expect((await service.inspect(a)).pageCount, 2);
    final merged = await service.merge([b, a]);
    expect(merged.pageCount, 3);
    expect(await File(merged.stage.path).length(), merged.byteCount);
    final text = await Process.run('pdftotext', [merged.stage.path, '-']);
    expect(text.exitCode, 0);
    expect(
      text.stdout,
      matches(RegExp(r'BRAVO THIRD[\s\S]*ALPHA FIRST[\s\S]*ALPHA SECOND')),
    );
    final split = await service.split(a, [
      const PdfPageRange(2, 2),
      const PdfPageRange(1, 1),
    ], separate: true);
    expect(split.map((item) => item.pageCount), [1, 1]);
    final splitText = await Future.wait([
      for (final result in split)
        Process.run('pdftotext', [result.stage.path, '-']),
    ]);
    expect(splitText[0].stdout, contains('ALPHA SECOND'));
    expect(splitText[1].stdout, contains('ALPHA FIRST'));
    await service.release(merged);
    for (final result in split) {
      await service.release(result);
    }
    final combined = await service.split(a, [
      const PdfPageRange(2, 2),
      const PdfPageRange(1, 1),
    ]);
    expect(combined.single.pageCount, 2);
    final combinedText = await Process.run('pdftotext', [
      combined.single.stage.path,
      '-',
    ]);
    expect(
      combinedText.stdout,
      matches(RegExp(r'ALPHA SECOND[\s\S]*ALPHA FIRST')),
    );
    await service.release(combined.single);
    await expectLater(
      service.inspect(input(first, bytes: a.byteCount + 1)),
      failure(PdfPagesError.invalidSource),
    );
    invalidStage = true;
    await expectLater(service.merge([a, b]), failure(PdfPagesError.storage));
    expect(await outgoing.list().toList(), isEmpty);
    invalidStage = false;
    readyToRelease = Completer<void>();
    allowRelease = Completer<void>();
    final cancelled = expectLater(
      service.merge([a, b]),
      failure(PdfPagesError.cancelled),
    );
    await readyToRelease.future;
    // The worker has completed real PDFium work and disposed its native
    // library. Navigation can still cancel before the receipt is published.
    expect(await outgoing.list().toList(), hasLength(1));
    await service.cancel();
    allowRelease.complete();
    await cancelled;
    readyToRelease = null;
    allowRelease = null;
    expect(await outgoing.list().toList(), isEmpty);
    expect((await service.inspect(b)).pageCount, 1);
    expect(
      await File('${inbound.path}/$first').readAsBytes(),
      orderedEquals(originalA),
    );
    expect(
      await File('${inbound.path}/$second').readAsBytes(),
      orderedEquals(originalB),
    );
    expect(leaseCount, 8);
    expect(active, isFalse);
  }, skip: !enableHost);
}
