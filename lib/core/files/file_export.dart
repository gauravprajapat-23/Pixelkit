import 'package:flutter/services.dart';

/// App-owned cache output; not an exported copy or a user file.
final class StagedExport {
  const StagedExport({required this.token, required this.path});
  final String token, path;
}

/// Confirmed provider copy; safe to add to history after Save or Gallery.
final class ExportDestination {
  const ExportDestination({
    required this.uri,
    required this.displayName,
    required this.mimeType,
    required this.byteCount,
  });

  final Uri uri;
  final String displayName, mimeType;
  final int byteCount;
}

enum FileExportError {
  unavailable,
  stage,
  storage,
  busy,
  name,
  write,
  verify,
  cleanup,
  publication,
}

final class FileExportFailure implements Exception {
  const FileExportFailure(this.kind);
  final FileExportError kind;
  String get message => switch (kind) {
    FileExportError.unavailable =>
      'This destination is unavailable. Choose another location.',
    FileExportError.stage =>
      'This preview is not ready to save. Process the file again.',
    FileExportError.storage => 'There is a problem with temporary storage.',
    FileExportError.busy => 'Wait for the current save to finish.',
    FileExportError.name => 'Choose a file name with the correct extension.',
    FileExportError.write || FileExportError.verify =>
      'Could not verify the saved copy. Try again or choose another location.',
    FileExportError.cleanup =>
      'The save failed. An incomplete copy may remain at that location.',
    FileExportError.publication =>
      'Could not confirm the gallery save. Check your gallery before retrying.',
  };
}

final class FileExport {
  const FileExport({
    this.channel = const MethodChannel('pixelkit/file_export'),
  });

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );
  static final _unsafeName = RegExp(r'[\x00-\x1f\x7f/\\]');
  final MethodChannel channel;

  Future<T> _invoke<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on PlatformException catch (error) {
      throw FileExportFailure(switch (error.code) {
        'stage' => FileExportError.stage,
        'storage' => FileExportError.storage,
        'busy' => FileExportError.busy,
        'name' => FileExportError.name,
        'write' => FileExportError.write,
        'verify' => FileExportError.verify,
        'cleanup' => FileExportError.cleanup,
        'publication' => FileExportError.publication,
        _ => FileExportError.unavailable,
      });
    } on MissingPluginException {
      throw const FileExportFailure(FileExportError.unavailable);
    }
  }

  Future<StagedExport> allocate() => _invoke(() async {
    final map = await channel.invokeMapMethod<String, Object?>('allocate');
    final token = map?['token'];
    final path = map?['path'];
    if (token is! String ||
        !_uuid.hasMatch(token) ||
        path is! String ||
        !path.startsWith('/') ||
        !path.endsWith('/pixelkit_output/$token')) {
      throw const FileExportFailure(FileExportError.stage);
    }
    return StagedExport(token: token, path: path);
  });

  /// Cancellation in the system picker returns null, never a Saved result.
  /// Only verified bytes at the actual destination can be returned.
  Future<ExportDestination?> save(
    StagedExport stage, {
    required String displayName,
    required String mimeType,
  }) => _invoke(() async {
    final map = await channel.invokeMapMethod<String, Object?>('save', {
      'token': stage.token,
      'displayName': displayName,
      'mimeType': mimeType,
    });
    return map == null ? null : _destination(map, mimeType);
  });

  /// True for supported media on Android 10+ using the app-owned gallery path.
  /// A true result is capability only, not a promise of storage availability.
  Future<bool> canSaveToGallery({required String mimeType}) async {
    if (!const {
      'image/jpeg',
      'image/png',
      'image/webp',
      'video/mp4',
    }.contains(mimeType)) {
      return false;
    }
    try {
      return await channel.invokeMethod<bool>('canSaveToGallery', {
            'mimeType': mimeType,
          }) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// Writes to Pictures/PixelKit or Movies/PixelKit. No chooser is opened.
  /// Return only after the copy is verified and visible in the system gallery.
  Future<ExportDestination> saveToGallery(
    StagedExport stage, {
    required String displayName,
    required String mimeType,
  }) => _invoke(() async {
    final map = await channel.invokeMapMethod<String, Object?>(
      'saveToGallery',
      {'token': stage.token, 'displayName': displayName, 'mimeType': mimeType},
    );
    if (map == null) throw const FileExportFailure(FileExportError.verify);
    final result = _destination(map, mimeType);
    final path = result.uri.pathSegments;
    final collection = mimeType == 'video/mp4' ? 'video' : 'images';
    if (result.uri.authority != 'media' ||
        path.length != 4 ||
        path[0] != 'external_primary' ||
        path[1] != collection ||
        path[2] != 'media' ||
        (int.tryParse(path[3]) ?? 0) <= 0 ||
        result.uri.hasQuery ||
        result.uri.hasFragment) {
      throw const FileExportFailure(FileExportError.verify);
    }
    return result;
  });

  ExportDestination _destination(Map<String, Object?> map, String mimeType) {
    final rawUri = map['uri'];
    final uri = rawUri is String ? Uri.tryParse(rawUri) : null;
    final name = map['displayName'];
    final size = map['byteCount'];
    if (uri == null ||
        uri.scheme != 'content' ||
        uri.host.isEmpty ||
        name is! String ||
        name.trim().isEmpty ||
        name.length > 255 ||
        _unsafeName.hasMatch(name) ||
        size is! int ||
        size <= 0 ||
        size > 64 * 1024 * 1024 ||
        map['mimeType'] != mimeType) {
      throw const FileExportFailure(FileExportError.verify);
    }
    return ExportDestination(
      uri: uri,
      displayName: name,
      mimeType: mimeType,
      byteCount: size,
    );
  }

  /// Opens the platform chooser for a temporary read-only copy.
  /// Completion is not a delivery or export receipt.
  Future<void> share(
    StagedExport stage, {
    required String displayName,
    required String mimeType,
  }) => _invoke(
    () => channel.invokeMethod<void>('share', {
      'token': stage.token,
      'displayName': displayName,
      'mimeType': mimeType,
    }),
  );

  Future<void> release(StagedExport stage) => _invoke(
    () => channel.invokeMethod<void>('release', {'token': stage.token}),
  );
}
