import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixelkit/core/files/file_export.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('pixelkit/file_export');
  const client = FileExport(channel: channel);
  const id = '01234567-89ab-4def-a123-0123456789ab';
  const stage = StagedExport(token: id, path: '/app/cache/pixelkit_output/$id');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Matcher failure(FileExportError kind) =>
      throwsA(isA<FileExportFailure>().having((e) => e.kind, 'kind', kind));

  test(
    'allocation validates app-owned cache token and canonical path shape',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'allocate');
        return {'token': id, 'path': stage.path};
      });
      final allocation = await client.allocate();
      expect(allocation.token, id);
      expect(allocation.path, stage.path);
    },
  );

  test('native picker receives token, never arbitrary path', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'save');
      expect(call.arguments, {
        'token': id,
        'displayName': 'first.jpg',
        'mimeType': 'image/jpeg',
      });
      return {
        'uri': 'content://downloads/document/new',
        'displayName': 'first (3).jpg',
        'mimeType': 'image/jpeg',
        'byteCount': 267,
      };
    });
    final result = await client.save(
      stage,
      displayName: 'first.jpg',
      mimeType: 'image/jpeg',
    );
    expect(result?.displayName, 'first (3).jpg');
    expect(result?.uri.toString(), 'content://downloads/document/new');
    expect(result?.byteCount, 267);
  });

  test('gallery capability is opt-in and excludes documents', () async {
    final invocations = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      invocations.add(call.method);
      expect(call.arguments, {'mimeType': 'image/png'});
      return true;
    });
    expect(await client.canSaveToGallery(mimeType: 'application/pdf'), isFalse);
    expect(await client.canSaveToGallery(mimeType: 'image/png'), isTrue);
    expect(invocations, ['canSaveToGallery']);
  });

  test('old Android cannot offer Gallery and SAF still works', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'canSaveToGallery') return false;
      if (call.method == 'saveToGallery') {
        throw PlatformException(code: 'unavailable');
      }
      expect(call.method, 'save');
      return null;
    });
    expect(await client.canSaveToGallery(mimeType: 'image/jpeg'), isFalse);
    await expectLater(
      client.saveToGallery(
        stage,
        displayName: 'first.jpg',
        mimeType: 'image/jpeg',
      ),
      failure(FileExportError.unavailable),
    );
    expect(
      await client.save(
        stage,
        displayName: 'first.jpg',
        mimeType: 'image/jpeg',
      ),
      isNull,
    );
  });

  test('gallery returns the actual assigned name and item URI only', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'saveToGallery');
      expect(call.arguments, {
        'token': id,
        'displayName': 'first.jpg',
        'mimeType': 'image/jpeg',
      });
      return {
        'uri': 'content://media/external_primary/images/media/45',
        'displayName': 'first (4).jpg',
        'mimeType': 'image/jpeg',
        'byteCount': 405,
      };
    });
    final output = await client.saveToGallery(
      stage,
      displayName: 'first.jpg',
      mimeType: 'image/jpeg',
    );
    expect(output.displayName, 'first (4).jpg');
    expect(output.byteCount, 405);
    expect(output.uri.path, '/external_primary/images/media/45');
  });

  test('gallery rejects null, other provider, collection and wrong media kind receipts', () async {
    final valid = {
      'displayName': 'first.jpg',
      'mimeType': 'image/jpeg',
      'byteCount': 405,
    };
    for (final uri in [
      null,
      'content://other/external_primary/images/media/45',
      'content://media/external_primary/images/media',
      'content://media/external_primary/video/media/45',
      'content://media/external_primary/images/media/45?external=true',
    ]) {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => uri == null ? null : {...valid, 'uri': uri},
      );
      await expectLater(
        client.saveToGallery(
          stage,
          displayName: 'first.jpg',
          mimeType: 'image/jpeg',
        ),
        failure(FileExportError.verify),
      );
    }
  });

  test(
    'uncertain publication tells user to check gallery before retrying',
    () async {
      messenger.setMockMethodCallHandler(channel, (_) async {
        throw PlatformException(code: 'publication');
      });
      await expectLater(
        client.saveToGallery(
          stage,
          displayName: 'first.jpg',
          mimeType: 'image/jpeg',
        ),
        throwsA(
          isA<FileExportFailure>()
              .having((e) => e.kind, 'kind', FileExportError.publication)
              .having((e) => e.message, 'message', contains('before retrying')),
        ),
      );
    },
  );

  test('cancel returns null and does not delete the staged preview', () async {
    final invoked = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      invoked.add(call.method);
      return null;
    });
    expect(
      await client.save(
        stage,
        displayName: 'first.jpg',
        mimeType: 'image/jpeg',
      ),
      isNull,
    );
    expect(invoked, ['save']);
  });

  test(
    'wrong MIME, nonexistent kind of URI, and zero bytes cannot confirm save',
    () async {
      final valid = {
        'uri': 'content://downloads/document/new',
        'displayName': 'first.jpg',
        'mimeType': 'image/jpeg',
        'byteCount': 267,
      };
      for (final changed in [
        {'mimeType': 'image/png'},
        {'uri': 'file:///first.jpg'},
        {'byteCount': 0},
        {'displayName': '../first.jpg'},
      ]) {
        messenger.setMockMethodCallHandler(
          channel,
          (_) async => {...valid, ...changed},
        );
        await expectLater(
          client.save(stage, displayName: 'first.jpg', mimeType: 'image/jpeg'),
          failure(FileExportError.verify),
        );
      }
    },
  );

  test(
    'unconfirmed partial cleanup is distinct from destination failure',
    () async {
      messenger.setMockMethodCallHandler(channel, (_) async {
        throw PlatformException(code: 'cleanup');
      });
      await expectLater(
        client.save(stage, displayName: 'first.jpg', mimeType: 'image/jpeg'),
        failure(FileExportError.cleanup),
      );
    },
  );

  test(
    'share returns no export receipt and addresses only the stage token',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'share');
        expect(call.arguments, {
          'token': id,
          'displayName': 'first.jpg',
          'mimeType': 'image/jpeg',
        });
        return null;
      });
      await client.share(
        stage,
        displayName: 'first.jpg',
        mimeType: 'image/jpeg',
      );
    },
  );

  test('release addresses only app-owned stage by token', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'release');
      expect(call.arguments, {'token': id});
      return null;
    });
    await client.release(stage);
  });
}
