import 'package:material_ui/material_ui.dart';

import 'pdfium_notices_screen.dart';
import 'temporary_files_screen.dart';
import 'test_ads_screen.dart';

/// Local help and transparency. No network lookup or external links are
/// required to read these pages.
class SettingsInfo extends StatelessWidget {
  const SettingsInfo({
    super.key,
    required this.hasOcr,
    this.hasTestAds = false,
    this.hasTemporaryFiles = false,
    this.hasPdfiumNotices = false,
  });
  final bool hasOcr;
  final bool hasTestAds;
  final bool hasTemporaryFiles;
  final bool hasPdfiumNotices;

  void _show(BuildContext context, String title, List<String> sections) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AppBar(title: Text(title)),
          body: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final section in sections)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: Text(section),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Card(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListTile(
          leading: const Icon(Icons.shield_outlined),
          title: const Text('Privacy'),
          subtitle: const Text('Files, history and optional SDKs'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _show(context, 'Privacy', [
            'PixelKit edits selected files on this device without an account. '
                'It does not upload your files for processing. Your original '
                'files are not overwritten.',
            'Saving writes a new file to the location you choose. Sharing '
                'hands a temporary copy to another app you select. That '
                'app’s privacy settings apply to the shared copy.',
            'Local history shows successful saves. Clearing History removes '
                'the list, not the saved files. PixelKit does not store '
                'source files or extracted text in History.',
            'This build does not show ads.',
            if (hasTestAds)
              'In this opt-in debug build, the Google ads SDK can start when '
                  'PixelKit opens. The optional Test ads tools can contact Google '
                  'when you check consent or load a sample. Editing and '
                  'exporting files do not require these tools.',
            if (hasOcr)
              'Text from Image uses a bundled Google ML Kit Latin model. '
                  'Recognition is designed to run on device. The SDK may '
                  'send usage and diagnostics data when online.',
          ]),
        ),
        const Divider(height: 1),
        ListTile(
          leading: const Icon(Icons.help_outline),
          title: const Text('File & export help'),
          subtitle: const Text('Finding saves and handling unsupported files'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _show(context, 'File & export help', const [
            'Open a tool and select a file using Android’s picker. If a file '
                'is only in cloud storage, make it available offline in that '
                'storage app before opening it while offline.',
            'Check the preview and output details before saving or sharing. '
                'If a tool rejects a format or size, see the limits it shows '
                'and choose another file. The original is unchanged.',
            'To find a saved result, try History or open Files and go back '
                'to the folder where you saved it. A file moved or deleted '
                'outside PixelKit may no longer open from History.',
          ]),
        ),
        const Divider(height: 1),
        ListTile(
          leading: const Icon(Icons.description_outlined),
          title: const Text('Open-source licenses'),
          subtitle: const Text('Included Flutter dependency notices'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () =>
              showLicensePage(context: context, applicationName: 'PixelKit'),
        ),
        if (hasPdfiumNotices) ...[
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.article_outlined),
            title: const Text('PDFium native notices'),
            subtitle: const Text('Licenses for the bundled PDF engine'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => const PdfiumNoticesScreen()),
            ),
          ),
        ],
        if (hasTemporaryFiles) ...[
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.cleaning_services_outlined),
            title: const Text('Temporary files'),
            subtitle: const Text('Clear expired private copies'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => const TemporaryFilesScreen()),
            ),
          ),
        ],
        if (hasTestAds) ...[
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.science_outlined),
            title: const Text('Test ads'),
            subtitle: const Text('Debug only. No ads shown.'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => const TestAdsScreen()),
            ),
          ),
        ],
      ],
    ),
  );
}
