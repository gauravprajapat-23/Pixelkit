import 'package:flutter/services.dart';

enum TemporaryCacheError { unavailable, busy, invalidReceipt, failed }

final class TemporaryCacheFailure implements Exception {
  const TemporaryCacheFailure(this.kind);

  final TemporaryCacheError kind;

  @override
  String toString() => 'TemporaryCacheFailure(${kind.name})';
}

final class TemporaryCacheResult {
  const TemporaryCacheResult._({
    required this.filesRemoved,
    required this.bytesRemoved,
    required this.failedFiles,
    required this.scanIncomplete,
  });

  final int filesRemoved, bytesRemoved, failedFiles;
  final bool scanIncomplete;

  static const _maxReportedEntries = 4 * 1024;

  factory TemporaryCacheResult._decode(Object? raw) {
    if (raw is! Map<Object?, Object?>) {
      throw const TemporaryCacheFailure(TemporaryCacheError.invalidReceipt);
    }
    final files = raw['filesRemoved'];
    final bytes = raw['bytesRemoved'];
    final failures = raw['failedFiles'];
    final incomplete = raw['scanIncomplete'];
    if (files is! int ||
        bytes is! int ||
        failures is! int ||
        incomplete is! bool ||
        files < 0 ||
        bytes < 0 ||
        failures < 0 ||
        files > _maxReportedEntries ||
        failures > _maxReportedEntries - files ||
        (files == 0 && bytes != 0)) {
      throw const TemporaryCacheFailure(TemporaryCacheError.invalidReceipt);
    }
    return TemporaryCacheResult._(
      filesRemoved: files,
      bytesRemoved: bytes,
      failedFiles: failures,
      scanIncomplete: incomplete,
    );
  }
}

/// No path/token parameters. Native owns the directory allowlist, age check,
/// lifetime fence and deletion receipts.
final class TemporaryCacheService {
  const TemporaryCacheService({
    this.channel = const MethodChannel('pixelkit/temporary_cache'),
  });

  final MethodChannel channel;

  /// Passive capability read; does not enumerate or delete any files.
  Future<bool> available() async {
    try {
      return await channel.invokeMethod<Object?>('available') == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Invoke after an explicit local Settings confirmation, never on launch.
  Future<TemporaryCacheResult> clearExpired() async {
    try {
      return TemporaryCacheResult._decode(
        await channel.invokeMethod<Object?>('clearExpired'),
      );
    } on MissingPluginException {
      throw const TemporaryCacheFailure(TemporaryCacheError.unavailable);
    } on PlatformException catch (error) {
      throw TemporaryCacheFailure(switch (error.code) {
        'unavailable' => TemporaryCacheError.unavailable,
        'busy' => TemporaryCacheError.busy,
        _ => TemporaryCacheError.failed,
      });
    }
  }
}
