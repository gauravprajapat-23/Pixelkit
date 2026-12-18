import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixelkit/app/pixelkit_theme.dart';
import 'package:pixelkit/features/catalog/tool_catalog.dart';

const _compress = CatalogTool(
  id: 'PK-T01',
  label: 'Image Compressor',
  category: CatalogCategory.photo,
  aliases: ['reduce file size', 'compress JPG'],
);
const _pdf = CatalogTool(
  id: 'PK-T09',
  label: 'Images to PDF',
  category: CatalogCategory.pdf,
  aliases: ['combine photos into a document'],
);
const _ocr = CatalogTool(
  id: 'PK-T14',
  label: 'Text from Image',
  category: CatalogCategory.photo,
  aliases: ['OCR', 'extract text', 'optical character recognition'],
);

class _Favorites implements CatalogFavorites {
  _Favorites([this.ids = const {}]);

  Set<String> ids;
  Completer<Set<String>>? pendingRead;
  Completer<void>? pendingWrite;
  bool readFails = false;
  bool writeFails = false;
  int writes = 0;

  @override
  Future<Set<String>> read() async {
    if (readFails) throw StateError('private details must not be shown');
    return pendingRead == null ? ids : await pendingRead!.future;
  }

  @override
  Future<void> write(Set<String> next) async {
    writes++;
    if (writeFails) throw StateError('private details must not be shown');
    await pendingWrite?.future;
    ids = {...next};
  }
}

