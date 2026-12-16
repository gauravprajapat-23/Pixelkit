// Standalone executable test: synthetic fixtures plus pinned desktop PDFium.
import 'dart:io';
import 'dart:typed_data';

import 'package:pixelkit_pdf_pages_spike/strict_pdf_pages.dart';

void _need(bool value, String expectation) {
  if (!value) throw StateError(expectation);
}

void _refuses(
  StrictPdfResult Function() operation,
  StrictPdfError code, {
  int? sourceNumber,
}) {
  try {
    operation();
  } on StrictPdfException catch (error) {
    _need(
      error.code == code && error.sourceNumber == sourceNumber,
      'Expected $code on $sourceNumber, got $error',
    );
    print(
      'PASS refused ${code.name}${sourceNumber == null ? '' : ' on source $sourceNumber'}',
    );
    return;
  }
  throw StateError('Expected rejection of ${code.name}');
}

void _save(String path, StrictPdfResult result) {
  final file = File(path);
  file.createSync(exclusive: true);
  var success = false;
  try {
    file.writeAsBytesSync(result.bytes, flush: true);
    success = true;
  } finally {
    if (!success) file.deleteSync();
  }
}

void main(List<String> args) {
  if (args.length != 1) {
    throw ArgumentError(
      'Run against one freshly generated synthetic fixture directory.',
    );
  }
  final root = Directory(args.single);
  String path(String name) => '${root.path}/$name';
  Uint8List input(String name) => File(path(name)).readAsBytesSync();
  final originalA = input('before-a.pdf');
  final a = Uint8List.fromList(originalA);
  final originalB = input('before-b.pdf');
  final b = Uint8List.fromList(originalB);
  final replay = StrictPdfPages.openIsolated(
    modulePath: Platform.environment['PDFIUM_PATH'] ?? '',
  );
  try {
    final merged = replay.merge([b, a]);
    _need(
      merged.pageCount == 3 && merged.pages[2].quarterTurns == 1,
      'Merge geometry altered',
    );
    _save(path('merge-b-a.pdf'), merged);
    print('PASS native ordered merge reopened (B1, A1, A2)');

    final split = replay.split(a, [
      const StrictPdfRange(2, 2),
      const StrictPdfRange(1, 1),
    ]);
    _need(
      split.pageCount == 2 && split.pages.first.quarterTurns == 1,
      'Split geometry altered',
    );
    _save(path('split-a-2-1.pdf'), split);
    print('PASS native ordered range split reopened (A2, A1)');

    final duplicate = replay.split(a, [
      const StrictPdfRange(2, 2),
      const StrictPdfRange(2, 2),
    ]);
    _need(
      duplicate.pageCount == 2 &&
          duplicate.pages.every((page) => page.quarterTurns == 1),
      'Duplicate ranges not preserved',
    );
    print('PASS explicit duplicate pages both retained');

    final boxes = replay.split(input('extended-boxes.pdf'), [
      const StrictPdfRange(2, 2),
    ]);
    _need(
      boxes.pageCount == 1 &&
          boxes.pages.first.media.left == -20 &&
          boxes.pages.first.crop.right == 458 &&
          boxes.pages.first.bleed.right == 440 &&
          boxes.pages.first.trim.right == 420 &&
          boxes.pages.first.art.top == 222,
      'Explicit page boxes altered',
    );
    _save(path('geometry-strict.pdf'), boxes);
    print(
      'PASS nonzero page-box origins and exact effective geometry reopened',
    );

    _refuses(
      () => replay.merge([a, input('repaired-xref.pdf')]),
      StrictPdfError.repairedXref,
      sourceNumber: 2,
    );
    _refuses(
      () => replay.split(input('repaired-xref.pdf'), [
        const StrictPdfRange(1, 1),
      ]),
      StrictPdfError.repairedXref,
      sourceNumber: 1,
    );
    _refuses(
      () => replay.merge([input('invalid.pdf')]),
      StrictPdfError.malformed,
      sourceNumber: 1,
    );
    _refuses(
      () => replay.merge([input('damaged-xref.pdf')]),
      StrictPdfError.malformed,
      sourceNumber: 1,
    );
    _refuses(
      () => replay.merge([input('protected-password.pdf')]),
      StrictPdfError.protectedPdf,
      sourceNumber: 1,
    );
    _refuses(
      () => replay.merge([input('protected-empty-password.pdf')]),
      StrictPdfError.protectedPdf,
      sourceNumber: 1,
    );
    _refuses(
      () => replay.merge([input('interactive.pdf')]),
      StrictPdfError.unsupportedInteractive,
      sourceNumber: 1,
    );
    _refuses(
      () => replay.merge([input('huge-box.pdf')]),
      StrictPdfError.resourceLimit,
      sourceNumber: 1,
    );
    _refuses(
      () => replay.merge([input('page-limit.pdf')]),
      StrictPdfError.resourceLimit,
      sourceNumber: 1,
    );
    _refuses(
      () => replay.merge(List.filled(StrictPdfPages.maxSources + 1, a)),
      StrictPdfError.resourceLimit,
    );
    _refuses(
      () => replay.split(a, [const StrictPdfRange(1, 3)]),
      StrictPdfError.invalidRange,
    );

    _refuses(
      () => replay.merge([input('nested-form-limit.pdf')]),
      StrictPdfError.resourceLimit,
      sourceNumber: 1,
    );
    _refuses(
      () => replay.merge([input('image-edge-limit.pdf')]),
      StrictPdfError.resourceLimit,
      sourceNumber: 1,
    );
    final oversized = Uint8List(StrictPdfPages.maxInputBytes ~/ 2 + 1);
    _refuses(
      () => replay.merge([oversized, oversized]),
      StrictPdfError.resourceLimit,
      sourceNumber: 2,
    );

    for (final (original, copy) in [(originalA, a), (originalB, b)]) {
      _need(original.length == copy.length, 'Input length altered');
      for (var i = 0; i < copy.length; i++) {
        _need(original[i] == copy[i], 'Input bytes altered');
      }
    }
    print('PASS all caller-owned original bytes unchanged');
  } finally {
    replay.dispose();
  }
  _refuses(() => replay.merge([a]), StrictPdfError.workerClosed);
}
