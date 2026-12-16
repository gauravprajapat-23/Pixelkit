import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/history/app_export_history.dart';
import '../core/services/pdf_pages_service.dart';
import '../core/services/pdfium_notices_service.dart';
import '../core/services/test_ads_service.dart';
import '../core/services/temporary_cache_service.dart';
import '../core/services/video_edit_service.dart';
import '../features/catalog/home_tools_panel.dart';
import '../features/catalog/tool_catalog.dart';
import '../features/compressor/compressor_screen.dart';
import '../features/converter/converter_screen.dart';
import '../features/resizer/resizer_screen.dart';
import '../features/settings/settings_info.dart';
import '../features/history/history_panel.dart';
import '../features/ocr/ocr_screen.dart';
import '../features/pdf_pages/pdf_pages_screen.dart';
import '../features/video/video_editor_screen.dart';
import '../features/qr_generator/qr_generator_screen.dart';
import '../features/passport/passport_screen.dart';
import '../features/photo_editor/photo_result_navigation.dart';
import '../features/image_pdf/image_pdf_screen.dart';
import '../features/geometry/crop_screen.dart';
import '../features/watermark/watermark_screen.dart';
import '../features/filters/filter_screen.dart';
import '../features/geometry/rotate_screen.dart';
import 'native_preview_capabilities.dart';
import 'pixelkit_theme.dart';
import 'session.dart';

class PixelKitApp extends ConsumerStatefulWidget {
  const PixelKitApp({
    super.key,
    this.enableToolPreview = const bool.fromEnvironment(
      'PIXELKIT_TOOL_PREVIEW',
    ),
  });

  /// Host/device review switch only. Release builds never expose unaccepted tools.
  final bool enableToolPreview;

  @override
  ConsumerState<PixelKitApp> createState() => _PixelKitAppState();
}

enum _Section {
  home('Home', Icons.home_outlined, Icons.home_rounded),
  tools('Tools', Icons.grid_view_outlined, Icons.grid_view_rounded),
  history('History', Icons.history_outlined, Icons.history_rounded),
  settings('Settings', Icons.settings_outlined, Icons.settings_rounded);

  const _Section(this.label, this.icon, this.selectedIcon);
  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

class _PixelKitAppState extends ConsumerState<PixelKitApp> {
  _Section _section = _Section.home;
  final _history = AppExportHistory();

  NativePreviewCapabilities _native = const NativePreviewCapabilities();
  int _probeVersion = 0;
  bool _testAdsAvailable = false;
  bool _temporaryFilesAvailable = false;
  bool _pdfiumNoticesAvailable = false;

  @override
  void initState() {
    super.initState();
    _probeNativeModules();
    unawaited(_probeTemporaryFiles());
    unawaited(_probePdfiumNotices());
  }

  @override
  void didUpdateWidget(covariant PixelKitApp oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enableToolPreview != oldWidget.enableToolPreview) {
      _native = const NativePreviewCapabilities();
      _testAdsAvailable = false;
      _probeNativeModules();
    }
  }

  Future<void> _probeNativeModules() async {
    final version = ++_probeVersion;
    if (!kDebugMode || !widget.enableToolPreview) return;
    // A missing or slow PDF module must not delay independent media tools.
    unawaited(_probePdfPages(version));
    unawaited(_probeTestAds(version));
    final registered = await NativePreviewCapabilities.read();
    final supportedVideo =
        registered.video && await const VideoEditService().available();
    if (mounted && version == _probeVersion) {
      setState(
        () => _native = NativePreviewCapabilities(
          video: supportedVideo,
          ocr: registered.ocr,
          pdfPages: _native.pdfPages,
        ),
      );
    }
  }

  Future<void> _probePdfPages(int version) async {
    final available = await const PdfPagesService().available();
    if (mounted && version == _probeVersion && available != _native.pdfPages) {
      setState(
        () => _native = NativePreviewCapabilities(
          video: _native.video,
          ocr: _native.ocr,
          pdfPages: available,
        ),
      );
    }
  }

  Future<void> _probeTestAds(int version) async {
    // Passive query only. UMP and demo ad loads require Settings actions.
    final available = await const TestAdsService().available();
    if (mounted && version == _probeVersion && available != _testAdsAvailable) {
      setState(() => _testAdsAvailable = available);
    }
  }

  Future<void> _probeTemporaryFiles() async {
    final available = await const TemporaryCacheService().available();
    if (mounted && available != _temporaryFilesAvailable) {
      setState(() => _temporaryFilesAvailable = available);
    }
  }