Widget _host(
  _Favorites favorites, {
  List<CatalogTool> tools = const [_compress, _pdf, _ocr],
  ValueChanged<CatalogTool>? onOpen,
  double textScale = 1,
  Brightness brightness = Brightness.light,
  bool embedded = false,
}) {
  final catalog = ToolCatalog(
    tools: tools,
    favorites: favorites,
    onOpen: onOpen ?? (_) {},
    scrollable: !embedded,
  );
  return MaterialApp(
    theme: pixelKitTheme(brightness),
    home: Scaffold(
      body: MediaQuery(
        data: MediaQueryData.fromView(
          WidgetsBinding.instance.platformDispatcher.views.first,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: embedded ? SingleChildScrollView(child: catalog) : catalog,
      ),
    ),
  );
}

Finder _category(String label) => find.widgetWithText(ChoiceChip, label);

void main() {
  testWidgets('only supplied tools and present categories are rendered', (
    tester,
  ) async {
    CatalogTool? opened;
    await tester.pumpWidget(
      _host(_Favorites(), onOpen: (tool) => opened = tool),
    );
    await tester.pumpAndSettle();
    expect(find.text('Image Compressor'), findsOneWidget);
    expect(find.text('Images to PDF'), findsOneWidget);
    expect(_category('Photo'), findsOneWidget);
    expect(_category('PDF'), findsOneWidget);
    for (final hidden in ['AI', 'Audio', 'Video', 'Creator']) {
      expect(_category(hidden), findsNothing);
    }
    await tester.tap(find.text('Images to PDF'));
    expect(opened, same(_pdf));
  });

  testWidgets('no-tools build shows a distinct empty state with no links', (
    tester,
  ) async {
    await tester.pumpWidget(_host(_Favorites({'PK-UNRELEASED'}), tools: []));
    await tester.pumpAndSettle();
    expect(find.text('No tools released in this build'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('PK-UNRELEASED'), findsNothing);
  });

  testWidgets(
    'search uses case-insensitive aliases and category with filtering',
    (tester) async {
      await tester.pumpWidget(_host(_Favorites()));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '  oCr   PHOTO  ');
      await tester.pump();
      expect(find.text('Text from Image'), findsOneWidget);
      expect(find.text('Image Compressor'), findsNothing);
      await tester.tap(_category('PDF'));
      await tester.pump();
      expect(find.text('No matching tools'), findsOneWidget);
      expect(find.text('No favorites yet'), findsNothing);
      await tester.tap(find.text('Clear filters'));
      await tester.pump();
      expect(find.text('Images to PDF'), findsOneWidget);
      expect(find.text('Image Compressor'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'reduce-FILE size');
      await tester.pump();
      expect(find.text('Image Compressor'), findsOneWidget);
      expect(find.text('Images to PDF'), findsNothing);
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pump();
      expect(find.text('Images to PDF'), findsOneWidget);
    },
  );

  testWidgets(
    'favorite save survives remount, filters results and can be removed',
    (tester) async {
      final repo = _Favorites({'PK-UNRELEASED'});
      await tester.pumpWidget(_host(repo));
      await tester.pumpAndSettle();
      await tester.tap(_category('Favorites'));
      await tester.pump();
      expect(find.text('No favorites yet'), findsOneWidget);
      expect(find.text('No matching tools'), findsNothing);
      await tester.tap(find.text('Show all tools'));
      await tester.pump();
      final add = find.byTooltip('Add Image Compressor to favorites');
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(repo.ids, {'PK-UNRELEASED', _compress.id});
      expect(repo.writes, 1);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(_host(repo));
      await tester.pumpAndSettle();
      await tester.tap(_category('Favorites'));
      await tester.pump();
      expect(find.text('Image Compressor'), findsOneWidget);
      expect(find.text('Images to PDF'), findsNothing);
      expect(find.text('PK-UNRELEASED'), findsNothing);
      await tester.tap(
        find.byTooltip('Remove Image Compressor from favorites'),
      );
      await tester.pumpAndSettle();
      expect(find.text('No favorites yet'), findsOneWidget);
      expect(repo.ids, {'PK-UNRELEASED'});
    },
  );

  testWidgets('cannot race writes and normal tool access stays available', (
    tester,
  ) async {
    final pendingWrite = Completer<void>();
    final repo = _Favorites()..pendingWrite = pendingWrite;
    final opens = <CatalogTool>[];
    await tester.pumpWidget(_host(repo, onOpen: opens.add));
    await tester.pumpAndSettle();
    final add = find.byTooltip('Add Image Compressor to favorites');
    await tester.tap(add);
    await tester.pump();
    expect(repo.writes, 1);
    final iconButton = find.byWidgetPredicate(
      (widget) =>
          widget is IconButton &&
          widget.tooltip == 'Add Image Compressor to favorites',
    );
    expect(tester.widget<IconButton>(iconButton).onPressed, isNull);
    expect(
      find.byTooltip('Remove Image Compressor from favorites'),
      findsNothing,
    );
    await tester.tap(find.text('Image Compressor'));
    expect(opens, [_compress]);
    pendingWrite.complete();
    await tester.pumpAndSettle();
    expect(
      find.byTooltip('Remove Image Compressor from favorites'),
      findsOneWidget,
    );
    expect(repo.ids, {_compress.id});
  });

  testWidgets(
    'favorites read/write failure is recoverable without false success',
    (tester) async {
      final repo = _Favorites()..readFails = true;
      final opens = <CatalogTool>[];
      await tester.pumpWidget(_host(repo, onOpen: opens.add));
      await tester.pumpAndSettle();
      expect(find.text('Favorites could not load'), findsOneWidget);
      expect(find.textContaining('private details'), findsNothing);
      await tester.tap(find.text('Image Compressor'));
      expect(opens, [_compress]);
      repo.readFails = false;
      await tester.tap(find.text('Retry favorites'));
      await tester.pumpAndSettle();
      expect(find.text('Favorites could not load'), findsNothing);
      final add = find.byTooltip('Add Image Compressor to favorites');
      repo.writeFails = true;
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(find.textContaining('Could not save favorites'), findsOneWidget);
      expect(add, findsOneWidget);
      expect(repo.ids, isEmpty);
      repo.writeFails = false;
      await tester.tap(add);
      await tester.pumpAndSettle();
      expect(find.textContaining('Could not save favorites'), findsNothing);
      expect(repo.ids, {_compress.id});
    },
  );

  testWidgets('replaced favorites store ignores the old pending read', (
    tester,
  ) async {
    final lateRead = Completer<Set<String>>();
    final old = _Favorites()..pendingRead = lateRead;
    final next = _Favorites({_pdf.id});
    await tester.pumpWidget(_host(old));
    await tester.pump();
    await tester.tap(_category('Favorites'));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.pumpWidget(_host(next));
    await tester.pumpAndSettle();
    expect(find.text('Images to PDF'), findsOneWidget);
    lateRead.complete({_compress.id});
    await tester.pumpAndSettle();
    expect(find.text('Images to PDF'), findsOneWidget);
    expect(find.text('Image Compressor'), findsNothing);
  });

  testWidgets('320 dp and 2x text in dark mode keep controls accessible', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      _host(
        _Favorites(),
        textScale: 2,
        brightness: Brightness.dark,
        embedded: true,
      ),
    );
    await tester.pumpAndSettle();
    final add = find.byTooltip('Add Image Compressor to favorites');
    await tester.ensureVisible(add);
    expect(tester.getSize(add).width, greaterThanOrEqualTo(48));
    expect(tester.getSize(add).height, greaterThanOrEqualTo(48));
    expect(tester.getSize(_category('All')).height, greaterThanOrEqualTo(48));
    expect(tester.takeException(), isNull);
  });
}
