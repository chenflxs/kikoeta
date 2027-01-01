import 'dart:async';

import 'package:flutter/material.dart';

import '../data.dart';
import '../l10n/strings.dart';
import '../services/audio_effects.dart';
import '../services/player_service.dart';
import '../services/sleep_timer.dart';
import '../ui/interaction/smooth_scroll.dart';
import '../ui/primitives/form_sheet.dart';
import '../ui/primitives/pill.dart';
import '../ui/theme/app_theme.dart';
import '../widgets/eq_response_chart.dart';

Palette _p(BuildContext c) => Theme.of(c).brightness == Brightness.dark
    ? AppColors.dark
    : AppColors.light;

String _eqPresetLabel(BuildContext context, EqPresetId id) {
  final l10n = context.l10n;
  return switch (id) {
    EqPresetId.flat => l10n.eqPresetFlat,
    EqPresetId.earLicking => l10n.eqPresetEarLicking,
    EqPresetId.closeVoice => l10n.eqPresetCloseVoice,
    EqPresetId.warmSleep => l10n.eqPresetWarmSleep,
    EqPresetId.deEss => l10n.eqPresetDeEss,
    EqPresetId.triggerDetail => l10n.eqPresetTriggerDetail,
    EqPresetId.vintageDenoise => l10n.eqPresetVintageDenoise,
  };
}

String _eqPresetDesc(BuildContext context, EqPresetId id) {
  final l10n = context.l10n;
  return switch (id) {
    EqPresetId.flat => l10n.eqPresetFlatDesc,
    EqPresetId.earLicking => l10n.eqPresetEarLickingDesc,
    EqPresetId.closeVoice => l10n.eqPresetCloseVoiceDesc,
    EqPresetId.warmSleep => l10n.eqPresetWarmSleepDesc,
    EqPresetId.deEss => l10n.eqPresetDeEssDesc,
    EqPresetId.triggerDetail => l10n.eqPresetTriggerDetailDesc,
    EqPresetId.vintageDenoise => l10n.eqPresetVintageDenoiseDesc,
  };
}

String _eqIntensityLabel(BuildContext context, EqIntensity intensity) {
  final l10n = context.l10n;
  return switch (intensity) {
    EqIntensity.light => l10n.eqIntensityLight,
    EqIntensity.standard => l10n.eqIntensityStandard,
    EqIntensity.rich => l10n.eqIntensityRich,
  };
}

/// Bipolar slider track that fills outward from the center (0 dB).
class _BipolarEqSliderTrackShape extends SliderTrackShape {
  final Color activeColor;
  final Color inactiveColor;
  final Color zeroMarkColor;

  const _BipolarEqSliderTrackShape({
    required this.activeColor,
    required this.inactiveColor,
    required this.zeroMarkColor,
  });

  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) {
    final trackHeight = sliderTheme.trackHeight ?? 3.0;
    const horizontalPad = 8.0;
    final trackLeft = offset.dx + horizontalPad;
    final trackTop = offset.dy + (parentBox.size.height - trackHeight) / 2;
    final trackWidth = parentBox.size.width - horizontalPad * 2;
    return Rect.fromLTWH(
      trackLeft,
      trackTop,
      trackWidth > 0 ? trackWidth : 0,
      trackHeight,
    );
  }

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isEnabled = false,
    bool isDiscrete = false,
    required TextDirection textDirection,
  }) {
    final canvas = context.canvas;
    final rect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    if (rect.width <= 0) return;

    final radius = Radius.circular(rect.height / 2);
    final bgPaint = Paint()..color = inactiveColor;
    canvas.drawRRect(RRect.fromRectAndRadius(rect, radius), bgPaint);

    // Subtle 0 dB tick perpendicular to the track center.
    final centerX = rect.center.dx;
    final markPaint = Paint()
      ..color = zeroMarkColor
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(centerX, rect.top - 3.5),
      Offset(centerX, rect.bottom + 3.5),
      markPaint,
    );

    // Highlight from 0 dB center outward toward the thumb.
    final clampedX = thumbCenter.dx.clamp(rect.left, rect.right);
    if ((clampedX - centerX).abs() >= 0.5) {
      final activeRect = Rect.fromLTRB(
        clampedX < centerX ? clampedX : centerX,
        rect.top,
        clampedX < centerX ? centerX : clampedX,
        rect.bottom,
      );
      final activePaint = Paint()..color = activeColor;
      canvas.drawRRect(
        RRect.fromRectAndRadius(activeRect, radius),
        activePaint,
      );
    }
  }
}

