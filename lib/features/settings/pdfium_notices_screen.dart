import 'package:material_ui/material_ui.dart';

import '../../core/services/pdfium_notices_service.dart';

/// Reachable only when the native capability verified all packaged files.
class PdfiumNoticesScreen extends StatefulWidget {
  const PdfiumNoticesScreen({
    super.key,
    this.service = const PdfiumNoticesService(),
  });

  final PdfiumNoticesService service;

  @override
  State<PdfiumNoticesScreen> createState() => _PdfiumNoticesScreenState();
}

class _PdfiumNoticesScreenState extends State<PdfiumNoticesScreen> {
  late Future<List<String>> _notices = widget.service.notices();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('PDFium native notices')),
    body: SafeArea(
      child: FutureBuilder<List<String>>(
        future: _notices,
        builder: (context, state) {
          if (state.connectionState != ConnectionState.done) {
            return const _Loading();
          }
          final names = state.data;
          if (names == null) {
            return _Unavailable(
              retry: () => setState(() {
                _notices = widget.service.notices();
              }),
            );
          }
          return ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 12),
            itemCount: names.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return const Padding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
                  child: Text(
                    'Original license texts bundled with the PDFium '
                    'Android preview (Chromium 8125).',
                  ),
                );
              }
              final name = names[index - 1];
              return ListTile(
                title: Text(name),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) =>
                        _NoticePage(name: name, service: widget.service),
                  ),
                ),
              );
            },
          );
        },
      ),
    ),
  );
}

class _NoticePage extends StatefulWidget {
  const _NoticePage({required this.name, required this.service});

  final String name;
  final PdfiumNoticesService service;

  @override
  State<_NoticePage> createState() => _NoticePageState();
}

class _NoticePageState extends State<_NoticePage> {
  late Future<String> _notice = widget.service.notice(widget.name);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.name)),
    body: SafeArea(
      child: FutureBuilder<String>(
        future: _notice,
        builder: (context, state) {
          if (state.connectionState != ConnectionState.done) {
            return const _Loading();
          }
          final notice = state.data;
          if (notice == null) {
            return _Unavailable(
              retry: () => setState(() {
                _notice = widget.service.notice(widget.name);
              }),
            );
          }
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [SelectableText(notice)],
          );
        },
      ),
    ),
  );
}

class _Loading extends StatelessWidget {
  const _Loading();

  @override
  Widget build(BuildContext context) => const Center(
    child: CircularProgressIndicator(semanticsLabel: 'Reading bundled notices'),
  );
}

class _Unavailable extends StatelessWidget {
  const _Unavailable({required this.retry});

  final VoidCallback retry;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(24),
    children: [
      const Text('The bundled notice could not be read.'),
      const SizedBox(height: 12),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton(onPressed: retry, child: const Text('Retry')),
      ),
    ],
  );
}
