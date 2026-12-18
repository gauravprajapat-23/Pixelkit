import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pixelkit/app/pixelkit_theme.dart';
import 'package:pixelkit/features/catalog/home_tools_panel.dart';
import 'package:pixelkit/features/catalog/tool_catalog.dart';

const _compressor = CatalogTool(
  id: 'image-compressor',
  label: 'Image Compressor',
  category: CatalogCategory.photo,
);
const _resizer = CatalogTool(
  id: 'image-resizer',
  label: 'Image Resizer',
  category: CatalogCategory.photo,
);
const _converter = CatalogTool(
  id: 'image-converter',
  label: 'Image Converter',
  category: CatalogCategory.photo,
);

class _MemoryRecents implements CatalogRecents {
  _MemoryRecents([this.ids = const []]);
  List<String> ids;
  Completer<List<String>>? pending;
  bool failRead = false;
  int writes = 0;

  @override
  Future<List<String>> read() async {
    if (failRead) throw StateError('private preference error');
    return pending == null ? ids : await pending!.future;
  }

  @override
  Future<void> record(String id) async {
    writes++;
    ids = [id, ...ids.where((previous) => previous != id)];
  }
}

class _MemoryFavorites implements CatalogFavorites {
  _MemoryFavorites([this.ids = const {}]);
  Set<String> ids;
  Completer<Set<String>>? pending;
  bool failRead = false;

  @override
  Future<Set<String>> read() async {
    if (failRead) throw StateError('private preference error');
    return pending == null ? ids : await pending!.future;
  }

  @override
  Future<void> write(Set<String> next) async => ids = {...next};
}

Widget _home({
  required CatalogRecents recents,
  required CatalogFavorites favorites,
  List<CatalogTool> tools = const [_compressor, _resizer, _converter],
  Future<void> Function(CatalogTool)? open,
  VoidCallback? browse,
  double textScale = 1,
}) => MaterialApp(
  theme: pixelKitTheme(Brightness.dark),
  home: Scaffold(
    body: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: HomeToolsPanel(
            tools: tools,
            recents: recents,
            favorites: favorites,
            onBrowseTools: browse,
            onOpen: open ?? (_) async {},
          ),
        ),
      ),
    ),
  ),
);

