import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/strings.dart';
import '../ui/theme/app_theme.dart';
import '../ui/primitives/form_sheet.dart';

/// 桌面歌词常用高对比度预设色板（ARGB 不透明色值）
const List<int> kLyricsColorPresets = [
  0xFFFFFFFF,
  0xFF000000,
  0xFFFFEB3B,
  0xFFFFA726,
  0xFFFF4081,
  0xFFEF5350,
  0xFF7C4DFF,
  0xFF4F8EF7,
  0xFF00E5FF,
  0xFF3ECF9A,
];

/// 将 ARGB 整数格式化为 `#RRGGBB` 大写十六进制字符串（透明度由独立滑块控制）
String formatLyricsHex(int argb) =>
    '#${(argb & 0x00FFFFFF).toRadixString(16).toUpperCase().padLeft(6, '0')}';

/// 解析 `#RRGGBB` / `RRGGBB` / `#AARRGGBB` 字符串，统一规范为不透明 ARGB（`0xFFRRGGBB`）
int? parseLyricsHex(String input) {
  var hex = input.trim().replaceFirst('#', '');
  if (hex.length == 6) {
    hex = 'FF$hex';
  }
  if (hex.length != 8) return null;
  final parsed = int.tryParse(hex, radix: 16);
  if (parsed == null) return null;
  return 0xFF000000 | (parsed & 0x00FFFFFF);
}

int _opaqueColor(int argb) => 0xFF000000 | (argb & 0x00FFFFFF);

