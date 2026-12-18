import 'dart:io';

import 'package:flutter/services.dart';

import '../files/file_export.dart';
import 'export_history.dart';

enum HistoryOpenError { missing, noViewer, busy }

final class HistoryOpenFailure implements Exception {
  const HistoryOpenFailure(this.kind);
  final HistoryOpenError kind;
  String get message => switch (kind) {
    HistoryOpenError.missing => 'This file may have moved or access may have expired. Look for it in Files or your gallery.',
    HistoryOpenError.noViewer =>
      'No app is available to open this file type. Try opening it from Files.',
    HistoryOpenError.busy => 'Another file is opening. Try again in a moment.',
  };
}

/// Single app-scoped owner of the journal; takes no broad storage permissions.
final class AppExportHistory {
  AppExportHistory({
    this.channel = const MethodChannel('pixelkit/export_history'),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final MethodChannel channel;
  final DateTime Function() _now;
  Future<ExportHistory>? _repository;

  Future<ExportHistory> _getRepository() async {
    final loading = _repository ??= _load();
    try {
      return await loading;
    } on Object {
      if (identical(loading, _repository)) _repository = null;
      rethrow;
    }
  }

  Future<ExportHistory> _load() async {
    final path = await channel.invokeMethod<String>('journalPath');
    if (path == null ||
        !path.startsWith('/') ||
        !path.endsWith('/pixelkit_history/exports.v1.json')) {
      throw const FileSystemException('Export history path is unavailable');
    }
    return ExportHistory(File(path));
  }

  Future<List<SavedExport>> list() async => (await _getRepository()).list();
  Future<void> clear() async => (await _getRepository()).clear();

  Future<void> recordVerified({
    required String operationId,
    required String toolId,
    required ExportDestination destination,
  }) async {
    final repository = await _getRepository();
    await repository.record(
      SavedExport(
        id: operationId,
        toolId: toolId,
        savedAt: _now(),
        outputUri: destination.uri,
        displayName: destination.displayName,
        mimeType: destination.mimeType,
        bytes: destination.byteCount,
      ),
    );
  }

  Future<void> open(SavedExport record) async {
    try {
      await channel.invokeMethod<void>('open', {
        'uri': record.outputUri.toString(),
        'mimeType': record.mimeType,
      });
    } on PlatformException catch (e) {
      throw HistoryOpenFailure(switch (e.code) {
        'noViewer' => HistoryOpenError.noViewer,
        'busy' => HistoryOpenError.busy,
        _ => HistoryOpenError.missing,
      });
    } on MissingPluginException {
      throw const HistoryOpenFailure(HistoryOpenError.missing);
    }
  }
}
