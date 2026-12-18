import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/services/temporary_cache_service.dart';

class TemporaryFilesScreen extends StatefulWidget {
  const TemporaryFilesScreen({
    super.key,
    this.service = const TemporaryCacheService(),
  });

  final TemporaryCacheService service;

  @override
  State<TemporaryFilesScreen> createState() => _TemporaryFilesScreenState();
}

class _TemporaryFilesScreenState extends State<TemporaryFilesScreen> {
  bool? _available;
  bool _asking = false;
  bool _cleaning = false;
  String? _problem;
  TemporaryCacheResult? _result;

  @override
  void initState() {
    super.initState();
    unawaited(_checkAvailability());
  }

  Future<void> _checkAvailability() async {
    final available = await widget.service.available();
    if (mounted) setState(() => _available = available);
  }

  Future<void> _confirm() async {
    if (_available != true || _asking || _cleaning) return;
    final service = widget.service;
    setState(() => _asking = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Clear expired temporary files?'),
          content: const Text(
            'This only removes expired app-private imports and previews. '
            'Your originals, saved files, active work, shared copies, '
            'and History stay unchanged.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Clear expired files'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
      setState(() {
        _cleaning = true;
        _result = null;
        _problem = null;
      });
      final result = await service.clearExpired();
      if (mounted) setState(() => _result = result);
    } on TemporaryCacheFailure catch (error) {
      if (mounted) {
        setState(() {
          if (error.kind == TemporaryCacheError.unavailable) _available = false;
          _problem = switch (error.kind) {
            TemporaryCacheError.unavailable =>
              'Temporary file cleanup is not available in this build.',
            TemporaryCacheError.busy =>
              'Temporary files are already being checked. Try again shortly.',
            TemporaryCacheError.invalidReceipt =>
              'Could not confirm the cleanup result. Check again if needed.',
            TemporaryCacheError.failed =>
              'Could not complete the cleanup. Try again.',
          };
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _asking = false;
          _cleaning = false;
        });
      }
    }
  }

  static String _resultText(TemporaryCacheResult result) {
    final n = result.filesRemoved;
    if (n == 0) {
      if (result.scanIncomplete || result.failedFiles > 0) {
        return 'No expired temporary files were removed.';
      }
      return 'No expired, unused temporary files to clear.';
    }
    return 'Removed $n expired temporary ${n == 1 ? 'file' : 'files'} '
        '(${result.bytesRemoved} bytes).';
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    return PopScope(
      canPop: !_cleaning,
      child: Scaffold(
        appBar: AppBar(title: const Text('Temporary files')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text(
                'Clear expired temporary files',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 8),
              const Text(
                'Checks for temporary imports and previews older than 24 hours '
                'that are no longer in use. It does not delete original or saved files, active '
                'work, copies sent to other apps, or History.',
              ),
              const SizedBox(height: 16),
              if (_available == null || _cleaning) ...[
                const LinearProgressIndicator(),
                const SizedBox(height: 8),
              ],
              if (_available == false && _problem == null)
                const Text(
                  'Temporary file cleanup is not available in this build.',
                ),
              if (_available == true)
                FilledButton.icon(
                  onPressed: _asking || _cleaning ? null : _confirm,
                  icon: const Icon(Icons.delete_sweep_outlined),
                  label: const Text('Clear expired files'),
                ),
              if (_problem case final problem?)
                Semantics(liveRegion: true, child: Text(problem)),
              if (result != null) ...[
                const SizedBox(height: 12),
                Semantics(liveRegion: true, child: Text(_resultText(result))),
                if (result.failedFiles > 0)
                  Text(
                    '${result.failedFiles} expired temporary '
                    '${result.failedFiles == 1 ? 'file could' : 'files could'} not be removed.',
                  ),
                if (result.scanIncomplete)
                  const Text(
                    'The check was incomplete. Not all eligible files could be checked.',
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