Palette _paletteOf(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? AppColors.dark
    : AppColors.light;

/// 设置页「字体颜色 / 描边颜色」行：预设圆点 + 自定义色板弹窗入口
class LyricsColorRow extends StatelessWidget {
  const LyricsColorRow({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    required this.onChanged,
    required this.previewTextColor,
    required this.previewOutlineColor,
    required this.previewOutlineWidth,
    required this.previewBold,
    this.editingOutline = false,
  });

  final IconData icon;
  final String label;
  final int value;
  final ValueChanged<int> onChanged;
  final int previewTextColor;
  final int previewOutlineColor;
  final double previewOutlineWidth;
  final bool previewBold;
  final bool editingOutline;

  Future<void> _openPicker(BuildContext context) async {
    final picked = await showLyricsColorPicker(
      context: context,
      title: label,
      initialColor: value,
      previewTextColor: previewTextColor,
      previewOutlineColor: previewOutlineColor,
      previewOutlineWidth: previewOutlineWidth,
      previewBold: previewBold,
      editingOutline: editingOutline,
    );
    if (picked != null) {
      onChanged(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _paletteOf(context);
    final opaqueValue = _opaqueColor(value);
    final isPreset = kLyricsColorPresets.contains(opaqueValue);

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Icon(icon, size: 17, color: p.accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: () => _openPicker(context),
                        borderRadius: BorderRadius.circular(8),
                        child: Ink(
                          height: 28,
                          padding: const EdgeInsets.symmetric(horizontal: 9),
                          decoration: BoxDecoration(
                            color: p.surface2,
                            border: Border.all(color: p.border),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 14,
                                height: 14,
                                decoration: BoxDecoration(
                                  color: Color(opaqueValue),
                                  shape: BoxShape.circle,
                                  border: Border.all(color: p.border),
                                ),
                              ),
                              const SizedBox(width: 7),
                              Text(
                                formatLyricsHex(opaqueValue),
                                style: TextStyle(
                                  fontSize: 12,
                                  color: p.muted,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(Icons.tune, size: 14, color: p.dim),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (final preset in kLyricsColorPresets)
                      _PresetSwatch(
                        colorValue: preset,
                        selected: opaqueValue == preset,
                        palette: p,
                        onTap: () => onChanged(preset),
                      ),
                    _CustomColorSwatch(
                      customColor: opaqueValue,
                      selected: !isPreset,
                      palette: p,
                      tooltip: context.l10n.lyricsColorCustom,
                      onTap: () => _openPicker(context),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PresetSwatch extends StatelessWidget {
  const _PresetSwatch({
    required this.colorValue,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  final int colorValue;
  final bool selected;
  final Palette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final swatchColor = Color(colorValue);
    final checkColor = swatchColor.computeLuminance() > 0.55
        ? const Color(0xFF17233D)
        : Colors.white;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 26,
        height: 26,
        padding: selected ? const EdgeInsets.all(2) : EdgeInsets.zero,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
            color: selected ? palette.accent : palette.border,
            width: selected ? 2 : 1,
          ),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: swatchColor,
            shape: BoxShape.circle,
            border: selected
                ? Border.all(color: palette.border, width: 0.75)
                : null,
          ),
          child: selected
              ? Center(child: Icon(Icons.check, size: 13, color: checkColor))
              : null,
        ),
      ),
    );
  }
}

class _CustomColorSwatch extends StatelessWidget {
  const _CustomColorSwatch({
    required this.customColor,
    required this.selected,
    required this.palette,
    required this.tooltip,
    required this.onTap,
  });

  final int customColor;
  final bool selected;
  final Palette palette;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fillColor = Color(customColor);
    final iconColor = selected
        ? (fillColor.computeLuminance() > 0.55
              ? const Color(0xFF17233D)
              : Colors.white)
        : palette.text;

    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 26,
          height: 26,
          padding: selected ? const EdgeInsets.all(2) : EdgeInsets.zero,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: selected ? palette.accent : palette.border,
              width: selected ? 2 : 1,
            ),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: selected ? fillColor : null,
              gradient: selected
                  ? null
                  : const SweepGradient(
                      colors: [
                        Color(0xFFFF5252),
                        Color(0xFFFFD740),
                        Color(0xFF69F0AE),
                        Color(0xFF40C4FF),
                        Color(0xFF7C4DFF),
                        Color(0xFFFF4081),
                        Color(0xFFFF5252),
                      ],
                    ),
              border: selected
                  ? Border.all(color: palette.border, width: 0.75)
                  : null,
            ),
            child: Center(
              child: selected
                  ? Icon(Icons.colorize_outlined, size: 13, color: iconColor)
                  : Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        color: palette.surface2,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.colorize_outlined,
                        size: 12,
                        color: iconColor,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 打开桌面歌词自定义 HSV 选色弹窗，返回用户确认后的 ARGB 色值
Future<int?> showLyricsColorPicker({
  required BuildContext context,
  required String title,
  required int initialColor,
  required int previewTextColor,
  required int previewOutlineColor,
  required double previewOutlineWidth,
  required bool previewBold,
  bool editingOutline = false,
}) {
  return showDialog<int>(
    context: context,
    builder: (_) => _LyricsColorPickerDialog(
      title: title,
      initialColor: initialColor,
      previewTextColor: previewTextColor,
      previewOutlineColor: previewOutlineColor,
      previewOutlineWidth: previewOutlineWidth,
      previewBold: previewBold,
      editingOutline: editingOutline,
    ),
  );
}

class _LyricsColorPickerDialog extends StatefulWidget {
  const _LyricsColorPickerDialog({
    required this.title,
    required this.initialColor,
    required this.previewTextColor,
    required this.previewOutlineColor,
    required this.previewOutlineWidth,
    required this.previewBold,
    required this.editingOutline,
  });

  final String title;
  final int initialColor;
  final int previewTextColor;
  final int previewOutlineColor;
  final double previewOutlineWidth;
  final bool previewBold;
  final bool editingOutline;

  @override
  State<_LyricsColorPickerDialog> createState() =>
      _LyricsColorPickerDialogState();
}

class _LyricsColorPickerDialogState extends State<_LyricsColorPickerDialog> {
  // 独立保留色相/饱和度/明度，避免拖到纯黑或纯白时色相被重置为 0
  late double _hue;
  late double _saturation;
  late double _value;
  late final TextEditingController _hexCtrl;

  @override
  void initState() {
    super.initState();
    final initial = _opaqueColor(widget.initialColor);
    final hsv = HSVColor.fromColor(Color(initial));
    _hue = hsv.hue;
    _saturation = hsv.saturation;
    _value = hsv.value;
    _hexCtrl = TextEditingController(text: formatLyricsHex(initial));
  }

  @override
  void dispose() {
    _hexCtrl.dispose();
    super.dispose();
  }

  Color get _currentColor =>
      HSVColor.fromAHSV(1.0, _hue, _saturation, _value).toColor();

  int get _currentArgb => _opaqueColor(_currentColor.toARGB32());

  void _syncHexField() {
    final next = formatLyricsHex(_currentArgb);
    if (_hexCtrl.text != next) {
      _hexCtrl.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
    }
  }

  void _updateSv(Offset localPosition, Size boxSize) {
    final s = (localPosition.dx / boxSize.width).clamp(0.0, 1.0);
    final v = 1.0 - (localPosition.dy / boxSize.height).clamp(0.0, 1.0);
    setState(() {
      _saturation = s;
      _value = v;
      _syncHexField();
    });
  }

  void _updateHue(Offset localPosition, double width) {
    final h = ((localPosition.dx / width).clamp(0.0, 1.0) * 360.0).clamp(
      0.0,
      360.0,
    );
    setState(() {
      _hue = h;
      _syncHexField();
    });
  }

  void _onHexChanged(String text) {
    final parsed = parseLyricsHex(text);
    if (parsed == null) return;
    final hsv = HSVColor.fromColor(Color(parsed));
    setState(() {
      if (hsv.saturation > 0.001) {
        _hue = hsv.hue;
      }
      _saturation = hsv.saturation;
      _value = hsv.value;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = _paletteOf(context);
    final currentColor = _currentColor;
    final textColor = widget.editingOutline
        ? Color(_opaqueColor(widget.previewTextColor))
        : currentColor;
    final outlineColor = widget.editingOutline
        ? currentColor
        : Color(_opaqueColor(widget.previewOutlineColor));
    final sample = context.l10n.lyricsColorPreviewSample;
    final weight = widget.previewBold ? FontWeight.w700 : FontWeight.w400;

    return Dialog(
      backgroundColor: p.surface,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: p.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close, size: 18, color: p.dim),
                    visualDensity: VisualDensity.compact,
                    tooltip: context.l10n.cancel,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              // 桌面歌词实时样式预览
              Container(
                height: 56,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [p.stageTop, p.stageBottom],
                  ),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: p.border),
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    if (widget.previewOutlineWidth > 0)
                      Text(
                        sample,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: weight,
                          foreground: Paint()
                            ..style = PaintingStyle.stroke
                            ..strokeWidth = widget.previewOutlineWidth * 2
                            ..strokeJoin = StrokeJoin.round
                            ..color = outlineColor,
                        ),
                      ),
                    Text(
                      sample,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: weight,
                        color: textColor,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              // 二维饱和度/明度面板
              SizedBox(
                height: 156,
                child: LayoutBuilder(
                  builder: (_, constraints) {
                    final boxSize = Size(constraints.maxWidth, 156);
                    final pureHue = HSVColor.fromAHSV(1.0, _hue, 1.0, 1.0).toColor();
                    final thumbLeft = (_saturation * boxSize.width - 9).clamp(
                      -3.0,
                      boxSize.width - 15.0,
                    );
                    final thumbTop = ((1.0 - _value) * boxSize.height - 9)
                        .clamp(-3.0, boxSize.height - 15.0);
                    return GestureDetector(
                      onTapDown: (d) => _updateSv(d.localPosition, boxSize),
                      onPanDown: (d) => _updateSv(d.localPosition, boxSize),
                      onPanUpdate: (d) => _updateSv(d.localPosition, boxSize),
                      child: Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: p.border),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(11),
                          child: Stack(
                            children: [
                              Positioned.fill(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      colors: [Colors.white, pureHue],
                                    ),
                                  ),
                                ),
                              ),
                              const Positioned.fill(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        Colors.transparent,
                                        Colors.black,
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              Positioned(
                                left: thumbLeft,
                                top: thumbTop,
                                child: _PickerThumb(color: currentColor),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              // 色相条
              SizedBox(
                height: 22,
                child: LayoutBuilder(
                  builder: (_, constraints) {
                    final width = constraints.maxWidth;
                    final hueColor = HSVColor.fromAHSV(
                      1.0,
                      _hue,
                      1.0,
                      1.0,
                    ).toColor();
                    final thumbLeft = ((_hue / 360.0) * width - 9).clamp(
                      0.0,
                      width - 18.0,
                    );
                    return GestureDetector(
                      onTapDown: (d) => _updateHue(d.localPosition, width),
                      onPanDown: (d) => _updateHue(d.localPosition, width),
                      onPanUpdate: (d) => _updateHue(d.localPosition, width),
                      child: Stack(
                        alignment: Alignment.centerLeft,
                        children: [
                          Container(
                            height: 14,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: p.border, width: 0.75),
                              gradient: const LinearGradient(
                                colors: [
                                  Color(0xFFFF0000),
                                  Color(0xFFFFFF00),
                                  Color(0xFF00FF00),
                                  Color(0xFF00FFFF),
                                  Color(0xFF0000FF),
                                  Color(0xFFFF00FF),
                                  Color(0xFFFF0000),
                                ],
                              ),
                            ),
                          ),
                          Positioned(
                            left: thumbLeft,
                            child: _PickerThumb(color: hueColor),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 14),
              // 十六进制输入框
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: currentColor,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: p.border),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _hexCtrl,
                      onChanged: _onHexChanged,
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'[#0-9a-fA-F]')),
                        LengthLimitingTextInputFormatter(9),
                      ],
                      style: TextStyle(
                        fontSize: 13,
                        color: p.text,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                      decoration: InputDecoration(
                        hintText: '#RRGGBB',
                        hintStyle: TextStyle(fontSize: 12.5, color: p.dim),
                        isDense: true,
                        filled: true,
                        fillColor: p.surface2,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(11),
                          borderSide: BorderSide(color: p.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(11),
                          borderSide: BorderSide(color: p.border),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(11),
                          borderSide: BorderSide(color: p.accent),
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: TextButton.styleFrom(
                      foregroundColor: p.muted,
                      textStyle: const TextStyle(
                        fontFamily: kAppFontFamily,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    child: Text(context.l10n.cancel),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: () => Navigator.of(context).pop(_currentArgb),
                    style: formSheetActionStyle(p).copyWith(
                      padding: const WidgetStatePropertyAll(
                        EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                      ),
                      textStyle: const WidgetStatePropertyAll(
                        TextStyle(
                          fontFamily: kAppFontFamily,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    child: Text(context.l10n.confirm),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PickerThumb extends StatelessWidget {
  const _PickerThumb({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 2.5),
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 4,
            offset: Offset(0, 1),
          ),
        ],
      ),
    );
  }
}
