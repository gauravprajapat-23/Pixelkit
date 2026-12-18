// Desktop capability spike only. Never imported by the PixelKit application.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:pdfrx_engine/pdfrx_engine.dart';

const _maxBytes = 32 * 1024 * 1024;
const _maxPages = 40;

enum _Problem { malformed, protected, output, range, limit }

final class _ProbeFailure implements Exception {
  const _ProbeFailure(this.kind);
  final _Problem kind;
}

void _need(bool condition, _Problem kind) {
  if (!condition) throw _ProbeFailure(kind);
}

/// Conservative envelope check before PDFium's repair-tolerant parser.
/// A valid-looking xref header is not proof that all references/streams work.
Future<void> _envelope(File source) async {
  final handle = await source.open();
  try {
    final size = await handle.length();
    _need(size >= 32, _Problem.malformed);
    _need(size <= _maxBytes, _Problem.limit);
    final header = latin1.decode(await handle.read(16));
    _need(
      RegExp(r'^%PDF-(1\.[0-7]|2\.0)\s').hasMatch(header),
      _Problem.malformed,
    );
    await handle.setPosition(math.max(0, size - 4096));
    final tail = latin1.decode(await handle.read(4096));
    final m = RegExp(r'startxref\s+(\d+)\s+%%EOF\s*$').firstMatch(tail);
    final xref = m == null ? null : int.tryParse(m.group(1)!);
    if (xref == null || xref < 9 || xref >= size - 12) {
      throw const _ProbeFailure(_Problem.malformed);
    }
    await handle.setPosition(xref);
    final start = latin1.decode(await handle.read(math.min(size - xref, 4096)));
    _need(
      RegExp(r'^xref\s+\d+\s+\d+\s').hasMatch(start) ||
          (RegExp(r'^\d+\s+\d+\s+obj\b').hasMatch(start) &&
              RegExp(r'/Type\s*/XRef\b').hasMatch(start.split('stream').first)),
      _Problem.malformed,
    );
  } finally {
    await handle.close();
  }
}

Future<PdfDocument> _open(File source) async {
  await _envelope(source);
  PdfDocument document;
  try {
    document = await PdfDocument.openFile(source.path);
  } on PdfPasswordException {
    throw const _ProbeFailure(_Problem.protected);
  } on PdfException catch (failure) {
    // PDFium's unsupported security schemes are not editable either.
    throw _ProbeFailure(
      failure.errorCode == 5 ? _Problem.protected : _Problem.malformed,
    );
  }
  if (document.isEncrypted) {
    await document.dispose();
    throw const _ProbeFailure(_Problem.protected);
  }
  if (document.pages.isEmpty || document.pages.length > _maxPages) {
    await document.dispose();
    throw const _ProbeFailure(_Problem.limit);
  }
  return document;
}

typedef _Size = ({double width, double height, PdfPageRotation rotation});

_Size _inspect(PdfPage page) =>
    (width: page.width, height: page.height, rotation: page.rotation);

Future<void> _verify(File output, List<_Size> expected) async {
  final document = await _open(output);
  try {
    _need(document.pages.length == expected.length, _Problem.output);
    for (var i = 0; i < expected.length; i++) {
      final want = expected[i];
      final got = _inspect(document.pages[i]);
      _need(
        (got.width - want.width).abs() < 0.1 &&
            (got.height - want.height).abs() < 0.1 &&
            got.rotation == want.rotation,
        _Problem.output,
      );
    }
  } finally {
    await document.dispose();
  }
}

Future<void> _compose(List<PdfPage> ordered, File output) async {
  _need(ordered.isNotEmpty && ordered.length <= _maxPages, _Problem.range);
  final expected = ordered.map(_inspect).toList();
  final target = await PdfDocument.createNew(
    sourceName: 'pixelkit-pdf-page-spike',
  );
  var created = false;
  var passed = false;
  try {
    _need(target.supportsStreamingSave, _Problem.output);
    target.pages = ordered;
    // Source documents stay open while PDFium imports their page resources.
    _need(await target.assemble(), _Problem.output);

    await output.create(exclusive: true);
    created = true;
    final stream = await output.open(mode: FileMode.writeOnly);
    try {
      final written = await target.saveTo((chunk, position) async {
        _need(position + chunk.length <= _maxBytes, _Problem.limit);
        await stream.writeFrom(chunk);
        return chunk.length;
      });
      await stream.flush();
      _need(written > 0 && written == await stream.length(), _Problem.output);
    } finally {
      await stream.close();
    }
    await _verify(output, expected);
    passed = true;
  } finally {
    try {
      await target.dispose();
    } finally {
      if (created && !passed) await output.delete();
    }
  }
}

Future<void> _requireRejection(File source, _Problem kind) async {
  try {
    final invalid = await _open(source);
    await invalid.dispose();
  } on _ProbeFailure catch (error) {
    _need(error.kind == kind, _Problem.output);
    print('PASS rejected ${kind.name}');
    return;
  }
  throw StateError('Expected ${kind.name} source rejection.');
}

List<PdfPage> _ranges(PdfDocument source, List<(int, int)> ranges) {
  final selected = <PdfPage>[];
  for (final (first, last) in ranges) {
    _need(
      first >= 1 && first <= last && last <= source.pages.length,
      _Problem.range,
    );
    selected.addAll(source.pages.sublist(first - 1, last));
  }
  _need(selected.isNotEmpty && selected.length <= _maxPages, _Problem.range);
  return selected;
}

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    throw ArgumentError(
      'Run dart run probe.dart <synthetic-fixture-directory>.',
    );
  }
  final root = Directory(args.single);
  File file(String name) => File('${root.path}/$name');
  await pdfrxInitialize(tmpPath: root.path);
  final sources = [file('before-a.pdf'), file('before-b.pdf')];
  final hashes = await Future.wait(sources.map((file) => file.readAsBytes()));
  final a = await _open(sources[0]);
  try {
    final b = await _open(sources[1]);
    try {
      await _compose([...b.pages, ...a.pages], file('merge-b-a.pdf'));
      print('PASS merge B1,A1,A2 opened with expected page geometry');
    } finally {
      await b.dispose();
    }
    await _compose(_ranges(a, [(2, 2), (1, 1)]), file('split-a-2-1.pdf'));
    print('PASS split selection ranges 2 then 1 opened with expected geometry');
    try {
      _ranges(a, [(1, 3)]);
      throw StateError('Expected invalid range rejection.');
    } on _ProbeFailure catch (error) {
      _need(error.kind == _Problem.range, _Problem.output);
      print('PASS rejected out-of-range split');
    }
  } finally {
    await a.dispose();
  }
  await _requireRejection(file('invalid.pdf'), _Problem.malformed);
  await _requireRejection(file('damaged-xref.pdf'), _Problem.malformed);
  await _requireRejection(file('protected-password.pdf'), _Problem.protected);
  await _requireRejection(
    file('protected-empty-password.pdf'),
    _Problem.protected,
  );
  for (var i = 0; i < sources.length; i++) {
    final previous = hashes[i];
    final actual = await sources[i].readAsBytes();
    _need(actual.length == previous.length, _Problem.output);
    for (var j = 0; j < previous.length; j++) {
      _need(actual[j] == previous[j], _Problem.output);
    }
  }
  print('PASS original synthetic inputs unchanged');
}
