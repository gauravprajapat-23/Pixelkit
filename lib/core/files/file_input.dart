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
      'This image exceeds the supported size of 32 MB or 24 megapixels.',
    FileInputError.unsupported =>
      'Choose a JPEG, PNG or WebP image with the correct file extension.',
    FileInputError.corrupt => 'This image could not be read.',
    FileInputError.storage => 'PixelKit could not prepare the file. Check the available device storage.',
  };
}

final class FileInput {
  const FileInput({
    MethodChannel channel = const MethodChannel('pixelkit/file_input'),
  }) : _channel = channel;

  final MethodChannel _channel;

  /// Opens Android's system selector. Cancellation returns null.
  ///
  /// When [localOnly] is true, request a local-only document provider.
  Future<ImportedImage?> pickImage({bool localOnly = false}) async {
    try {
      final result = await _channel.invokeMapMethod<String, Object?>(
        'pickImage',
        {'localOnly': localOnly},
      );
      return result == null ? null : ImportedImage._fromMap(result);
    } on PlatformException catch (error) {
      throw FileInputFailure(switch (error.code) {
        'busy' => FileInputError.busy,
        'denied' => FileInputError.denied,
        'oversized' => FileInputError.oversized,
        'unsupported' => FileInputError.unsupported,
        'corrupt' => FileInputError.corrupt,
        'storage' => FileInputError.storage,
        _ => FileInputError.unavailable,
      });
    } on MissingPluginException {
      throw const FileInputFailure(FileInputError.unavailable);
    }
  }

  /// Cancel an in-flight import. Android owns the system selector itself.
  Future<void> cancel() => _channel.invokeMethod<void>('cancel');

  /// Release only this app's imported copy.
  Future<void> release(ImportedImage image) =>
      _channel.invokeMethod<void>('release', {'token': image.token});
}
