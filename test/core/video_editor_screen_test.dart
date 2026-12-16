import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixelkit/features/video/video_editor_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const input = MethodChannel('pixelkit/video_input');
  const edit = MethodChannel('pixelkit/video_edit');
  const export = MethodChannel('pixelkit/file_export');
  const sourceToken = 'a0000000-0000-4000-8000-000000000001';
  const stageToken = 'b0000000-0000-4000-8000-000000000002';
  late List<Map<Object?, Object?>> plans;
  late int shared;
  late int released;
  late int cancelled;
  late bool hevc;
  late Completer<Map<String, Object?>>? pending;

  Map<String, Object?> receipt(
    int duration, {
    int width = 1280,
    int height = 720,
  }) => {
    'token': stageToken,
    'path': '/cache/pixelkit_output/$stageToken',
    'mimeType': 'video/mp4',
    'byteCount': 180000,
    'durationMs': duration,
    'width': width,
    'height': height,
    'hasAudio': true,
  };

  setUp(() {
    plans = [];
    shared = released = cancelled = 0;
    hevc = false;
    pending = null;
    messenger.setMockMethodCallHandler(input, (request) async {
      if (request.method != 'pickVideo') return null;
      return {
        'token': sourceToken,
        'path': '/cache/pixelkit_video_input/$sourceToken',
        'displayName': 'clip.mp4',
        'mimeType': 'video/mp4',
        'byteCount': 300000,
        'durationMs': 5000,
        'width': 1280,
        'height': 720,
        'rotationDegrees': 0,
        'videoMimeType': hevc ? 'video/hevc' : 'video/avc',
        'audioMimeType': 'audio/mp4a-latm',
      };
    });
    messenger.setMockMethodCallHandler(edit, (request) async {
      switch (request.method) {
        case 'edit':
          final args = request.arguments as Map;
          expect(args['sourceToken'], sourceToken);
          expect(args.containsKey('path'), isFalse);
          final plan = Map<Object?, Object?>.from(args['plan'] as Map);
          plans.add(plan);
          if (pending case final held?) return held.future;
          return plan['kind'] == 'trim'
              ? receipt((plan['endMs'] as int) - (plan['startMs'] as int))
              : receipt(5000, width: 854, height: 480);
        case 'cancel':
          cancelled++;
          return null;
        case 'release':
          released++;
          return null;
        default:
          return null;
      }
    });
    messenger.setMockMethodCallHandler(export, (request) async {
      switch (request.method) {
        case 'canSaveToGallery':
          return true;
        case 'save':
          final args = request.arguments as Map;
          expect(args['token'], stageToken);
          expect(args['mimeType'], 'video/mp4');
          return {
            'uri': 'content://files/final-mp4',
            'displayName': args['displayName'],
            'byteCount': 180000,
            'mimeType': 'video/mp4',
          };
        case 'share':
          expect(request.arguments['token'], stageToken);
          shared++;
          return null;
        default:
          return null;
      }
    });
  });
  tearDown(() {
    for (final channel in [input, edit, export]) {
      messenger.setMockMethodCallHandler(channel, null);
    }
  });

  Future<void> launch(WidgetTester tester, VideoTool tool) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: VideoEditorScreen(
          tool: tool,
          preview: (_, output, start, end) => Text(
            output
                ? 'Result playback'
                : 'Selection starts at $start and ends at $end',
          ),
        ),
      ),
    );
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final finder = find.text(label).last;
    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pump();
  }

  testWidgets(
    'trim passes exact range, previews selection and saves verified MP4',
    (tester) async {
      await launch(tester, VideoTool.trim);
      await tap(tester, 'Choose MP4');
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(0), '1.100');
      await tester.enterText(find.byType(TextField).at(1), '3.300');
      await tap(tester, 'Preview selection');
      expect(
        find.text('Selection starts at 1100 and ends at 3300'),
        findsOneWidget,
      );
      await tap(tester, 'Trim MP4');
      await tester.pumpAndSettle();
      expect(plans.single, {'kind': 'trim', 'startMs': 1100, 'endMs': 3300});
      expect(find.text('Result playback'), findsOneWidget);
      expect(find.text('Audio retained'), findsOneWidget);
      await tap(tester, 'Save MP4');
      await tester.pumpAndSettle();
      expect(find.text('Saved as PixelKit-trimmed.mp4'), findsOneWidget);
      await tap(tester, 'Share MP4');
      expect(shared, 1);
    },
  );

  testWidgets('compress validates bitrate and reports actual output size', (
    tester,
  ) async {
    await launch(tester, VideoTool.compress);
    await tap(tester, 'Choose MP4');
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<int>));
    await tester.pumpAndSettle();
    await tap(tester, '480 px');
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '99999');
    await tap(tester, 'Compress MP4');
    expect(find.textContaining('Choose a bitrate'), findsOneWidget);
    expect(plans, isEmpty);
    await tester.enterText(find.byType(TextField), '1250');
    await tap(tester, 'Compress MP4');
    await tester.pumpAndSettle();
    expect(plans.single, {
      'kind': 'compress',
      'maxDisplayedHeight': 480,
      'videoBitrateBitsPerSecond': 1250000,
    });
    expect(find.textContaining('854 × 480'), findsOneWidget);
  });

  testWidgets('cancelled native edit cannot publish a late verified receipt', (
    tester,
  ) async {
    pending = Completer();
    await launch(tester, VideoTool.trim);
    await tap(tester, 'Choose MP4');
    await tester.pumpAndSettle();
    await tap(tester, 'Trim MP4');
    expect(plans, hasLength(1));
    await tap(tester, 'Cancel edit');
    expect(cancelled, 1);
    expect(find.text('Cancelling video edit…'), findsOneWidget);
    pending!.complete(receipt(5000));
    await tester.pumpAndSettle();
    expect(find.text('Save MP4'), findsNothing);
    expect(released, 1);
  });
}
