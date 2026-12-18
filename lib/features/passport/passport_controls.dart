import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'passport_engine.dart';

class PassportControls extends StatelessWidget {
  const PassportControls({
    super.key,
    required this.width,
    required this.height,
    required this.copies,
    required this.sheet,
    required this.enabled,
    required this.onSheet,
    required this.onEdit,
  });
  final TextEditingController width, height, copies;
  final PassportSheet sheet;
  final bool enabled;
  final ValueChanged<PassportSheet> onSheet;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const Text(
        'Enter the size required by your application. PixelKit does not check eligibility or change the background. The photo is cropped from the center.',
      ),
      const SizedBox(height: 16),
      _number(width, 'Photo width (mm)'),
      const SizedBox(height: 8),
      _number(height, 'Photo height (mm)'),
      const SizedBox(height: 8),
      const Text('Print sheet'),
      DropdownButton<PassportSheet>(
        value: sheet,
        isExpanded: true,
        items: const [
          DropdownMenuItem(
            value: PassportSheet.fourBySix,
            child: Text('4 × 6 in (portrait)'),
          ),
          DropdownMenuItem(
            value: PassportSheet.a4,
            child: Text('A4 (portrait)'),
          ),
        ],
        onChanged: !enabled
            ? null
            : (value) {
                if (value != null) onSheet(value);
              },
      ),
      const SizedBox(height: 8),
      TextField(
        controller: copies,
        enabled: enabled,
        keyboardType: TextInputType.number,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(3),
        ],
        onChanged: (_) => onEdit(),
        decoration: const InputDecoration(labelText: 'Copies'),
      ),
      const SizedBox(height: 8),
      const Text(
        'Print the 300 DPI PNG at actual size (100%), not “fit to page”.',
      ),
    ],
  );

  Widget _number(TextEditingController controller, String label) => TextField(
    controller: controller,
    enabled: enabled,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    inputFormatters: [
      FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
      LengthLimitingTextInputFormatter(8),
    ],
    onChanged: (_) => onEdit(),
    decoration: InputDecoration(labelText: label, hintText: 'Example: 35'),
  );
}
