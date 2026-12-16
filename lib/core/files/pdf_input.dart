import 'package:flutter/services.dart';

/// Private, bounded copy of a user-selected PDF. The original is untouched.
final class ImportedPdf {
  const ImportedPdf({
    required this.token,
    required this.path,
    required this.displayName,
    required this.mimeType,
    required this.byteCount,
  });

  final String token, path, displayName, mimeType;
  final int byteCount;
}

enum PdfInputError {
  busy,
  unavailable,
  denied,
  tooMany,
  oversized,
  batchOversized,
  unsupported,
  corrupt,
  storage,
}

final class PdfInputFailure implements Exception {
  const PdfInputFailure(this.kind);
  final PdfInputError kind;
  bool get canChooseLocal =>
      kind == PdfInputError.unavailable || kind == PdfInputError.denied;

  String get message => switch (kind) {
    PdfInputError.busy => 'Finish choosing the current file first.',
    PdfInputError.unavailable || PdfInputError.denied =>
      'This document is unavailable. Choose a local PDF to continue.',
    PdfInputError.tooMany =>
      'Select fewer PDFs. You can choose up to 8 at a time.',
    PdfInputError.oversized => 'This PDF exceeds the 32 MiB intake limit.',
    PdfInputError.batchOversized => 'The selected PDFs exceed 32 MiB combined.',
    PdfInputError.unsupported =>
      'Choose a supported PDF 1.0–1.7 or 2.0 document.',
    PdfInputError.corrupt => 'This PDF looks incomplete or damaged.',
    PdfInputError.storage =>
      'Could not prepare the PDF. Check available storage.',
  };
}

final class PdfInput {
  const PdfInput({this.channel = const MethodChannel('pixelkit/pdf_input')});

  static const maxBatchItems = 8;
  static const maxBatchBytes = 32 * 1024 * 1024;
  static const _mime = 'application/pdf';
  static final _tokenPattern = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  static final _unsafeName = RegExp(r'[\x00-\x1f\x7f/\\]');
  final MethodChannel channel;

  Future<T> _call<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on PlatformException catch (error) {
      throw PdfInputFailure(switch (error.code) {
        'busy' => PdfInputError.busy,
        'denied' => PdfInputError.denied,
        'tooMany' => PdfInputError.tooMany,
        'oversized' => PdfInputError.oversized,
        'batchOversized' => PdfInputError.batchOversized,
        'unsupported' => PdfInputError.unsupported,
        'corrupt' => PdfInputError.corrupt,
        'storage' => PdfInputError.storage,
        _ => PdfInputError.unavailable,
      });
    } on MissingPluginException {
      throw const PdfInputFailure(PdfInputError.unavailable);
    }
  }

  /// Opens Android's document picker. Cancel returns null, not an error.
  Future<ImportedPdf?> pickPdf({bool localOnly = false}) => _call(() async {
    final result = await channel.invokeMapMethod<String, Object?>('pickPdf', {
      'localOnly': localOnly,
    });
    if (result == null) return null;
    try {
      return _decode(result);
    } on PdfInputFailure {
      await _rollback([result]);
      rethrow;
    }
  });

  /// Returns all PDFs in provider order or none. Cancel returns null.
  /// The caller owns each returned temporary copy and must release it.
  Future<List<ImportedPdf>?> pickPdfs({
    bool localOnly = false,
    int limit = maxBatchItems,
  }) => _call(() async {
    if (limit < 1 || limit > maxBatchItems) {
      throw const PdfInputFailure(PdfInputError.tooMany);
    }
    final result = await channel.invokeListMethod<Object?>('pickPdfs', {
      'localOnly': localOnly,
      'limit': limit,
    });
    if (result == null) return null;
    try {
      if (result.length > limit) {
        throw const PdfInputFailure(PdfInputError.tooMany);
      }
      if (result.isEmpty) {
        throw const PdfInputFailure(PdfInputError.unavailable);
      }
      final copies = <ImportedPdf>[];
      final tokens = <String>{};
      var total = 0;
      for (final item in result) {
        final pdf = _decode(item);
        if (!tokens.add(pdf.token)) {
          throw const PdfInputFailure(PdfInputError.unavailable);
        }
        total += pdf.byteCount;
        if (total > maxBatchBytes) {
          throw const PdfInputFailure(PdfInputError.batchOversized);
        }
        copies.add(pdf);
      }
      return List<ImportedPdf>.unmodifiable(copies);
    } on PdfInputFailure {
      await _rollback(result);
      rethrow;
    }
  });

  ImportedPdf _decode(Object? data) {
    if (data is! Map<Object?, Object?>) {
      throw const PdfInputFailure(PdfInputError.unavailable);
    }
    final token = _ownedToken(data);
    final path = data['path'];
    final name = data['displayName'];
    final size = data['byteCount'];
    if (token == null ||
        path is! String ||
        name is! String ||
        name.length > 90 ||
        name.trim().length <= 4 ||
        !name.toLowerCase().endsWith('.pdf') ||
        _unsafeName.hasMatch(name) ||
        size is! int ||
        size <= 0 ||
        data['mimeType'] != _mime) {
      throw const PdfInputFailure(PdfInputError.unavailable);
    }
    if (size > maxBatchBytes) {
      throw const PdfInputFailure(PdfInputError.oversized);
    }
    return ImportedPdf(
      token: token,
      path: path,
      displayName: name,
      mimeType: _mime,
      byteCount: size,
    );
  }

  String? _ownedToken(Map<Object?, Object?> data) {
    final token = data['token'];
    final path = data['path'];
    return token is String &&
            _tokenPattern.hasMatch(token) &&
            path is String &&
            path.startsWith('/') &&
            path.endsWith('/pixelkit_pdf_input/$token')
        ? token
        : null;
  }

  Future<void> _rollback(List<Object?> invalidReceipt) async {
    final tokens = <String>{};
    for (final item in invalidReceipt.take(maxBatchItems)) {
      if (item is! Map<Object?, Object?>) continue;
      final token = _ownedToken(item);
      if (token == null || !tokens.add(token)) continue;
      try {
        await channel.invokeMethod<void>('release', {'token': token});
      } on PlatformException {
        // Native startup pruning is the fallback for app-private files.
      } on MissingPluginException {
        break;
      }
    }
  }

  Future<void> cancel() => _call(() => channel.invokeMethod<void>('cancel'));

  Future<void> release(ImportedPdf pdf) =>
      _call(() => channel.invokeMethod<void>('release', {'token': pdf.token}));
}
