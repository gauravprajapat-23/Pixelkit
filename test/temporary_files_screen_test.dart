import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixelkit/features/settings/temporary_files_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('pixelkit/temporary_cache');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  testWidgets(
    'requires confirmation and reports removed files and incomplete scans exactly',
    (tester) async {
      final invoked = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        invoked.add(call.method);
        expect(call.arguments, isNull);
        if (call.method == 'available') return true;
        if (call.method == 'clearExpired') {
          return {
            'filesRemoved': 2,
            'bytesRemoved': 512,
            'failedFiles': 1,
            'scanIncomplete': true,
          };
        }
        throw PlatformException(code: 'unexpected');
      });
      await tester.pumpWidget(const MaterialApp(home: TemporaryFilesScreen()));
      await tester.pumpAndSettle();
      expect(invoked, ['available']);
      await tester.tap(find.text('Clear expired files'));
      await tester.pumpAndSettle();
      expect(find.text('Clear expired temporary files?'), findsOneWidget);
      expect(invoked, ['available']);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(invoked, ['available']);
      await tester.tap(find.text('Clear expired files'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Clear expired files'),
        ),
      );
      await tester.pumpAndSettle();
      expect(invoked, ['available', 'clearExpired']);
      expect(
        find.text('Removed 2 expired temporary files (512 bytes).'),
        findsOneWidget,
      );
      expect(
        find.text('1 expired temporary file could not be removed.'),
        findsOneWidget,
      );
      expect(
        find.text(
          'The check was incomplete. Not all eligible files could be checked.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('unavailable cleanup has no destructive button', (tester) async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'available');
      return false;
    });
    await tester.pumpWidget(const MaterialApp(home: TemporaryFilesScreen()));
    await tester.pumpAndSettle();
    expect(
      find.text('Temporary file cleanup is not available in this build.'),
      findsOneWidget,
    );
    expect(find.text('Clear expired files'), findsNothing);
  });

  testWidgets('malformed cleanup response never shows a successful removal', (
    tester,
  ) async {
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => call.method == 'available' ? true : {'filesRemoved': 4},
    );
    await tester.pumpWidget(const MaterialApp(home: TemporaryFilesScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear expired files'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Clear expired files'),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Could not confirm the cleanup result. Check again if needed.'),
      findsOneWidget,
    );
    expect(find.textContaining('Removed '), findsNothing);
  });
}