/// Custom clean thumb without Material's dark shadow ring.
class _EqSliderThumbShape extends SliderComponentShape {
  final double radius;
  final Color borderColor;

  const _EqSliderThumbShape({
    this.radius = 5.5,
    required this.borderColor,
  });

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) =>
      Size.fromRadius(radius);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final canvas = context.canvas;
    final fillColor = sliderTheme.thumbColor ?? const Color(0xFF4F8EF7);

    // Subtle soft drop shadow matching the app's floating controls.
    canvas.drawCircle(
      center + const Offset(0, 1.0),
      radius + 0.5,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.16)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.0),
    );
    // Clean white/surface outer ring for crisp contrast against the track.
    canvas.drawCircle(
      center,
      radius + 1.5,
      Paint()..color = borderColor,
    );
    // Solid accent dot inside.
    canvas.drawCircle(
      center,
      radius,
      Paint()..color = fillColor,
    );
  }
}

/// Compact segmented control for light / standard / rich preset intensity.
class _EqIntensitySegmented extends StatelessWidget {
  final EqIntensity selected;
  final ValueChanged<EqIntensity> onSelected;
  final Palette palette;

  const _EqIntensitySegmented({
    required this.selected,
    required this.onSelected,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: palette.surface2,
        border: Border.all(color: palette.line),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final intensity in EqIntensity.values)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onSelected(intensity),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: selected == intensity
                      ? palette.accent
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  _eqIntensityLabel(context, intensity),
                  style: TextStyle(
                    fontFamily: kAppFontFamily,
                    fontSize: 11.5,
                    fontWeight: selected == intensity
                        ? FontWeight.w600
                        : FontWeight.w500,
                    color: selected == intensity
                        ? Colors.white
                        : palette.muted,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ---------------- 均衡器 ----------------
Future<void> showEqSheet(
  BuildContext context,
  AppState app, {
  void Function({required bool enabled, required List<double> gains})? onApply,
}) {
  void apply({required bool enabled, required List<double> gains}) {
    if (onApply != null) {
      onApply(enabled: enabled, gains: gains);
    } else {
      AppPlayer.instance.applyEqualizer(enabled: enabled, gains: gains);
    }
  }

  Future<void> promptSaveCustomPreset(
    BuildContext ctx,
    StateSetter setSheet,
    String? initialName,
  ) async {
    final p = _p(ctx);
    final ctrl = TextEditingController(text: initialName ?? '');
    final name = await showDialog<String>(
      context: ctx,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(
          dialogCtx.l10n.eqSavePresetTitle,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: ctrl,
              autofocus: true,
              maxLength: 24,
              decoration: InputDecoration(
                hintText: dialogCtx.l10n.eqSavePresetHint,
                hintStyle: TextStyle(fontSize: 13, color: p.dim),
                filled: true,
                fillColor: p.surface2,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(11),
                  borderSide: BorderSide(color: p.line),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(11),
                  borderSide: BorderSide(color: p.line),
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
              textInputAction: TextInputAction.done,
              onSubmitted: (value) =>
                  Navigator.of(dialogCtx).pop(value.trim()),
            ),
            const SizedBox(height: 4),
            Text(
              dialogCtx.l10n.eqSavePresetOverwriteHint,
              style: TextStyle(fontSize: 11.5, color: p.dim),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: Text(dialogCtx.l10n.cancel),
          ),
          ElevatedButton(
            style: formSheetActionStyle(p).copyWith(
              padding: const WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              ),
            ),
            onPressed: () => Navigator.of(dialogCtx).pop(ctrl.text.trim()),
            child: Text(dialogCtx.l10n.save),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (name == null || name.isEmpty) return;
    app.saveCustomEqPreset(name, List<double>.from(app.eqGains));
    if (ctx.mounted) setSheet(() {});
  }

  Future<void> promptDeleteCustomPreset(
    BuildContext ctx,
    StateSetter setSheet,
    CustomEqPreset preset,
  ) async {
    final p = _p(ctx);
    final confirmed = await showDialog<bool>(
      context: ctx,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(
          dialogCtx.l10n.eqDeletePresetTitle,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        content: Text(
          dialogCtx.l10n.eqDeletePresetConfirm(preset.name),
          style: TextStyle(fontSize: 13, color: p.muted),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: Text(dialogCtx.l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: TextButton.styleFrom(foregroundColor: p.red),
            child: Text(dialogCtx.l10n.delete),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    app.deleteCustomEqPreset(preset.name);
    if (ctx.mounted) setSheet(() {});
  }

  final screenWidth = MediaQuery.sizeOf(context).width;
  final initialWide = screenWidth >= 640;

  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    constraints: BoxConstraints(maxWidth: initialWide ? 820 : 560),
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) {
        final brightness = Theme.of(ctx).brightness;
        final isDark = brightness == Brightness.dark;
        final p = _p(ctx);
        final size = MediaQuery.sizeOf(ctx);
        final isWide = size.width >= 640;

        final builtInMatch = matchEqPreset(app.eqGains);
        final matchedCustom = builtInMatch == null
            ? matchCustomEqPreset(app.eqGains, app.eqCustomPresets)
            : null;
        final matchedBuiltInPreset = builtInMatch == null
            ? null
            : builtInEqPresets.firstWhere(
                (preset) => preset.id == builtInMatch.presetId,
              );
        final description = builtInMatch != null
            ? _eqPresetDesc(ctx, builtInMatch.presetId)
            : matchedCustom != null
            ? ctx.l10n.eqCustomPresetActiveDesc(matchedCustom.name)
            : ctx.l10n.eqCustomCurveDesc;

        void selectGains(List<double> gains) {
          if (!app.eqOn) {
            app.setEqOn(true);
          }
          app.setEqGains(gains);
          apply(enabled: app.eqOn, gains: app.eqGains);
          setSheet(() {});
        }

        final activeColor = app.eqOn ? p.accent : p.dim;
        final isDarkTrack = isDark ? p.surface3 : p.track.withValues(alpha: 0.45);
        final sliderTheme = SliderThemeData(
          trackHeight: 3.0,
          trackShape: _BipolarEqSliderTrackShape(
            activeColor: activeColor,
            inactiveColor: isDarkTrack,
            zeroMarkColor: p.dim.withValues(alpha: isDark ? 0.55 : 0.45),
          ),
          thumbShape: _EqSliderThumbShape(
            radius: 5.0,
            borderColor: p.surface,
          ),
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 11.0),
          tickMarkShape: SliderTickMarkShape.noTickMark,
          thumbColor: activeColor,
          overlayColor: activeColor.withValues(alpha: 0.16),
          activeTrackColor: activeColor,
          inactiveTrackColor: isDarkTrack,
        );

        final header = Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    ctx.l10n.equalizer,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    ctx.l10n.sheetsShowEqSheetSub,
                    style: TextStyle(fontSize: 11.5, color: p.muted),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: app.eqOn
                    ? p.green.withValues(alpha: isDark ? 0.16 : 0.12)
                    : p.surface2,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                app.eqOn
                    ? ctx.l10n.sheetsShowEqSheetText2
                    : ctx.l10n.sheetsShowEqSheetText,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: app.eqOn ? p.green : p.dim,
                ),
              ),
            ),
            const SizedBox(width: 4),
            Transform.scale(
              scale: 0.86,
              alignment: Alignment.centerRight,
              child: Switch(
                value: app.eqOn,
                activeTrackColor: p.accent,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onChanged: (v) {
                  app.setEqOn(v);
                  apply(enabled: app.eqOn, gains: app.eqGains);
                  setSheet(() {});
                },
              ),
            ),
          ],
        );

        final consoleCard = Container(
          decoration: BoxDecoration(
            color: p.surface2,
            border: Border.all(color: p.line),
            borderRadius: BorderRadius.circular(14),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              EqResponseChart(
                gains: app.eqGains,
                enabled: app.eqOn,
                height: isWide ? 96 : 92,
                framed: false,
              ),
              Divider(height: 1, thickness: 1, color: p.line),
              Padding(
                padding: EdgeInsets.fromLTRB(6, isWide ? 10 : 12, 6, 10),
                child: SizedBox(
                  height: isWide ? 154 : 162,
                  child: SliderTheme(
                    data: sliderTheme,
                    child: Row(
                      children: List.generate(eqBandLabels.length, (i) {
                        final gain = app.eqGains[i].clamp(eqMinGain, eqMaxGain);
                        final isNonZero = gain.abs() >= 0.05;
                        return Expanded(
                          child: Column(
                            children: [
                              Text(
                                '${gain > 0 ? '+' : ''}${gain.toStringAsFixed(1)}',
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: isNonZero
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                  color: isNonZero ? p.text : p.dim,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              Expanded(
                                child: RotatedBox(
                                  quarterTurns: 3,
                                  child: Slider(
                                    value: gain,
                                    min: eqMinGain,
                                    max: eqMaxGain,
                                    divisions: 48,
                                    onChanged: (v) {
                                      app.eqGains[i] = v;
                                      app.notify();
                                      apply(
                                        enabled: app.eqOn,
                                        gains: app.eqGains,
                                      );
                                      setSheet(() {});
                                    },
                                    onChangeEnd: (_) =>
                                        app.setEqGains(app.eqGains),
                                  ),
                                ),
                              ),
                              Text(
                                eqBandLabels[i],
                                style: TextStyle(
                                  fontSize: 9.5,
                                  color: p.muted,
                                ),
                              ),
                            ],
                          ),
                        );
                      }),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );

        final presetSection = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
                children: [
                  for (final preset in builtInEqPresets)
                    Pill(
                      label: _eqPresetLabel(ctx, preset.id),
                      selected: builtInMatch?.presetId == preset.id,
                      onTap: () => selectGains(
                        scaleEqGains(preset.gains, EqIntensity.standard),
                      ),
                    ),
                ],
            ),
            const SizedBox(height: 8),
            Text(
              description,
              style: TextStyle(fontSize: 11.5, color: p.muted, height: 1.35),
            ),
            if (matchedBuiltInPreset != null &&
                matchedBuiltInPreset.id != EqPresetId.flat) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  Text(
                    ctx.l10n.eqIntensityLabel,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: p.muted,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: _EqIntensitySegmented(
                      selected:
                          builtInMatch?.intensity ?? EqIntensity.standard,
                      palette: p,
                      onSelected: (intensity) => selectGains(
                        scaleEqGains(matchedBuiltInPreset.gains, intensity),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        );

        final customSection = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Text(
                  ctx.l10n.eqCustomPresetsLabel,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: p.muted,
                  ),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: () => promptSaveCustomPreset(
                    ctx,
                    setSheet,
                    matchedCustom?.name,
                  ),
                  style: TextButton.styleFrom(
                    foregroundColor: p.accent,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    textStyle: const TextStyle(
                      fontFamily: kAppFontFamily,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  icon: const Icon(Icons.add, size: 15),
                  label: Text(ctx.l10n.eqSavePreset),
                ),
              ],
            ),
            if (app.eqCustomPresets.isNotEmpty) ...[
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in app.eqCustomPresets)
                    Pill(
                      label: preset.name,
                      selected: matchedCustom?.name == preset.name,
                      onTap: () =>
                          selectGains(List<double>.from(preset.gains)),
                      trailing: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () =>
                            promptDeleteCustomPreset(ctx, setSheet, preset),
                        child: Icon(
                          Icons.close,
                          size: 13.5,
                          color: matchedCustom?.name == preset.name
                              ? Colors.white.withValues(alpha: 0.9)
                              : p.dim,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        );

        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: size.height * 0.9),
            child: SmoothSingleChildScrollView(
              padding: EdgeInsets.fromLTRB(18, 8, 18, isWide ? 16 : 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: p.surface3,
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                  SizedBox(height: isWide ? 10 : 12),
                  header,
                  SizedBox(height: isWide ? 12 : 14),
                  if (isWide)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          flex: 5,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              presetSection,
                              const SizedBox(height: 14),
                              customSection,
                            ],
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          flex: 6,
                          child: consoleCard,
                        ),
                      ],
                    )
                  else ...[
                    consoleCard,
                    const SizedBox(height: 14),
                    presetSection,
                    const SizedBox(height: 12),
                    customSection,
                  ],
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

// ---------------- 倍速 / 声道 ----------------
Future<void> showPlaybackSpeedSheet(BuildContext context, AppState app) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => ListenableBuilder(
      listenable: app,
      builder: (ctx, _) => formSheet(
        context: ctx,
        title: ctx.l10n.playbackSpeed,
        sub: ctx.l10n.playbackSpeedDescription,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final rate in playbackRatePresets)
                Pill(
                  label:
                      '${rate == rate.roundToDouble() ? rate.toInt() : rate}×',
                  selected: app.playbackRate == rate,
                  onTap: () => app.setPlaybackRate(rate),
                ),
            ],
          ),
        ],
      ),
    ),
  );
}

Future<void> showAudioToolsSheet(
  BuildContext context,
  AppState app, {
  int? loopStartMs,
  int? loopEndMs,
  int? Function(String point)? onSetLoop,
  VoidCallback? onStartLoop,
  VoidCallback? onClearLoop,
}) {
  var start = loopStartMs;
  var end = loopEndMs;
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) {
        final p = _p(ctx);
        final a = start;
        final b = end;
        final hasPoints = a != null && b != null;
        final invalidRange = hasPoints && b <= a;
        return formSheet(
          context: ctx,
          title: ctx.l10n.audioTools,
          sub: ctx.l10n.audioToolsSub,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final mode in AudioChannelMode.values)
                  Pill(
                    label: switch (mode) {
                      AudioChannelMode.stereo => ctx.l10n.audioChannelsOriginal,
                      AudioChannelMode.swap => ctx.l10n.audioChannelsSwap,
                      AudioChannelMode.mono => ctx.l10n.audioChannelsMerge,
                    },
                    selected: app.audioChannelMode == mode,
                    onTap: () {
                      app.setAudioChannelMode(mode);
                      setSheet(() {});
                    },
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Icon(Icons.shield_outlined, size: 17, color: p.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        ctx.l10n.playerLimiterLabel,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        ctx.l10n.playerLimiterHint,
                        style: TextStyle(fontSize: 11, color: p.dim),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: app.limiterOn,
                  activeTrackColor: p.accent,
                  onChanged: (v) {
                    app.setLimiterOn(v);
                    unawaited(AppPlayer.instance.setVolumeMax(app.volumeMax));
                    unawaited(AppPlayer.instance.player.setVolume(app.volume));
                    setSheet(() {});
                  },
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Icon(Icons.repeat, size: 17, color: p.accent),
                const SizedBox(width: 8),
                Text(
                  ctx.l10n.playerLoopLabel,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                Text(
                  '${a == null ? '--:--' : _fmtMs(a)} – '
                  '${b == null ? '--:--' : _fmtMs(b)}',
                  style: TextStyle(fontSize: 12, color: p.dim),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                Pill(
                  label: ctx.l10n.playerLoopStart,
                  selected: false,
                  onTap: () {
                    final value = onSetLoop?.call('a');
                    if (value != null) start = value;
                    setSheet(() {});
                  },
                ),
                Pill(
                  label: ctx.l10n.playerLoopEnd,
                  selected: false,
                  onTap: () {
                    final value = onSetLoop?.call('b');
                    if (value != null) end = value;
                    setSheet(() {});
                  },
                ),
                Pill(
                  label: ctx.l10n.playerLoopClear,
                  selected: false,
                  onTap: () {
                    onClearLoop?.call();
                    start = null;
                    end = null;
                    setSheet(() {});
                  },
                ),
              ],
            ),
            if (invalidRange) ...[
              const SizedBox(height: 8),
              Text(
                ctx.l10n.playerLoopInvalid,
                style: TextStyle(color: Theme.of(ctx).colorScheme.error),
              ),
            ],
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: hasPoints && !invalidRange ? onStartLoop : null,
                style: formSheetActionStyle(p),
                icon: const Icon(Icons.play_arrow, size: 18),
                label: Text(ctx.l10n.playerLoopStartPlayback),
              ),
            ),
          ],
        );
      },
    ),
  );
}