void main() {
  test(
    'recents validates stable IDs, bounds data, deduplicates and reorders',
    () async {
      var persisted = [
        'content://private/source',
        'used',
        'used',
        'bad\n',
        for (var index = 0; index < 12; index++) 'tool-$index',
      ];
      final recents = BoundedCatalogRecents(
        readIds: () async => persisted,
        writeIds: (ids) async => persisted = ids,
      );
      expect(await recents.read(), [
        'used',
        for (var i = 0; i < 7; i++) 'tool-$i',
      ]);
      await expectLater(
        recents.record('/private/file.jpg'),
        throwsArgumentError,
      );
      await recents.record('tool-3');
      expect(persisted, [
        'tool-3',
        'used',
        'tool-0',
        'tool-1',
        'tool-2',
        'tool-4',
        'tool-5',
        'tool-6',
      ]);
    },
  );

  test('overlapping writes and reads serialize without lost order', () async {
    var persisted = <String>[];
    final writeStarted = Completer<void>();
    final unblock = Completer<void>();
    final recents = BoundedCatalogRecents(
      readIds: () async => persisted,
      writeIds: (ids) async {
        if (!writeStarted.isCompleted) {
          writeStarted.complete();
          await unblock.future;
        }
        persisted = ids;
      },
    );
    final first = recents.record('tool-a');
    await writeStarted.future;
    final second = recents.record('tool-b');
    final visible = recents.read();
    expect(persisted, isEmpty);
    unblock.complete();
    await Future.wait([first, second]);
    expect(await visible, ['tool-b', 'tool-a']);
  });

  test('failed preferences do not poison later operations', () async {
    var persisted = <String>[];
    var failWrite = true;
    final recents = BoundedCatalogRecents(
      readIds: () async => persisted,
      writeIds: (ids) async {
        if (failWrite) throw StateError('storage unavailable');
        persisted = ids;
      },
    );
    await expectLater(recents.record('not-saved'), throwsStateError);
    failWrite = false;
    await recents.record('saved');
    expect(await recents.read(), ['saved']);
  });

  testWidgets('empty Home panel renders nothing and quick tools are bounded', (
    tester,
  ) async {
    final recents = _MemoryRecents(['unreleased']);
    final favorites = _MemoryFavorites({'unreleased'});
    await tester.pumpWidget(
      _home(recents: recents, favorites: favorites, tools: []),
    );
    await tester.pumpAndSettle();
    expect(find.text('Quick tools'), findsNothing);
    expect(find.text('All tools'), findsNothing);
    var browseCount = 0;
    await tester.pumpWidget(
      _home(
        recents: recents,
        favorites: favorites,
        browse: () => browseCount++,
        tools: [
          for (var i = 0; i < 6; i++)
            CatalogTool(
              id: 'tool-$i',
              label: 'Open tool $i',
              category: CatalogCategory.photo,
            ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Quick tools'), findsOneWidget);
    expect(find.text('Open tool 0'), findsOneWidget);
    expect(find.text('Open tool 3'), findsOneWidget);
    expect(find.text('Open tool 4'), findsNothing);
    expect(find.text('unreleased'), findsNothing);
    await tester.tap(find.text('All tools'));
    expect(browseCount, 1);
  });

  testWidgets(
    'favorites win and released recent order is preserved on fallback',
    (tester) async {
      final recents = _MemoryRecents([
        'unreleased',
        _converter.id,
        _compressor.id,
        _converter.id,
      ]);
      await tester.pumpWidget(
        _home(recents: recents, favorites: _MemoryFavorites({_resizer.id})),
      );
      await tester.pumpAndSettle();
      expect(find.text('Favorites'), findsOneWidget);
      expect(find.text(_resizer.label), findsOneWidget);
      expect(find.text(_converter.label), findsNothing);
      await tester.pumpWidget(
        _home(
          recents: recents,
          favorites: _MemoryFavorites({'not-released'}),
          tools: [_compressor, _converter],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Recently used'), findsOneWidget);
      expect(find.text(_resizer.label), findsNothing);
      expect(find.text(_converter.label), findsOneWidget);
      expect(
        tester.getTopLeft(find.text(_converter.label)).dx,
        lessThan(tester.getTopLeft(find.text(_compressor.label)).dx),
      );
    },
  );

  testWidgets(
    'tap opens only once; recent updates only after launcher records',
    (tester) async {
      final route = Completer<void>();
      final recents = _MemoryRecents();
      final opened = <CatalogTool>[];
      await tester.pumpWidget(
        _home(
          recents: recents,
          favorites: _MemoryFavorites(),
          open: (tool) {
            opened.add(tool);
            return route.future;
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(_compressor.label));
      await tester.pump();
      await tester.tap(find.text(_converter.label));
      expect(opened, [_compressor]);
      expect(recents.writes, 0);
      expect(find.text('Quick tools'), findsOneWidget);
      await recents.record(_compressor.id);
      route.complete();
      await tester.pumpAndSettle();
      expect(find.text('Recently used'), findsOneWidget);
      expect(find.text(_compressor.label), findsOneWidget);
      expect(find.text(_converter.label), findsNothing);
      expect(recents.writes, 1);
    },
  );

  testWidgets(
    'preference errors do not stop opening, route errors remain retryable',
    (tester) async {
      final recents = _MemoryRecents()..failRead = true;
      final favorites = _MemoryFavorites()..failRead = true;
      var attempts = 0;
      await tester.pumpWidget(
        _home(
          recents: recents,
          favorites: favorites,
          open: (_) async {
            if (++attempts == 1) throw StateError('private route error');
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Quick tools'), findsOneWidget);
      await tester.tap(find.text(_compressor.label));
      await tester.pumpAndSettle();
      expect(find.text('Could not open this tool. Try again.'), findsOneWidget);
      expect(find.textContaining('private'), findsNothing);
      expect(recents.writes, 0);
      await tester.tap(find.text(_compressor.label));
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(find.text('Could not open this tool. Try again.'), findsNothing);
    },
  );

  testWidgets('late reads from old repositories cannot replace visible tools', (
    tester,
  ) async {
    final priorRecent = Completer<List<String>>();
    final priorFavorite = Completer<Set<String>>();
    await tester.pumpWidget(
      _home(
        recents: _MemoryRecents()..pending = priorRecent,
        favorites: _MemoryFavorites()..pending = priorFavorite,
      ),
    );
    await tester.pump();
    await tester.pumpWidget(
      _home(
        recents: _MemoryRecents([_converter.id]),
        favorites: _MemoryFavorites(),
      ),
    );
    await tester.pumpAndSettle();
    priorRecent.complete([_compressor.id]);
    priorFavorite.complete({_resizer.id});
    await tester.pumpAndSettle();
    expect(find.text('Recently used'), findsOneWidget);
    expect(find.text(_converter.label), findsOneWidget);
    expect(find.text(_compressor.label), findsNothing);
    expect(find.text(_resizer.label), findsNothing);
  });

  testWidgets('320dp dark Home with 2x text keeps accessible card targets', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      _home(
        recents: _MemoryRecents(),
        favorites: _MemoryFavorites(),
        browse: () {},
        textScale: 2,
      ),
    );
    await tester.pumpAndSettle();
    final card = find.byKey(ValueKey('home-tool-${_compressor.id}'));
    expect(tester.getSize(card).height, greaterThanOrEqualTo(48));
    final browse = find.widgetWithText(TextButton, 'All tools');
    expect(tester.getSize(browse).height, greaterThanOrEqualTo(48));
    expect(tester.takeException(), isNull);
  });
}
