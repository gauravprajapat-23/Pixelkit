import 'package:material_ui/material_ui.dart';

import '../../core/files/file_export.dart';
import '../../core/files/file_input.dart';
import '../../core/history/app_export_history.dart';
import '../photo_editor/photo_editor.dart';

class CompressorScreen extends StatelessWidget {
  const CompressorScreen({
    super.key,
    this.input = const FileInput(),
    this.export = const FileExport(),
    this.history,
  });

  final FileInput input;
  final FileExport export;
  final AppExportHistory? history;

  @override
  Widget build(BuildContext context) => PhotoEditorScreen(
    tool: PhotoTool.compressor,
    input: input,
    export: export,
    history: history,
  );
}
