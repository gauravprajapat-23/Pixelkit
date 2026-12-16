import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'geometry_engine.dart';

typedef _Ratio = ({int x, int y});

const _ratios = <String, _Ratio?>{
  'Free': null,
  '1:1': (x: 1, y: 1),
  '4:3': (x: 4, y: 3),
  '3:2': (x: 3, y: 2),
  '16:9': (x: 16, y: 9),
  '9:16': (x: 9, y: 16),
};

class CropControls extends StatefulWidget {
  const CropControls({
    super.key,
    required this.preview,
    required this.enabled,
    required this.onChanged,
  });

  final GeometryPreview preview;
  final bool enabled;
  final ValueChanged<GeometryCrop?> onChanged;

  @override
  State<CropControls> createState() => _CropControlsState();
}

class _CropControlsState extends State<CropControls> {
  late GeometryCrop _crop = GeometryCrop(
    x: 0,
    y: 0,
    width: _width,
    height: _height,
  );
  late final _left = TextEditingController(text: '0');
  late final _top = TextEditingController(text: '0');
  late final _outputWidth = TextEditingController(text: '$_width');
  late final _outputHeight = TextEditingController(text: '$_height');
  String _preset = 'Free';
  String? _problem;
  Offset? _start;
  GeometryCrop? _base;
  bool _resize = false;

  int get _width => widget.preview.sourceWidth;
  int get _height => widget.preview.sourceHeight;

  @override
  void dispose() {
    _left.dispose();
    _top.dispose();
    _outputWidth.dispose();
    _outputHeight.dispose();
    super.dispose();
  }

  void _apply(GeometryCrop next, {bool sync = true}) {
    setState(() {
      _crop = next;
      _problem = null;
      if (sync) {
        _left.text = next.x.toString();
        _top.text = next.y.toString();
        _outputWidth.text = next.width.toString();
        _outputHeight.text = next.height.toString();
      }
    });
    widget.onChanged(next);
  }

  void _select(String name) {
    final ratio = _ratios[name];
    setState(() => _preset = name);
    if (ratio == null) {
      _apply(_crop);
      return;
    }
    final factor = math.min(_width ~/ ratio.x, _height ~/ ratio.y);
    if (factor == 0) {
      setState(() => _problem = 'This image is too small for that ratio.');
      widget.onChanged(null);
      return;
    }
    final w = factor * ratio.x;
    final h = factor * ratio.y;
    _apply(
      GeometryCrop(
        x: (_width - w) ~/ 2,
        y: (_height - h) ~/ 2,
        width: w,
        height: h,
      ),
    );
  }

  void _manualEdit() {
    final x = int.tryParse(_left.text);
    final y = int.tryParse(_top.text);
    final w = int.tryParse(_outputWidth.text);
    final h = int.tryParse(_outputHeight.text);
    if (x == null ||
        y == null ||
        w == null ||
        h == null ||
        w < 1 ||
        h < 1 ||
        x + w > _width ||
        y + h > _height) {
      setState(() {
        _preset = 'Free';
        _problem = 'Enter bounds inside the original image, at least 1 × 1 px.';
      });
      widget.onChanged(null);
      return;
    }
    setState(() => _preset = 'Free');
    _apply(GeometryCrop(x: x, y: y, width: w, height: h), sync: false);
  }

  void _begin(DragStartDetails details, Rect touchArea, Rect frame) {
    final imagePosition = details.localPosition + touchArea.topLeft;
    _resize = (imagePosition - frame.bottomRight).distance <= 32;
    _start = details.globalPosition;
    _base = _crop;
  }

  void _endDrag() {
    _start = null;
    _base = null;
  }

  void _drag(DragUpdateDetails details, Size area) {
    final start = _start;
    final base = _base;
    if (start == null || base == null) return;
    // A move can reposition the gesture overlay during the same drag. Global
    // coordinates keep the two-axis delta stable while it moves.
    final change = details.globalPosition - start;
    final dx = (change.dx * _width / area.width).round();
    final dy = (change.dy * _height / area.height).round();
    if (!_resize) {
      _apply(
        GeometryCrop(
          x: (base.x + dx).clamp(0, _width - base.width),
          y: (base.y + dy).clamp(0, _height - base.height),
          width: base.width,
          height: base.height,
        ),
      );
      return;
    }
    var w = (base.width + dx).clamp(1, _width - base.x);
    var h = (base.height + dy).clamp(1, _height - base.y);
    final ratio = _ratios[_preset];
    if (ratio != null) {
      final max = math.min(
        (_width - base.x) ~/ ratio.x,
        (_height - base.y) ~/ ratio.y,
      );
      if (max < 1) return;
      final factor = (dx.abs() >= dy.abs() ? w / ratio.x : h / ratio.y)
          .round()
          .clamp(1, max);
      w = factor * ratio.x;
      h = factor * ratio.y;
    }
    _apply(GeometryCrop(x: base.x, y: base.y, width: w, height: h));
  }

  Rect _scaledRect(Size canvas) => Rect.fromLTWH(
    _crop.x / _width * canvas.width,
    _crop.y / _height * canvas.height,
    _crop.width / _width * canvas.width,
    _crop.height / _height * canvas.height,
  );

