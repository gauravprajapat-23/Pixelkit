import 'package:flutter/services.dart';

/// A temporary, app-private copy of a user-selected image. Release it when the
/// editor no longer needs the file. The original is never modified.
final class ImportedImage {
  const ImportedImage({
    required this.token,
    required this.path,
    required this.displayName,
    required this.mimeType,
    required this.byteCount,
    required this.width,
    required this.height,
  });

  final String token;
  final String path;
  final String displayName;
  final String mimeType;
  final int byteCount;
  final int width;
  final int height;

  factory ImportedImage._fromMap(Map<String, Object?> values) {
    final token = values['token'];
    final path = values['path'];
    final name = values['displayName'];
    final mime = values['mimeType'];
    final bytes = values['byteCount'];
    final width = values['width'];
    final height = values['height'];
    if (token is! String ||
        path is! String ||
        name is! String ||
        mime is! String ||
        bytes is! int ||
        width is! int ||
        height is! int ||
        bytes < 1 ||
        width < 1 ||
        height < 1) {
      throw const FileInputFailure(FileInputError.unavailable);
    }
    return ImportedImage(
      token: token,
      path: path,
      displayName: name,
      mimeType: mime,
      byteCount: bytes,
      width: width,
      height: height,
    );
  }
}

enum FileInputError {
  busy,
  unavailable,
  denied,
  oversized,
  unsupported,
  corrupt,
  storage,
  tooMany,
  batchOversized,
}

final class FileInputFailure implements Exception {
  const FileInputFailure(this.kind);
  final FileInputError kind;

  bool get canChooseLocal =>
      kind == FileInputError.unavailable || kind == FileInputError.denied;

  String get message => switch (kind) {
    FileInputError.busy => 'Finish choosing the current file first.',
    FileInputError.unavailable || FileInputError.denied =>
      'This file is unavailable. Choose a local file to continue.',
    FileInputError.oversized =>
      'This image exceeds the supported size of 32 MiB or 24 megapixels.',
    FileInputError.tooMany =>
      'Select fewer images. You can choose up to 8 at a time.',
    FileInputError.batchOversized => 'These images exceed the 64 MiB combined limit. Choose fewer or smaller images.',
    FileInputError.unsupported =>
      'Choose a JPEG, PNG or WebP image with the correct file extension.',
    FileInputError.corrupt => 'This image could not be read.',
    FileInputError.storage => 'PixelKit could not prepare the file. Check the available device storage.',
  };
}

final class FileInput {
  const FileInput({this.channel = const MethodChannel('pixelkit/file_input')});

  final MethodChannel channel;

  static const maxBatchItems = 8;
  static const maxBatchBytes = 64 * 1024 * 1024;
  static final _token = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  Future<T> _pick<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on PlatformException catch (error) {
      throw FileInputFailure(switch (error.code) {
        'busy' => FileInputError.busy,
        'denied' => FileInputError.denied,
        'oversized' => FileInputError.oversized,
        'unsupported' => FileInputError.unsupported,
        'corrupt' => FileInputError.corrupt,
        'storage' => FileInputError.storage,
        'tooMany' => FileInputError.tooMany,
        'batchOversized' => FileInputError.batchOversized,
        _ => FileInputError.unavailable,
      });
    } on MissingPluginException {
      throw const FileInputFailure(FileInputError.unavailable);
    }
  }

  /// Opens Android's system selector. Cancellation returns null.
  ///
  /// When [localOnly] is true, request a local-only document provider.
  Future<ImportedImage?> pickImage({bool localOnly = false}) => _pick(() async {
    final result = await channel.invokeMapMethod<String, Object?>('pickImage', {
      'localOnly': localOnly,
    });
    return result == null ? null : ImportedImage._fromMap(result);
  });

  /// Imports a whole selection or none. Preserves order returned by Android.
  /// Cancellation returns null; release each imported image when no longer used.
  Future<List<ImportedImage>?> pickImages({
    bool localOnly = false,
    int limit = maxBatchItems,
  }) => _pick(() async {
    if (limit < 1 || limit > maxBatchItems) {
      throw const FileInputFailure(FileInputError.tooMany);
    }
    final items = await channel.invokeListMethod<Object?>('pickImages', {
      'localOnly': localOnly,
      'limit': limit,
    });
    if (items == null) return null;
    try {
      if (items.length > limit) {
        throw const FileInputFailure(FileInputError.tooMany);
      }
      if (items.isEmpty) {
        throw const FileInputFailure(FileInputError.unavailable);
      }
      var bytes = 0;
      final seen = <String>{};
      return List<ImportedImage>.unmodifiable(
        items.map((item) {
          if (item is! Map<Object?, Object?> ||
              item.keys.any((key) => key is! String)) {
            throw const FileInputFailure(FileInputError.unavailable);
          }
          final image = ImportedImage._fromMap(Map<String, Object?>.from(item));
          if (!_token.hasMatch(image.token) ||
              !seen.add(image.token) ||
              !image.path.startsWith('/') ||
              !image.path.endsWith('/pixelkit_input/${image.token}') ||
              !const {
                'image/jpeg',
                'image/png',
                'image/webp',
              }.contains(image.mimeType) ||
              image.displayName.trim().isEmpty) {
            throw const FileInputFailure(FileInputError.unavailable);
          }
          if (image.byteCount > 32 * 1024 * 1024 ||
              image.width > 16384 ||
              image.height > 16384 ||
              image.width * image.height > 24000000) {
            throw const FileInputFailure(FileInputError.oversized);
          }
          bytes += image.byteCount;
          if (bytes > maxBatchBytes) {
            throw const FileInputFailure(FileInputError.batchOversized);
          }
          return image;
        }),
      );
    } on FileInputFailure {
      // Contract mismatch must not expose a partial selection and should not
      // leave valid app-owned copies behind. Native validates every UUID again.
      final ownedTokens = <String>{};
      for (final item in items.take(maxBatchItems)) {
        if (item is! Map<Object?, Object?>) continue;
        final token = item['token'];
        final path = item['path'];
        if (token is String &&
            _token.hasMatch(token) &&
            path is String &&
            path.startsWith('/') &&
            path.endsWith('/pixelkit_input/$token')) {
          ownedTokens.add(token);
        }
      }
      for (final token in ownedTokens) {
        try {
          await channel.invokeMethod<void>('release', {'token': token});
        } on PlatformException {
          // Native startup pruning is the fallback.
        } on MissingPluginException {
          break;
        }
      }
      rethrow;
    }
  });

  /// Cancel an in-flight import. Android owns the system selector itself.
  Future<void> cancel() => channel.invokeMethod<void>('cancel');

  /// Release only this app's imported copy.
  Future<void> release(ImportedImage image) =>
      channel.invokeMethod<void>('release', {'token': image.token});
}