  Future<void> _probePdfiumNotices() async {
    // Notices must be readable with the optional ABI unloaded, even when
    // navigation to the PDF editor is not supported on this device.
    final available = await const PdfiumNoticesService().available();
    if (mounted && available != _pdfiumNoticesAvailable) {
      setState(() => _pdfiumNoticesAvailable = available);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(appSessionProvider);
    return MaterialApp(
      title: 'PixelKit',
      debugShowCheckedModeBanner: false,
      theme: pixelKitTheme(Brightness.light),
      darkTheme: pixelKitTheme(Brightness.dark),
      themeMode: session.appearance,
      home: session.introComplete
          ? _dashboard(session)
          : _Welcome(
              onContinue: ref.read(appSessionProvider.notifier).completeIntro,
            ),
    );
  }

  Widget _dashboard(AppSession session) => LayoutBuilder(
    builder: (context, constraints) {
      final wide = constraints.maxWidth >= 720;
      void select(int index) =>
          setState(() => _section = _Section.values[index]);
      return Scaffold(
        appBar: AppBar(
          title: const Row(
            children: [
              Icon(Icons.auto_awesome_outlined, size: 22),
              SizedBox(width: 10),
              Text('PixelKit'),
            ],
          ),
        ),
        bottomNavigationBar: wide
            ? null
            : NavigationBar(
                selectedIndex: _section.index,
                labelBehavior:
                    NavigationDestinationLabelBehavior.onlyShowSelected,
                onDestinationSelected: select,
                destinations: [
                  for (final section in _Section.values)
                    NavigationDestination(
                      icon: Icon(section.icon),
                      selectedIcon: Icon(section.selectedIcon),
                      label: section.label,
                    ),
                ],
              ),
        body: Row(
          children: [
            if (wide)
              NavigationRail(
                selectedIndex: _section.index,
                onDestinationSelected: select,
                labelType: NavigationRailLabelType.all,
                destinations: [
                  for (final section in _Section.values)
                    NavigationRailDestination(
                      icon: Icon(section.icon),
                      selectedIcon: Icon(section.selectedIcon),
                      label: Text(section.label),
                    ),
                ],
              ),
            Expanded(
              child: _Page(
                section: _section,
                theme: session.appearance,
                persistent: session.persistent,
                onTools: () => select(_Section.tools.index),
                showReviewTools: kDebugMode && widget.enableToolPreview,
                native: _native,
                testAdsAvailable: _testAdsAvailable,
                temporaryFilesAvailable: _temporaryFilesAvailable,
                pdfiumNoticesAvailable: _pdfiumNoticesAvailable,
                history: _history,
                onTheme: ref.read(appSessionProvider.notifier).setAppearance,
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _Welcome extends StatelessWidget {
  const _Welcome({required this.onContinue});
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: _ReadingColumn(
        children: [
          const SizedBox(height: 48),
          const _Badge(icon: Icons.auto_awesome_outlined),
          const SizedBox(height: 24),
          Text('PixelKit', style: Theme.of(context).textTheme.displaySmall),
          const SizedBox(height: 12),
          Text(
            'A private workspace for your files',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          const Text(
            'Edit photos, videos and documents on your device. '
            'You choose what to open, save or share.',
          ),
          const SizedBox(height: 20),
          const Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              Chip(label: Text('Works offline')),
              Chip(label: Text('No account needed')),
            ],
          ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: onContinue,
            style: FilledButton.styleFrom(minimumSize: const Size(64, 48)),
            child: const Text('Get started'),
          ),
          TextButton(
            onPressed: onContinue,
            style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
            child: const Text('Skip introduction'),
          ),
        ],
      ),
    ),
  );
}

class _Page extends StatelessWidget {
  const _Page({
    required this.section,
    required this.theme,
    required this.persistent,
    required this.onTheme,
    required this.onTools,
    required this.showReviewTools,
    required this.native,
    required this.testAdsAvailable,
    required this.temporaryFilesAvailable,
    required this.pdfiumNoticesAvailable,
    required this.history,
  });
  final _Section section;
  final ThemeMode theme;
  final bool persistent;
  final ValueChanged<ThemeMode> onTheme;
  final VoidCallback onTools;
  final bool showReviewTools;
  final NativePreviewCapabilities native;
  final bool testAdsAvailable;
  final bool temporaryFilesAvailable;
  final bool pdfiumNoticesAvailable;
  final AppExportHistory history;

  static const _reviewTools = <CatalogTool>[
    CatalogTool(
      id: 'image-compressor',
      label: 'Image Compressor',
      category: CatalogCategory.photo,
      aliases: ['reduce size', 'kb', 'shrink'],
      icon: Icons.photo_size_select_large_outlined,
    ),
    CatalogTool(
      id: 'image-resizer',
      label: 'Image Resizer',
      category: CatalogCategory.photo,
      aliases: ['width', 'height', 'pixels', 'aspect ratio'],
      icon: Icons.aspect_ratio,
    ),
    CatalogTool(
      id: 'image-converter',
      label: 'Image Converter',
      category: CatalogCategory.photo,
      aliases: ['change format', 'jpg', 'jpeg', 'png', 'webp'],
      icon: Icons.swap_horiz,
    ),
    CatalogTool(
      id: 'crop-photo',
      label: 'Crop Photo',
      category: CatalogCategory.photo,
      aliases: ['crop', 'frame', 'square', 'aspect'],
      icon: Icons.crop,
    ),
    CatalogTool(
      id: 'rotate-flip',
      label: 'Rotate & Flip',
      category: CatalogCategory.photo,
      aliases: ['rotate', 'flip', 'mirror', 'orientation'],
      icon: Icons.rotate_right,
    ),
    CatalogTool(
      id: 'watermark',
      label: 'Watermark',
      category: CatalogCategory.photo,
      aliases: ['logo', 'text', 'stamp', 'opacity'],
      icon: Icons.branding_watermark_outlined,
    ),
    CatalogTool(
      id: 'photo-filters',
      label: 'Photo Filters',
      category: CatalogCategory.photo,
      aliases: ['warm', 'cool', 'mono', 'black and white'],
      icon: Icons.tune,
    ),
    CatalogTool(
      id: 'passport-photo',
      label: 'Passport Photo',
      category: CatalogCategory.photo,
      aliases: ['print sheet', 'copies', 'id photo', 'millimeters'],
      icon: Icons.badge_outlined,
    ),
    CatalogTool(
      id: 'images-to-pdf',
      label: 'Images to PDF',
      category: CatalogCategory.pdf,
      aliases: ['pictures to document', 'photos pages', 'convert pdf'],
      icon: Icons.picture_as_pdf_outlined,
    ),
    CatalogTool(
      id: 'qr-generator',
      label: 'QR Generator',
      category: CatalogCategory.creator,
      aliases: ['barcode', 'create code', 'text link'],
      icon: Icons.qr_code,
    ),
  ];
  List<CatalogTool> get _availableReviewTools => [
    ..._reviewTools,
    if (native.pdfPages) ...const [
      CatalogTool(
        id: 'pdf-merge',
        label: 'PDF Merge',
        category: CatalogCategory.pdf,
        aliases: ['combine PDF', 'join documents'],
        icon: Icons.merge_type,
      ),
      CatalogTool(
        id: 'pdf-split',
        label: 'PDF Split',
        category: CatalogCategory.pdf,
        aliases: ['extract PDF pages', 'page ranges'],
        icon: Icons.call_split,
      ),
    ],
    if (native.ocr)
      const CatalogTool(
        id: 'ocr',
        label: 'Text from Image',
        category: CatalogCategory.creator,
        aliases: ['OCR', 'recognize Latin text', 'copy image text'],
        icon: Icons.text_snippet_outlined,
      ),
    if (native.video) ...const [
      CatalogTool(
        id: 'video-trim',
        label: 'Trim Video',
        category: CatalogCategory.video,
        aliases: ['cut MP4', 'edit range'],
        icon: Icons.content_cut,
      ),
      CatalogTool(
        id: 'video-compress',
        label: 'Compress Video',
        category: CatalogCategory.video,
        aliases: ['smaller MP4', 'bitrate', 'resolution'],
        icon: Icons.video_settings_outlined,
      ),
    ],
  ];
  static const _recents = SharedPreferencesCatalogRecents();

  Future<void> _openTool(BuildContext context, CatalogTool tool) async {
    final editor = switch (tool.id) {
      'image-compressor' => CompressorScreen(history: history),
      'image-resizer' => ResizerScreen(history: history),
      'image-converter' => ConverterScreen(history: history),
      'crop-photo' => CropScreen(history: history),
      'rotate-flip' => RotateScreen(history: history),
      'watermark' => WatermarkScreen(history: history),
      'photo-filters' => FilterScreen(history: history),
      'passport-photo' => PassportScreen(history: history),
      'images-to-pdf' => ImagePdfScreen(history: history),
      'pdf-merge' when native.pdfPages => PdfMergeScreen(
        pages: PdfPagesService(),
        history: history,
      ),
      'pdf-split' when native.pdfPages => PdfSplitScreen(
        pages: PdfPagesService(),
        history: history,
      ),
      'qr-generator' => QrGeneratorScreen(history: history),
      'ocr' when native.ocr => OcrScreen(history: history),
      'video-trim' when native.video => VideoEditorScreen(
        tool: VideoTool.trim,
        history: history,
      ),
      'video-compress' when native.video => VideoEditorScreen(
        tool: VideoTool.compress,
        history: history,
      ),
      _ => null,
    };
    if (editor == null) return;
    const photoIds = {
      'image-compressor',
      'image-resizer',
      'image-converter',
      'crop-photo',
      'rotate-flip',
      'watermark',
      'photo-filters',
      'passport-photo',
    };
    PhotoVerifiedResultReceipt? activeReceipt;
    final editorScreen = photoIds.contains(tool.id)
        ? PhotoResultNavigationScope(
            onVerified: (receipt) => activeReceipt = receipt,
            onBrowseTools: (editorContext, receipt) {
              if (!identical(activeReceipt, receipt) ||
                  !editorContext.mounted ||
                  ModalRoute.of(editorContext)?.isCurrent != true) {
                return;
              }
              activeReceipt = null;
              Navigator.of(editorContext).pop();
              onTools();
            },
            child: editor,
          )
        : editor;
    final route = Navigator.of(context)
        .push<void>(MaterialPageRoute(builder: (_) => editorScreen));
    try {
      await _recents.record(tool.id);
    } on Object {
      // Storage availability is not required to open a working tool.
    }
    await route;
  }

  @override
  Widget build(BuildContext context) {
    if (section == _Section.tools && showReviewTools) {
      return SafeArea(
        child: ToolCatalog(
          tools: _availableReviewTools,
          onOpen: (tool) => _openTool(context, tool),
        ),
      );
    }
    return SafeArea(
      child: _ReadingColumn(
        children: [
          Text(
            section.label,
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          if (section == _Section.home) ...[
            const SizedBox(height: 8),
            const Text('Private tools for your everyday files.'),
          ],
          const SizedBox(height: 20),
          switch (section) {
            _Section.home when showReviewTools => HomeToolsPanel(
              tools: _availableReviewTools,
              recents: _recents,
              onBrowseTools: onTools,
              onOpen: (tool) => _openTool(context, tool),
            ),
            _Section.home => _Panel(
              icon: Icons.auto_awesome_outlined,
              title: 'Your offline workspace',
              description: 'Your files stay on this device unless you choose to share or export them.',
              action: OutlinedButton(
                onPressed: onTools,
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(64, 48),
                ),
                child: const Text('View tools'),
              ),
            ),
            _Section.tools => const _Panel(
              icon: Icons.grid_view_outlined,
              title: 'No tools released in this build',
              description: 'Unverified tools are kept out of the catalog.',
            ),
            _Section.history when showReviewTools => HistoryPanel(
              history: history,
            ),
            _Section.history => const _Panel(
              icon: Icons.history,
              title: 'No exports yet',
              description: 'Completed exports will appear here when available.',
            ),
            _Section.settings => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: DropdownButtonFormField<ThemeMode>(
                      initialValue: theme,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: 'Appearance',
                        helperText: persistent
                            ? null
                            : 'Applies for this session',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: ThemeMode.system,
                          child: Text('Use device setting'),
                        ),
                        DropdownMenuItem(
                          value: ThemeMode.light,
                          child: Text('Light'),
                        ),
                        DropdownMenuItem(
                          value: ThemeMode.dark,
                          child: Text('Dark'),
                        ),
                      ],
                      onChanged: (value) {
                        if (value != null) onTheme(value);
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                SettingsInfo(
                  hasOcr: native.ocr,
                  hasTestAds: showReviewTools && testAdsAvailable,
                  hasTemporaryFiles: temporaryFilesAvailable,
                  hasPdfiumNotices: pdfiumNoticesAvailable,
                ),
              ],
            ),
          },
        ],
      ),
    );
  }
}

class _ReadingColumn extends StatelessWidget {
  const _ReadingColumn({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.all(24),
    child: Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: SizedBox(
          width: double.infinity,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: children,
          ),
        ),
      ),
    ),
  );
}

class _Badge extends StatelessWidget {
  const _Badge({required this.icon});
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.primaryContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Icon(icon, color: colors.onPrimaryContainer),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({
    required this.icon,
    required this.title,
    required this.description,
    this.action,
  });

  final IconData icon;
  final String title;
  final String description;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Card(
    child: SizedBox(
      width: double.infinity,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Badge(icon: icon),
            const SizedBox(height: 16),
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(description),
            if (action != null) ...[const SizedBox(height: 16), action!],
          ],
        ),
      ),
    ),
  );
}