  Widget _field(String label, TextEditingController controller) => TextField(
    controller: controller,
    enabled: widget.enabled,
    keyboardType: TextInputType.number,
    inputFormatters: [
      FilteringTextInputFormatter.digitsOnly,
      LengthLimitingTextInputFormatter(5),
    ],
    onChanged: (_) => _manualEdit(),
    decoration: InputDecoration(labelText: label),
  );

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final scale = math.min(
              constraints.maxWidth / _width,
              290 / _height,
            );
            final area = Size(_width * scale, _height * scale);
            final frame = _scaledRect(area);
            final touchArea = frame.inflate(18).intersect(Offset.zero & area);
            return Center(
              child: SizedBox.fromSize(
                key: const ValueKey('crop-gesture-region'),
                size: area,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.memory(
                      widget.preview.pngBytes,
                      fit: BoxFit.fill,
                      semanticLabel: 'Original image with crop selection',
                    ),
                    CustomPaint(painter: _CropGuide(frame)),
                    if (widget.enabled)
                      Positioned.fromRect(
                        rect: touchArea,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          excludeFromSemantics: true,
                          dragStartBehavior: DragStartBehavior.down,
                          // Match the page's vertical-drag threshold inside
                          // the frame; blank margins still scroll normally.
                          onVerticalDragStart: (d) =>
                              _begin(d, touchArea, frame),
                          onVerticalDragUpdate: (d) => _drag(d, area),
                          onVerticalDragEnd: (_) => _endDrag(),
                          onVerticalDragCancel: _endDrag,
                          onHorizontalDragStart: (d) =>
                              _begin(d, touchArea, frame),
                          onHorizontalDragUpdate: (d) => _drag(d, area),
                          onHorizontalDragEnd: (_) => _endDrag(),
                          onHorizontalDragCancel: _endDrag,
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 8),
        const Text(
          'Drag the frame to move it or its lower-right handle to resize. '
          'Swipe outside the frame to scroll, or enter exact bounds below.',
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final name in _ratios.keys)
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
                child: ChoiceChip(
                  label: Text(name),
                  selected: name == _preset,
                  onSelected: widget.enabled ? (_) => _select(name) : null,
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        _field('Left (px)', _left),
        const SizedBox(height: 8),
        _field('Top (px)', _top),
        const SizedBox(height: 8),
        _field('Crop width (px)', _outputWidth),
        const SizedBox(height: 8),
        _field('Crop height (px)', _outputHeight),
        if (_problem != null)
          Semantics(liveRegion: true, child: Text(_problem!)),
      ],
    );
  }
}

class _CropGuide extends CustomPainter {
  _CropGuide(this.box);
  final Rect box;

  @override
  void paint(Canvas canvas, Size size) {
    final dim = Path.combine(
      PathOperation.difference,
      Path()..addRect(Offset.zero & size),
      Path()..addRect(box),
    );
    canvas.drawPath(dim, Paint()..color = const Color(0x99000000));
    canvas.drawRect(
      box.deflate(1),
      Paint()
        ..color = const Color(0xfff5f2ff)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
    final handle = Offset(
      box.right.clamp(
        math.min(6.0, size.width / 2),
        math.max(size.width - 6, size.width / 2),
      ),
      box.bottom.clamp(
        math.min(6.0, size.height / 2),
        math.max(size.height - 6, size.height / 2),
      ),
    );
    canvas.drawCircle(handle, 5, Paint()..color = const Color(0xffffffff));
  }

  @override
  bool shouldRepaint(covariant _CropGuide oldDelegate) =>
      oldDelegate.box != box;
}

class RotationControls extends StatelessWidget {
  const RotationControls({
    super.key,
    required this.preview,
    required this.value,
    required this.enabled,
    required this.onChanged,
  });

  final GeometryPreview preview;
  final GeometryRotation value;
  final bool enabled;
  final ValueChanged<GeometryRotation> onChanged;

  GeometryRotation _next({int? turns, bool? horizontal, bool? vertical}) =>
      GeometryRotation(
        quarterTurns: turns ?? value.quarterTurns,
        flipHorizontal: horizontal ?? value.flipHorizontal,
        flipVertical: vertical ?? value.flipVertical,
      );

  @override
  Widget build(BuildContext context) {
    final sideways = value.quarterTurns.isOdd;
    final w = sideways ? preview.sourceHeight : preview.sourceWidth;
    final h = sideways ? preview.sourceWidth : preview.sourceHeight;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final scale = math.min(constraints.maxWidth / w, 290 / h);
            return Center(
              child: SizedBox(
                width: w * scale,
                height: h * scale,
                child: Transform.flip(
                  flipX: value.flipHorizontal,
                  flipY: value.flipVertical,
                  child: RotatedBox(
                    quarterTurns: value.quarterTurns,
                    child: Image.memory(
                      preview.pngBytes,
                      fit: BoxFit.fill,
                      semanticLabel: 'Rotated and mirrored preview',
                    ),
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 8),
        Text('Preview · ${value.quarterTurns * 90}° · $w × $h px'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton(
              onPressed: !enabled
                  ? null
                  : () => onChanged(_next(turns: (value.quarterTurns + 3) % 4)),
              child: const Text('Rotate left 90°'),
            ),
            OutlinedButton(
              onPressed: !enabled
                  ? null
                  : () => onChanged(_next(turns: (value.quarterTurns + 1) % 4)),
              child: const Text('Rotate right 90°'),
            ),
          ],
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Flip horizontally'),
          value: value.flipHorizontal,
          onChanged: enabled ? (v) => onChanged(_next(horizontal: v)) : null,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Flip vertically'),
          value: value.flipVertical,
          onChanged: enabled ? (v) => onChanged(_next(vertical: v)) : null,
        ),
      ],
    );
  }
}
