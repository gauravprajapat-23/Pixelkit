import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Metadata from a destination that successfully closed and passed read-back.
/// Does not represent an input, unsaved preview, or share intent.
final class SavedExport {
  SavedExport({
    required this.id,
    required this.toolId,
    required DateTime savedAt,
    required this.outputUri,
    required this.displayName,
    required this.mimeType,
    required this.bytes,
  }) : savedAt = savedAt.toUtc() {
    if (!_id.hasMatch(id) ||
        !_id.hasMatch(toolId) ||
        outputUri.scheme != 'content' ||
        outputUri.host.isEmpty ||
        outputUri.toString().length > 2048 ||
        displayName.trim().isEmpty ||
        displayName.length > 255 ||
        _invalidName.hasMatch(displayName) ||
        !_mime.hasMatch(mimeType) ||
        bytes <= 0) {
      throw const FormatException('Invalid saved export metadata');
    }
  }

  static final _id = RegExp(r'^[A-Za-z0-9_-]{1,64}$');
  static final _mime = RegExp(r'^[a-z0-9.+-]{1,40}/[a-z0-9.+-]{1,80}$');
  static final _invalidName = RegExp(r'[\x00-\x1f\x7f/\\]');

  final String id, toolId, displayName, mimeType;
  final DateTime savedAt;
  final Uri outputUri;
  final int bytes;

  Map<String, Object> toJson() => {
    'id': id,
    'tool': toolId,
    'savedAt': savedAt.toIso8601String(),
    'outputUri': outputUri.toString(),
    'name': displayName,
    'mime': mimeType,
    'bytes': bytes,
  };

  factory SavedExport.fromJson(Map<String, Object?> json) => SavedExport(
    id: json['id'] as String,
    toolId: json['tool'] as String,
    savedAt: DateTime.parse(json['savedAt'] as String),
    outputUri: Uri.parse(json['outputUri'] as String),
    displayName: json['name'] as String,
    mimeType: json['mime'] as String,
    bytes: json['bytes'] as int,
  );
}

/// One app-scoped instance per file. The file belongs in internal app storage.
/// The journal never opens, unlinks or changes provider/user documents.
final class ExportHistory {
  ExportHistory(this._file, {this.limit = 50}) {
    RangeError.checkValueInInterval(limit, 1, 100, 'limit');
  }

  static const _maxJournalBytes = 512 * 1024;
  final File _file;
  final int limit;
  Future<void> _tail = Future<void>.value();

  Future<T> _serialize<T>(Future<T> Function() action) {
    final next = _tail.then((_) => action());
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return next;
  }

  Future<List<SavedExport>> list() =>
      _serialize(() async => List.unmodifiable(await _read()));

  /// Repeating a confirmed save operation with the same ID is idempotent.
  Future<void> record(SavedExport export) => _serialize(() async {
    final rows = await _read();
    if (rows.any((item) => item.id == export.id)) return;
    await _write([export, ...rows.take(limit - 1)]);
  });

  Future<void> clear() => _serialize(() => _write(const []));

  Future<List<SavedExport>> _read() async {
    final temp = File('${_file.path}.tmp');
    if (await temp.exists()) await temp.delete();
    if (!await _file.exists()) return [];
    if (await _file.length() > _maxJournalBytes) return [];
    try {
      final raw = jsonDecode(await _file.readAsString());
      if (raw is! Map<String, dynamic> ||
          raw['version'] != 1 ||
          raw['exports'] is! List) {
        return [];
      }
      final rows = <SavedExport>[];
      final seen = <String>{};
      for (final row in raw['exports'] as List) {
        if (rows.length >= limit) break;
        if (row is! Map<String, Object?>) continue;
        try {
          final export = SavedExport.fromJson(row);
          if (seen.add(export.id)) rows.add(export);
        } on FormatException {
          continue;
        } on TypeError {
          continue;
        }
      }
      return rows;
    } on FormatException {
      return [];
    }
  }

  Future<void> _write(List<SavedExport> records) async {
    await _file.parent.create(recursive: true);
    final payload = utf8.encode(
      jsonEncode({
        'version': 1,
        'exports': records.map((r) => r.toJson()).toList(),
      }),
    );
    if (payload.length > _maxJournalBytes) {
      throw const FileSystemException(
        'Export history exceeds its storage limit',
      );
    }
    final temp = File('${_file.path}.tmp');
    try {
      await temp.writeAsBytes(payload, flush: true);
      await temp.rename(_file.path);
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }
}