String _fmtMs(int ms) {
  final seconds = ms ~/ 1000;
  return '${(seconds ~/ 60).toString().padLeft(2, '0')}:'
      '${(seconds % 60).toString().padLeft(2, '0')}';
}

// ---------------- 定时关闭 ----------------
Future<void> showSleepSheet(BuildContext context, AppState app) {
  final p = _p(context);
  final minCtrl = TextEditingController();
  Timer? refreshTimer;
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) {
        refreshTimer ??= Timer.periodic(
          const Duration(seconds: 1),
          (_) => setSheet(() {}),
        );
        final remain = app.sleepEndAt?.difference(DateTime.now()).inSeconds;
        return formSheet(
          context: ctx,
          title: context.l10n.sleepTimer,
          sub: context.l10n.sheetsShowSleepSheetSub,
          children: [
            if (app.sleepEndAt != null || app.sleepPlayEndArmed) ...[
              Container(
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(
                  color: p.surface2,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: p.accent),
                ),
                child: Column(
                  children: [
                    if (app.sleepEndAt != null && remain != null) ...[
                      Text(
                        '${remain ~/ 60}:${(remain % 60).toString().padLeft(2, '0')}',
                        style: TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w800,
                          color: p.accent,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        context.l10n.sheetsShowSleepSheetText4,
                        style: TextStyle(fontSize: 11, color: p.dim),
                      ),
                    ] else ...[
                      Text(
                        context.l10n.playbackComplete,
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: p.accent,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        context.l10n.sheetsShowSleepSheetText3,
                        style: TextStyle(fontSize: 11, color: p.dim),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            Wrap(
              spacing: 8,
              children: [
                Pill(
                  label: context.l10n.sheetsShowSleepSheetLabel3,
                  selected: app.sleepMode == 'after',
                  onTap: () {
                    app.setSleepMode('after');
                    setSheet(() {});
                  },
                ),
                Pill(
                  label: context.l10n.sheetsShowSleepSheetLabel,
                  selected: app.sleepMode == 'at',
                  onTap: () {
                    app.setSleepMode('at');
                    setSheet(() {});
                  },
                ),
                Pill(
                  label: context.l10n.playbackComplete,
                  selected: app.sleepMode == 'end',
                  onTap: () {
                    app.setSleepMode('end');
                    setSheet(() {});
                  },
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (app.sleepMode == 'after') ...[
              Wrap(
                spacing: 8,
                children: [10, 15, 30, 60].map((m) {
                  return Pill(
                    label: context.l10n.sheetsShowSleepSheetLabel2(
                      (m).toString(),
                    ),
                    selected: app.sleepMin == m,
                    onTap: () {
                      app.sleepMin = m;
                      app.notify();
                      setSheet(() {});
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: minCtrl,
                      keyboardType: TextInputType.number,
                      style: TextStyle(fontSize: 13, color: p.text),
                      decoration: InputDecoration(
                        hintText: context.l10n.sheetsShowSleepSheetHintText,
                        hintStyle: TextStyle(fontSize: 12, color: p.dim),
                        isDense: true,
                        filled: true,
                        fillColor: p.surface2,
                        suffixText: context.l10n.sheetsShowSleepSheetSuffixText,
                        suffixStyle: TextStyle(fontSize: 12, color: p.dim),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: p.line),
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                      ),
                      onSubmitted: (_) {
                        final v = int.tryParse(minCtrl.text.trim());
                        if (v == null || v <= 0) return;
                        app.sleepMin = v.clamp(1, 1440);
                        app.notify();
                        setSheet(() {});
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: () {
                      final v = int.tryParse(minCtrl.text.trim());
                      if (v == null || v <= 0) return;
                      app.sleepMin = v.clamp(1, 1440);
                      app.notify();
                      setSheet(() {});
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: p.accent,
                      side: BorderSide(color: p.line),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: Text(
                      context.l10n.confirm,
                      style: TextStyle(fontSize: 12.5),
                    ),
                  ),
                ],
              ),
            ] else if (app.sleepMode == 'at')
              _timePicker(ctx, app, setSheet)
            else ...[
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  context.l10n.sheetsShowSleepSheetText5,
                  style: TextStyle(fontSize: 12.5, color: p.dim),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Text(
              context.l10n.sleepFadeLabel,
              style: TextStyle(fontSize: 12, color: p.muted),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [0, 15, 30, 60]
                  .map(
                    (seconds) => Pill(
                      label: seconds == 0
                          ? context.l10n.sleepFadeOff
                          : '${seconds}s',
                      selected: app.sleepFadeSeconds == seconds,
                      onTap: () {
                        app.setSleepFadeSeconds(seconds);
                        setSheet(() {});
                      },
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () {
                if (app.sleepMode == 'end') {
                  app.armPlayEnd();
                  Navigator.pop(ctx);
                  return;
                }
                final typed = int.tryParse(minCtrl.text.trim());
                if (typed != null && typed > 0) {
                  app.sleepMin = typed.clamp(1, 1440);
                }
                final now = DateTime.now();
                DateTime end;
                if (app.sleepMode == 'after') {
                  end = now.add(Duration(minutes: app.sleepMin));
                } else {
                  final t =
                      app.sleepTime ?? const TimeOfDay(hour: 23, minute: 59);
                  end = DateTime(
                    now.year,
                    now.month,
                    now.day,
                    t.hour,
                    t.minute,
                  );
                  if (!end.isAfter(now)) end = end.add(const Duration(days: 1));
                }
                app.armSleep(end);
                Navigator.pop(ctx);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: p.accent,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
              child: Text(
                context.l10n.sheetsShowSleepSheetText2,
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () {
                app.clearSleep();
                SleepTimer.resetFade(app);
                app.disarmPlayEnd();
                Navigator.pop(ctx);
              },
              style: OutlinedButton.styleFrom(
                foregroundColor: p.muted,
                side: BorderSide(color: p.line),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text(
                context.l10n.sheetsShowSleepSheetText,
                style: TextStyle(fontSize: 13),
              ),
            ),
          ],
        );
      },
    ),
  ).whenComplete(() {
    refreshTimer?.cancel();
    minCtrl.dispose();
  });
}

Widget _timePicker(BuildContext context, AppState app, StateSetter setSheet) {
  final p = _p(context);
  return Row(
    children: [
      Text(
        context.l10n.sheetsTimePickerText,
        style: TextStyle(fontSize: 12, color: p.muted),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: OutlinedButton.icon(
          onPressed: () async {
            final t = await showTimePicker(
              context: context,
              initialTime:
                  app.sleepTime ?? const TimeOfDay(hour: 23, minute: 59),
            );
            if (t != null) {
              app.sleepTime = t;
              app.notify();
              setSheet(() {});
            }
          },
          icon: const Icon(Icons.schedule, size: 16),
          label: Text(
            (app.sleepTime ?? const TimeOfDay(hour: 23, minute: 59)).format(
              context,
            ),
            style: const TextStyle(fontSize: 13),
          ),
          style: OutlinedButton.styleFrom(
            foregroundColor: p.muted,
            side: BorderSide(color: p.line),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(11),
            ),
          ),
        ),
      ),
    ],
  );
}
