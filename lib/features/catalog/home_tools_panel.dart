import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'tool_catalog.dart';

abstract interface class CatalogRecents {
  /// Most recent first, containing only stable tool IDs.
  Future<List<String>> read();

  /// Call only after the launcher has actually opened the corresponding route.
  Future<void> record(String toolId);
}

/// Serializes a read-modify-write sequence across overlapping launches.
/// The port accepts only ordered IDs, never URIs, search text or tool content.
final class BoundedCatalogRecents implements CatalogRecents {
  BoundedCatalogRecents({required this.readIds, required this.writeIds});

  static const int maxEntries = 8;
  static final _id = RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]{0,63}$');

  final Future<List<String>> Function() readIds;
  final Future<void> Function(List<String>) writeIds;
  Future<void> _tail = Future<void>.value();

  static bool _valid(String value) => _id.firstMatch(value)?.group(0) == value;

  static List<String> _normalize(Iterable<String> ids) {
    final unique = <String>{};
    for (final id in ids) {
      if (_valid(id)) unique.add(id);
      if (unique.length == maxEntries) break;
    }
    return List<String>.unmodifiable(unique);
  }

  Future<T> _enqueue<T>(Future<T> Function() operation) {
    final pending = _tail.then((_) => operation());
    _tail = pending.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return pending;
  }

  @override
  Future<List<String>> read() =>
      _enqueue(() async => _normalize(await readIds()));

  @override
  Future<void> record(String toolId) async {
    if (!_valid(toolId)) throw ArgumentError('A stable tool ID is required');
    await _enqueue(() async {
      final current = await readIds();
      await writeIds(_normalize([toolId, ...current]));
    });
  }
}

/// Shared across launcher instances so a page mount cannot read stale IDs
/// before its previous instance's preference write finishes.
final class SharedPreferencesCatalogRecents implements CatalogRecents {
  const SharedPreferencesCatalogRecents();

  static const _key = 'pixelkit.recent-tools.v1';
  static final _preferences = SharedPreferencesAsync();
  static final _repository = BoundedCatalogRecents(
    readIds: () async =>
        await _preferences.getStringList(_key) ?? const <String>[],
    writeIds: (ids) => _preferences.setStringList(_key, ids),
  );

  @override
  Future<List<String>> read() => _repository.read();

  @override
  Future<void> record(String toolId) => _repository.record(toolId);
}

/// Quick access to the catalog. It never records a tap as a successful launch:
/// the app's route owner calls [CatalogRecents.record] after actually opening
/// the route. Returning that route's future from [onOpen] refreshes the panel
/// on return.
class HomeToolsPanel extends StatefulWidget {
  const HomeToolsPanel({
    super.key,
    required this.tools,
    required this.onOpen,
    this.onBrowseTools,
    this.recents = const SharedPreferencesCatalogRecents(),
    this.favorites = const SharedPreferencesCatalogFavorites(),
  });

  /// Only tools this build can actually open.
  final List<CatalogTool> tools;
  final Future<void> Function(CatalogTool) onOpen;
  final VoidCallback? onBrowseTools;
  final CatalogRecents recents;
  final CatalogFavorites favorites;

  @override
  State<HomeToolsPanel> createState() => _HomeToolsPanelState();
}

class _HomeToolsPanelState extends State<HomeToolsPanel> {
  List<String> _recentIds = const [];
  Set<String> _favoriteIds = const {};
  int _readVersion = 0;
  bool _opening = false;
  bool _openFailed = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void didUpdateWidget(covariant HomeToolsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.recents != oldWidget.recents) _recentIds = const [];
    if (widget.favorites != oldWidget.favorites) _favoriteIds = const {};
    if (widget.recents != oldWidget.recents ||
        widget.favorites != oldWidget.favorites ||
        oldWidget.tools.isEmpty != widget.tools.isEmpty) {
      _refresh();
    }
  }

  void _refresh() {
    final version = ++_readVersion;
    if (widget.tools.isEmpty) return;
    unawaited(_loadRecents(version, widget.recents));
    unawaited(_loadFavorites(version, widget.favorites));
  }

  Future<void> _loadRecents(int version, CatalogRecents recents) async {
    try {
      final ids = await recents.read();
      if (!mounted || version != _readVersion) return;
      setState(() => _recentIds = List.unmodifiable(ids));
    } catch (_) {
      // A preference failure should never hide tools or prevent launching.
    }
  }

  Future<void> _loadFavorites(int version, CatalogFavorites favorites) async {
    try {
      final ids = await favorites.read();
      if (!mounted || version != _readVersion) return;
      setState(() => _favoriteIds = Set.unmodifiable(ids));
    } catch (_) {
      // Recent/quick tools still work if favorites cannot be read.
    }
  }

  Future<void> _open(CatalogTool tool) async {
    if (_opening) return;
    setState(() {
      _opening = true;
      _openFailed = false;
    });
    try {
      await widget.onOpen(tool);
    } catch (_) {
      if (mounted) setState(() => _openFailed = true);
    } finally {
      if (mounted) {
        setState(() => _opening = false);
        _refresh();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final available = <String, CatalogTool>{
      for (final tool in widget.tools) tool.id: tool,
    };
    if (available.isEmpty) return const SizedBox.shrink();

    final favoriteTools = available.values
        .where((tool) => _favoriteIds.contains(tool.id))
        .toList();
    final recentTools = _recentIds
        .toSet()
        .map((id) => available[id])
        .whereType<CatalogTool>()
        .toList();
    final (title, tools) = favoriteTools.isNotEmpty
        ? ('Favorites', favoriteTools)
        : recentTools.isNotEmpty
        ? ('Recently used', recentTools)
        : ('Quick tools', available.values);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Semantics(
              header: true,
              child: Text(title, style: theme.textTheme.titleLarge),
            ),
            if (widget.onBrowseTools != null)
              TextButton(
                onPressed: widget.onBrowseTools,
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                child: const Text('All tools'),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (_openFailed)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Semantics(
              liveRegion: true,
              child: Text('Could not open this tool. Try again.'),
            ),
          ),
        LayoutBuilder(
          builder: (context, constraints) {
            const gap = 12.0;
            final width = constraints.maxWidth;
            final itemWidth = width >= 640 ? (width - gap) / 2 : width;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final tool in tools.take(4))
                  SizedBox(
                    key: ValueKey('home-tool-${tool.id}'),
                    width: itemWidth,
                    child: Card(
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: _opening ? null : () => _open(tool),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              DecoratedBox(
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.primaryContainer,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: SizedBox.square(
                                  dimension: 40,
                                  child: Icon(
                                    tool.icon ?? tool.category.icon,
                                    color: theme.colorScheme.onPrimaryContainer,
                                    size: 21,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  tool.label,
                                  style: theme.textTheme.titleMedium,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}
