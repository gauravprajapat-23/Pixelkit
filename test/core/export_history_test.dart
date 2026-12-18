import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pixelkit/core/history/export_history.dart';

void main() {
  late Directory dir;
  late File journal;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pixelkit_history_test');
    journal = File('${dir.path}/history.json');
  });
  tearDown(() => dir.delete(recursive: true));

  SavedExport item(int id, {String name = 'photo (1).jpg'}) => SavedExport(
    id: 'save-$id',
    toolId: 'image-compressor',
    savedAt: DateTime.utc(2026, 12, 16),
    outputUri: Uri.parse('content://downloads/document/$id'),
    displayName: name,
    mimeType: 'image/jpeg',
    bytes: 400,
  );

  test(
    'bounded records persist actual names and URIs after reopening',
    () async {
      final history = ExportHistory(journal, limit: 2);
      await Future.wait([
        history.record(item(1)),
        history.record(item(2)),
        history.record(item(3)),
      ]);
      final rows = await ExportHistory(journal, limit: 2).list();
      expect(rows.map((r) => r.id), ['save-3', 'save-2']);
      expect(rows.first.displayName, 'photo (1).jpg');
      expect(rows.first.outputUri.toString(), 'content://downloads/document/3');
    },
  );

  test('concurrent retries record a saved operation only once', () async {
    final history = ExportHistory(journal);
    await Future.wait(List.generate(6, (_) => history.record(item(1))));
    expect(await history.list(), hasLength(1));
  });

  test(
    'clear removes journal records but leaves existing files alone',
    () async {
      final original = await File('${dir.path}/photo.jpg')
          .writeAsString('original');
      final history = ExportHistory(journal);
      await history.record(item(1));
      await history.clear();
      expect(await history.list(), isEmpty);
      expect(await original.readAsString(), 'original');
    },
  );

  test(
    'discard interrupted journal temp without hiding committed history',
    () async {
      final history = ExportHistory(journal);
      await history.record(item(1));
      final tmp = await File('${journal.path}.tmp').writeAsString('bad');
      expect(await history.list(), hasLength(1));
      expect(await tmp.exists(), isFalse);
    },
  );

  test('malformed history falls back and next save succeeds', () async {
    await journal.writeAsString('{');
    final history = ExportHistory(journal);
    expect(await history.list(), isEmpty);
    await history.record(item(1));
    expect(await history.list(), hasLength(1));
  });

  test('rejects provider names containing paths or control characters', () {
    expect(() => item(1, name: '../photo.jpg'), throwsFormatException);
    expect(() => item(1, name: 'bad\\name.jpg'), throwsFormatException);
  });
}
