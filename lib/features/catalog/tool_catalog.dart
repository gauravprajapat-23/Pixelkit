import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum CatalogCategory {
  photo('Photo', Icons.photo_outlined),
  ai('AI', Icons.auto_awesome_outlined),
  video('Video', Icons.videocam_outlined),
  audio('Audio', Icons.graphic_eq_outlined),
  pdf('PDF', Icons.picture_as_pdf_outlined),
  creator('Creator', Icons.palette_outlined);

  const CatalogCategory(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// A tool with a working route. Do not pass planned or unreleased tools to the
/// catalog, even if they already have an ID or a prototype.
final class CatalogTool {
  const CatalogTool({
    required this.id,
    required this.label,
    required this.category,
    this.aliases = const [],
    this.icon,
  });

  final String id;
  final String label;
  final CatalogCategory category;
  final List<String> aliases;
  final IconData? icon;
}

abstract interface class CatalogFavorites {
  Future<Set<String>> read();
  Future<void> write(Set<String> ids);
}

/// Only stable tool IDs are persisted. Search, selections and media stay
/// transient, with no database or remote dependencies.
final class SharedPreferencesCatalogFavorites implements CatalogFavorites {
  const SharedPreferencesCatalogFavorites();

  static const _key = 'pixelkit.tool-favorites.v1';
  static final _preferences = SharedPreferencesAsync();
  static Future<void> _pendingWrite = Future<void>.value();

  @override
  Future<Set<String>> read() async {
    // A catalog reopened during a save should not rehydrate stale favorites.
    await _pendingWrite;
    return (await _preferences.getStringList(_key) ?? const <String>[]).toSet();
  }

  @override
  Future<void> write(Set<String> ids) {
    final sorted = ids.toList()..sort();
    final write = _pendingWrite.then(
      (_) => _preferences.setStringList(_key, sorted),
    );
    // One failed preference write must not block future reads or retries.
    _pendingWrite = write.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return write;
  }
}

/// Tool browser content, without a Scaffold. By default give it bounded height
/// (for example, use it as a pane body or an Expanded child). Set [scrollable]
/// to false when embedding inside an existing scrolling pane.
class ToolCatalog extends StatefulWidget {
  const ToolCatalog({
    super.key,
    required this.tools,
    required this.onOpen,
    this.favorites = const SharedPreferencesCatalogFavorites(),
    this.scrollable = true,
  });

  /// Include only tools that this build is authorized and able to open.
  final List<CatalogTool> tools;
  final ValueChanged<CatalogTool> onOpen;
  final CatalogFavorites favorites;
  final bool scrollable;

  @override
  State<ToolCatalog> createState() => _ToolCatalogState();
}

enum _FavoritesState { loading, ready, unavailable }

class _ToolCatalogState extends State<ToolCatalog> {
  final _query = TextEditingController();
  CatalogCategory? _category;
  bool _onlyFavorites = false;
  Set<String> _favoriteIds = const {};
  _FavoritesState _favoriteState = _FavoritesState.loading;
  bool _saving = false;
  bool _favoriteSaveFailed = false;
  int _repositoryVersion = 0;

  @override
  void initState() {
    super.initState();
    _readFavorites();
  }

  @override
  void didUpdateWidget(covariant ToolCatalog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_category != null &&
        !widget.tools.any((tool) => tool.category == _category)) {
      _category = null;
    }
    if (oldWidget.favorites != widget.favorites) {
      _favoriteIds = const {};
      _saving = false;
      _readFavorites();
    }
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _readFavorites() async {
    final version = ++_repositoryVersion;
    final repo = widget.favorites;
    setState(() {
      _favoriteState = _FavoritesState.loading;
      _favoriteSaveFailed = false;
    });
    try {
      final ids = await repo.read();
      if (!mounted || version != _repositoryVersion) return;
      setState(() {
        _favoriteIds = Set.unmodifiable(ids);
        _favoriteState = _FavoritesState.ready;
      });
    } catch (_) {
      if (!mounted || version != _repositoryVersion) return;
      setState(() => _favoriteState = _FavoritesState.unavailable);
    }
  }

  Future<void> _toggleFavorite(CatalogTool tool) async {
    if (_saving || _favoriteState != _FavoritesState.ready) return;
    final version = _repositoryVersion;
    final repo = widget.favorites;
    final next = {..._favoriteIds};
    if (!next.remove(tool.id)) next.add(tool.id);
    setState(() {
      _saving = true;
      _favoriteSaveFailed = false;
    });
    try {
      // Keep the selected icon and Favorites filter truthful until save
      // succeeds. Prevent multiple edits racing on the same preference.
      await repo.write(Set.unmodifiable(next));
      if (!mounted || version != _repositoryVersion) return;
      setState(() {
        _favoriteIds = Set.unmodifiable(next);
        _saving = false;
      });
    } catch (_) {
      if (!mounted || version != _repositoryVersion) return;
      setState(() {
        _saving = false;
        _favoriteSaveFailed = true;
      });
    }
  }

  void _filter(CatalogCategory? category, {bool favorites = false}) {
    setState(() {
      _category = category;
      _onlyFavorites = favorites;
    });
  }

  void _resetFilters() {
    _query.clear();
    _filter(null);
  }

  @override
  Widget build(BuildContext context) {
    final available = widget.tools;
    final categories = available.map((tool) => tool.category).toSet();
    final terms = _query.text
        .toLowerCase()
        .split(RegExp(r'[\s_&/\-]+'))
        .where((term) => term.isNotEmpty);
    final matching = available
        .where((tool) {
          if (_category != null && tool.category != _category) return false;
          if (_onlyFavorites && !_favoriteIds.contains(tool.id)) return false;
          final index = [
            tool.label,
            tool.category.label,
            ...tool.aliases,
          ].join(' ').toLowerCase();
          return terms.every(index.contains);
        })
        .toList(growable: false);

    final content = Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Find a tool',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 8),
              const Text('Edit and export files on your device.'),
              const SizedBox(height: 16),
              if (available.isEmpty)
                const _CatalogNotice(
                  icon: Icons.grid_view_outlined,
                  title: 'No tools released in this build',
                  description: 'Unverified tools are kept out of the catalog.',
                )
              else ...[
                TextField(
                  controller: _query,
                  onChanged: (_) => setState(() {}),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    labelText: 'Search tools',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _query.text.isEmpty
                        ? null
                        : IconButton(
                            onPressed: () {
                              _query.clear();
                              setState(() {});
                            },
                            tooltip: 'Clear search',
                            constraints: const BoxConstraints(
                              minWidth: 48,
                              minHeight: 48,
                            ),
                            icon: const Icon(Icons.close),
                          ),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    _CatalogFilter(
                      label: 'All',
                      selected: _category == null && !_onlyFavorites,
                      onSelect: () => _filter(null),
                    ),
                    for (final category in CatalogCategory.values)
                      if (categories.contains(category))
                        _CatalogFilter(
                          label: category.label,
                          selected: _category == category,
                          onSelect: () => _filter(category),
                        ),
                    _CatalogFilter(
                      label: 'Favorites',
                      selected: _onlyFavorites,
                      onSelect: () => _filter(null, favorites: true),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (_favoriteSaveFailed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Semantics(
                      liveRegion: true,
                      child: const Text(
                        'Could not save favorites. Tap the star to try again.',
                      ),
                    ),
                  ),
                if (_favoriteState == _FavoritesState.unavailable)
                  _CatalogNotice(
                    icon: Icons.star_border_rounded,
                    title: 'Favorites could not load',
                    description: 'Your tools are still available.',
                    actionLabel: 'Retry favorites',
                    onAction: _readFavorites,
                  ),
                if (_onlyFavorites && _favoriteState == _FavoritesState.loading)
                  const LinearProgressIndicator(
                    semanticsLabel: 'Loading favorites',
                  )
                else if (_onlyFavorites &&
                    _favoriteState == _FavoritesState.unavailable)
                  const SizedBox.shrink()
                else if (_onlyFavorites &&
                    !available.any((tool) => _favoriteIds.contains(tool.id)))
                  _CatalogNotice(
                    icon: Icons.star_border_rounded,
                    title: 'No favorites yet',
                    description:
                        'Tap a star beside a tool to find it here later.',
                    actionLabel: 'Show all tools',
                    onAction: _resetFilters,
                  )
                else if (matching.isEmpty)
                  _CatalogNotice(
                    icon: Icons.search,
                    title: 'No matching tools',
                    description:
                        'Try a different search or reset your filters.',
                    actionLabel: 'Clear filters',
                    onAction: _resetFilters,
                  )
                else
                  Padding(
                    padding: EdgeInsets.only(
                      top: _favoriteState == _FavoritesState.unavailable
                          ? 12
                          : 0,
                    ),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        const gap = 12.0;
                        final width = constraints.maxWidth;
                        final columns = width >= 640 ? 2 : 1;
                        final itemWidth =
                            (width - (columns - 1) * gap) / columns;
                        return Wrap(
                          spacing: gap,
                          runSpacing: gap,
                          children: [
                            for (final tool in matching)
                              SizedBox(
                                key: ValueKey('catalog-tool-${tool.id}'),
                                width: itemWidth,
                                child: _ToolCard(
                                  tool: tool,
                                  favorite: _favoriteIds.contains(tool.id),
                                  onToggle:
                                      _favoriteState == _FavoritesState.ready &&
                                          !_saving
                                      ? () => _toggleFavorite(tool)
                                      : null,
                                  onOpen: () => widget.onOpen(tool),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
    return widget.scrollable
        ? SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: content,
          )
        : content;
  }
}

class _CatalogFilter extends StatelessWidget {
  const _CatalogFilter({
    required this.label,
    required this.selected,
    required this.onSelect,
  });

  final String label;
  final bool selected;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
    child: ChoiceChip(
      selected: selected,
      label: Text(label),
      showCheckmark: false,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      visualDensity: VisualDensity.standard,
      onSelected: (_) => onSelect(),
    ),
  );
}

class _ToolCard extends StatelessWidget {
  const _ToolCard({
    required this.tool,
    required this.favorite,
    required this.onToggle,
    required this.onOpen,
  });

  final CatalogTool tool;
  final bool favorite;
  final VoidCallback? onToggle;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: onOpen,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: SizedBox.square(
                        dimension: 40,
                        child: Icon(
                          tool.icon ?? tool.category.icon,
                          color: scheme.onPrimaryContainer,
                          size: 21,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(tool.label, style: theme.textTheme.titleMedium),
                          Text(
                            tool.category.label,
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Semantics(
              toggled: favorite,
              child: IconButton(
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: onToggle,
                tooltip: favorite
                    ? 'Remove ${tool.label} from favorites'
                    : 'Add ${tool.label} to favorites',
                icon: Icon(
                  favorite ? Icons.star_rounded : Icons.star_border_rounded,
                  color: favorite && onToggle != null ? scheme.primary : null,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CatalogNotice extends StatelessWidget {
  const _CatalogNotice({
    required this.icon,
    required this.title,
    required this.description,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String description;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 8),
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(description),
          if (actionLabel != null) ...[
            const SizedBox(height: 8),
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: onAction,
              child: Text(actionLabel!),
            ),
          ],
        ],
      ),
    ),
  );
}
