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
