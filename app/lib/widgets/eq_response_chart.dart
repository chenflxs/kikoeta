import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../services/audio_effects.dart';
import '../ui/ui.dart';

/// Compact real-time frequency response preview for the 10-band EQ.
class EqResponseChart extends StatelessWidget {
  final List<double> gains;
  final bool enabled;
  final double height;
  final bool framed;

  const EqResponseChart({
    super.key,
    required this.gains,
    required this.enabled,
    this.height = 92,
    this.framed = true,
  });

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final p = brightness == Brightness.dark ? AppColors.dark : AppColors.light;
    final snapshot = List<double>.generate(
      eqBandLabels.length,
      (i) => i < gains.length && gains[i].isFinite ? gains[i] : 0.0,
    );
    final chart = SizedBox(
      height: height,
      width: double.infinity,
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.infinite,
          painter: _EqResponsePainter(
            gains: snapshot,
            enabled: enabled,
            palette: p,
            isDark: brightness == Brightness.dark,
          ),
        ),
      ),
    );
    if (!framed) return chart;
    return Container(
      decoration: BoxDecoration(
        color: p.surface2,
        border: Border.all(color: p.line),
        borderRadius: BorderRadius.circular(14),
      ),
      clipBehavior: Clip.antiAlias,
      child: chart,
    );
  }
}

class _EqResponsePainter extends CustomPainter {
  static const double _minHz = 24.0;
  static const double _maxHz = 18500.0;
  static const double _visualSampleRate = 96000.0;
  static const _gridFreqs = <double>[62.5, 250.0, 1000.0, 4000.0, 16000.0];

  final List<double> gains;
  final bool enabled;
  final Palette palette;
  final bool isDark;

  _EqResponsePainter({
    required this.gains,
    required this.enabled,
    required this.palette,
    required this.isDark,
  });

  double _freqToX(double hz, double left, double plotWidth) {
    final logMin = math.log(_minHz);
    final logMax = math.log(_maxHz);
    final t = ((math.log(hz) - logMin) / (logMax - logMin)).clamp(0.0, 1.0);
    return left + t * plotWidth;
  }

  double _dbToY(double db, double rangeDb, double top, double plotHeight) {
    final clamped = db.clamp(-rangeDb, rangeDb);
    final t = (rangeDb - clamped) / (rangeDb * 2.0);
    return top + t * plotHeight;
  }

