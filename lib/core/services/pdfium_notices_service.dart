import 'dart:convert';

import 'package:flutter/services.dart';

final class PdfiumNoticesFailure implements Exception {
  const PdfiumNoticesFailure();
}

/// The Android bridge reads only checksummed notices from the opted-in bundle.
/// This port never accepts asset paths, URLs, or names derived from user PDFs.
final class PdfiumNoticesService {
  const PdfiumNoticesService({
    this.channel = const MethodChannel('pixelkit/pdfium_notices'),
  });

  final MethodChannel channel;
  static const _count = 22;
  static const _maxBytes = 32 * 1024;
  static final _safeName = RegExp(
    r'^(?:LICENSE|[A-Za-z0-9][A-Za-z0-9_-]{0,34}\.(?:txt|ijg|md))$',
  );

  static bool _validName(String value) {
    if (value.length > 48) return false;
    return _safeName.firstMatch(value)?.end == value.length;
  }

  Future<bool> available() async {
    try {
      final response = await channel.invokeMethod<Object?>('available');
      return response is bool && response;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<List<String>> notices() async {
    final response = await _request('list');
    if (response is! List ||
        response.length != _count ||
        response.first != 'LICENSE') {
      throw const PdfiumNoticesFailure();
    }
    final names = <String>{};
    for (final name in response) {
      if (name is! String || !_validName(name) || !names.add(name)) {
        throw const PdfiumNoticesFailure();
      }
    }
    return List<String>.unmodifiable(names);
  }

  Future<String> notice(String name) async {
    if (!_validName(name)) throw const PdfiumNoticesFailure();
    final response = await _request('read', <String, Object?>{'name': name});
    if (response is! String ||
        response.isEmpty ||
        response.length > _maxBytes ||
        utf8.encode(response).length > _maxBytes) {
      throw const PdfiumNoticesFailure();
    }
    return response;
  }

  Future<Object?> _request(String method, [Object? args]) async {
    try {
      return await channel.invokeMethod<Object?>(method, args);
    } on MissingPluginException {
      throw const PdfiumNoticesFailure();
    } on PlatformException {
      throw const PdfiumNoticesFailure();
    }
  }
}
