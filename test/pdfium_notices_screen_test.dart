import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pixelkit/features/settings/pdfium_notices_screen.dart';

void main() {
  const channel = MethodChannel('pixelkit/pdfium_notices');
  final names = ['LICENSE', for (var i = 0; i < 21; i++) 'notice$i.txt'];

  testWidgets('lists notices and reads only the selected verbatim license', (
    tester,
  ) async {
    final calls = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'list') return names;
      expect(call.arguments, {'name': 'LICENSE'});
      return 'Copyright line\n  preserve indent\n';
    });
    await tester.pumpWidget(const MaterialApp(home: PdfiumNoticesScreen()));
    await tester.pumpAndSettle();
    expect(find.text('PDFium native notices'), findsOneWidget);
    expect(calls, ['list']);
    await tester.tap(find.text('LICENSE'));
    await tester.pumpAndSettle();
    expect(calls, ['list', 'read']);
    final notice = tester.widget<SelectableText>(find.byType(SelectableText));
    expect(notice.data, 'Copyright line\n  preserve indent\n');
  });

  testWidgets(
    'shows a recoverable unavailability and scrolls the whole inventory',
    (tester) async {
      var calls = 0;
      final messenger = tester.binding.defaultBinaryMessenger;
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      messenger.setMockMethodCallHandler(channel, (_) async {
        if (++calls == 1) throw PlatformException(code: 'unavailable');
        return names;
      });
      await tester.pumpWidget(const MaterialApp(home: PdfiumNoticesScreen()));
      await tester.pumpAndSettle();
      expect(
        find.text('The bundled notice could not be read.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('notice20.txt'), 300);
      expect(find.text('notice20.txt'), findsOneWidget);
      expect(calls, 2);
    },
  );

  testWidgets('retries a missing detail without reloading the list', (
    tester,
  ) async {
    final calls = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'list') return names;
      if (calls.length == 2) throw PlatformException(code: 'unavailable');
      return 'Original license text';
    });
    await tester.pumpWidget(const MaterialApp(home: PdfiumNoticesScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('LICENSE'));
    await tester.pumpAndSettle();
    expect(find.text('The bundled notice could not be read.'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Original license text'), findsOneWidget);
    expect(calls, ['list', 'read', 'read']);
  });
}
