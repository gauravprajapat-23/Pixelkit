import 'package:material_ui/material_ui.dart';

import '../../core/history/app_export_history.dart';
import '../../core/history/export_history.dart';

class HistoryPanel extends StatefulWidget {
  const HistoryPanel({super.key, required this.history});
  final AppExportHistory history;

  @override
  State<HistoryPanel> createState() => _HistoryPanelState();
}

class _HistoryPanelState extends State<HistoryPanel> {
  late Future<List<SavedExport>> _load = widget.history.list();
  String? _message;
  bool _busy = false;

  void _refresh() => setState(() {
    _load = widget.history.list();
    _message = null;
  });

  Future<void> _open(SavedExport entry) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await widget.history.open(entry);
    } on HistoryOpenFailure catch (e) {
      if (mounted) setState(() => _message = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clear() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear export history?'),
        content: const Text(
          'Files you already saved will stay where they are.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep history'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Clear history'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || _busy) return;
    setState(() => _busy = true);
    try {
      await widget.history.clear();
      if (mounted) _refresh();
    } on Exception {
      if (mounted) {
        setState(() => _message = 'Could not clear history. Try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<SavedExport>>(
    future: _load,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const LinearProgressIndicator(
          semanticsLabel: 'Loading export history',
        );
      }
      if (snapshot.hasError) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Could not load export history.'),
            TextButton(onPressed: _refresh, child: const Text('Try again')),
          ],
        );
      }
      final records = snapshot.data ?? const [];
      if (records.isEmpty) {
        return const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('No exports yet'),
            Text(
              'Files you save will appear here. Shared previews do not count as saves.',
            ),
          ],
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextButton(
            onPressed: _busy ? null : _clear,
            child: const Text('Clear history'),
          ),
          if (_message != null)
            Semantics(liveRegion: true, child: Text(_message!)),
          for (final entry in records)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.displayName,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      MaterialLocalizations.of(context)
                          .formatShortDate(entry.savedAt.toLocal()),
                    ),
                    TextButton(
                      onPressed: _busy ? null : () => _open(entry),
                      child: const Text('Open saved file'),
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );
}