  void _drawDashedZeroLine(
    Canvas canvas,
    double left,
    double right,
    double y,
    Paint paint,
  ) {
    const dash = 4.0;
    const gap = 3.0;
    var x = left;
    while (x < right) {
      final end = math.min(x + dash, right);
      canvas.drawLine(Offset(x, y), Offset(end, y), paint);
      x += dash + gap;
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    const leftPad = 30.0;
    const rightPad = 12.0;
    const topPad = 14.0;
    const bottomPad = 12.0;
    final plotWidth = math.max(1.0, size.width - leftPad - rightPad);
    final plotHeight = math.max(1.0, size.height - topPad - bottomPad);

    final samples = sampleEqResponseCurve(
      gains,
      points: 120,
      minHz: _minHz,
      maxHz: _maxHz,
      sampleRate: _visualSampleRate,
    );

    var maxAbs = 0.0;
    var peakDb = 0.0;
    for (final db in samples) {
      final abs = db.abs();
      if (abs > maxAbs) {
        maxAbs = abs;
        peakDb = db;
      }
    }
    final rangeDb = maxAbs <= 5.5 ? 6.0 : 12.0;
    final halfDb = rangeDb / 2.0;
    final gridDbs = <double>[rangeDb, halfDb, 0.0, -halfDb, -rangeDb];
    final zeroY = _dbToY(0.0, rangeDb, topPad, plotHeight);

    final gridPaint = Paint()
      ..color = palette.dim.withValues(alpha: isDark ? 0.14 : 0.12)
      ..strokeWidth = 0.75;
    final zeroPaint = Paint()
      ..color = palette.dim.withValues(alpha: isDark ? 0.42 : 0.34)
      ..strokeWidth = 0.9;

    // Horizontal dB lines and compact left labels.
    for (final db in gridDbs) {
      final y = _dbToY(db, rangeDb, topPad, plotHeight);
      if (db == 0.0) {
        _drawDashedZeroLine(canvas, leftPad, leftPad + plotWidth, y, zeroPaint);
      } else {
        canvas.drawLine(
          Offset(leftPad, y),
          Offset(leftPad + plotWidth, y),
          gridPaint,
        );
      }
      if (db == rangeDb || db == 0.0 || db == -rangeDb) {
        final label = db > 0 ? '+${db.toInt()}' : '${db.toInt()}';
        final tp = TextPainter(
          text: TextSpan(
            text: label,
            style: TextStyle(
              fontFamily: kAppFontFamily,
              fontSize: 8.5,
              color: palette.dim,
              height: 1.0,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(
          canvas,
          Offset(leftPad - tp.width - 6, y - tp.height / 2),
        );
      }
    }

    // Vertical log-frequency guide lines.
    for (final hz in _gridFreqs) {
      final x = _freqToX(hz, leftPad, plotWidth);
      canvas.drawLine(
        Offset(x, topPad),
        Offset(x, topPad + plotHeight),
        gridPaint,
      );
    }

    // Compact peak badge in the top-right corner.
    final peakText = maxAbs < 0.05
        ? '0.0 dB'
        : '${peakDb > 0 ? '+' : ''}${peakDb.toStringAsFixed(1)} dB';
    final peakPainter = TextPainter(
      text: TextSpan(
        text: peakText,
        style: TextStyle(
          fontFamily: kAppFontFamily,
          fontSize: 9.0,
          fontWeight: FontWeight.w600,
          color: enabled ? palette.accent : palette.dim,
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    peakPainter.paint(
      canvas,
      Offset(leftPad + plotWidth - peakPainter.width, 3.0),
    );

    // Build continuous response path and closed fill area against the 0 dB line.
    final linePath = Path();
    final fillPath = Path();
    for (var i = 0; i < samples.length; i++) {
      final t = i / (samples.length - 1);
      final x = leftPad + t * plotWidth;
      final y = _dbToY(samples[i], rangeDb, topPad, plotHeight);
      if (i == 0) {
        linePath.moveTo(x, y);
        fillPath.moveTo(x, zeroY);
        fillPath.lineTo(x, y);
      } else {
        linePath.lineTo(x, y);
        fillPath.lineTo(x, y);
      }
    }
    fillPath.lineTo(leftPad + plotWidth, zeroY);
    fillPath.close();

    final curveColor = enabled ? palette.accent : palette.dim;
    final edgeAlpha = enabled ? (isDark ? 0.28 : 0.22) : 0.12;
    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.0, 0.5, 1.0],
        colors: [
          curveColor.withValues(alpha: edgeAlpha),
          curveColor.withValues(alpha: 0.02),
          curveColor.withValues(alpha: edgeAlpha),
        ],
      ).createShader(Rect.fromLTWH(leftPad, topPad, plotWidth, plotHeight));
    canvas.drawPath(fillPath, fillPaint);

    // Soft glow stroke behind the crisp main response line.
    final glowPaint = Paint()
      ..color = curveColor.withValues(alpha: enabled ? (isDark ? 0.22 : 0.16) : 0.08)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.8
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(linePath, glowPaint);

    final strokePaint = Paint()
      ..color = curveColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(linePath, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _EqResponsePainter oldDelegate) {
    if (enabled != oldDelegate.enabled || isDark != oldDelegate.isDark) {
      return true;
    }
    if (gains.length != oldDelegate.gains.length) return true;
    for (var i = 0; i < gains.length; i++) {
      if (gains[i] != oldDelegate.gains[i]) return true;
    }
    return false;
  }
}
