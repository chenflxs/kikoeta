import 'dart:math' as math;

/// Exclusive playback routing modes. Mono sends the same mix to both ears.
enum AudioChannelMode { stereo, swap, mono }

const playbackRatePresets = <double>[0.5, 1.0, 1.5, 2.0, 3.0];

double normalizePlaybackRate(double value) =>
    playbackRatePresets.contains(value) ? value : 1.0;

const eqBandLabels = <String>[
  '31',
  '62',
  '125',
  '250',
  '500',
  '1k',
  '2k',
  '4k',
  '8k',
  '16k',
];

const eqBandFrequencies = <double>[
  31.25,
  62.5,
  125.0,
  250.0,
  500.0,
  1000.0,
  2000.0,
  4000.0,
  8000.0,
  16000.0,
];

/// Standard 1-octave Q factor (sqrt(2) ≈ 1.41) for a 10-band graphic EQ.
const eqFilterQ = 1.41;
const eqMinGain = -12.0;
const eqMaxGain = 12.0;
const _eqActiveThreshold = 0.05;

/// Built-in ASMR-tuned 10-band EQ preset identifiers.
enum EqPresetId {
  flat,
  earLicking,
  closeVoice,
  warmSleep,
  deEss,
  triggerDetail,
  vintageDenoise,
}

/// Immutable definition of a built-in EQ preset curve.
class EqPreset {
  final EqPresetId id;
  final List<double> gains;

  const EqPreset({required this.id, required this.gains});
}

/// Built-in presets designed for ASMR listening with subtractive headroom.
const builtInEqPresets = <EqPreset>[
  EqPreset(
    id: EqPresetId.flat,
    gains: [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
  ),
  EqPreset(
    id: EqPresetId.earLicking,
    gains: [-2.5, 0.5, 1.5, 0.5, -2.0, -0.5, 1.5, 3.5, 1.5, 1.5],
  ),
  EqPreset(
    id: EqPresetId.closeVoice,
    gains: [-3.0, -1.5, 1.0, 1.5, -0.5, 1.5, 3.0, 1.5, -1.0, 1.0],
  ),
  EqPreset(
    id: EqPresetId.warmSleep,
    gains: [-1.0, 1.5, 2.5, 2.5, 1.0, -0.5, -2.5, -4.0, -5.0, -5.5],
  ),
  EqPreset(
    id: EqPresetId.deEss,
    gains: [-1.5, 0.0, 0.5, 1.0, 0.0, 0.0, -0.5, -2.5, -4.5, -2.5],
  ),
  EqPreset(
    id: EqPresetId.triggerDetail,
    gains: [-2.5, -1.0, -0.5, -1.0, -1.0, 0.0, 1.5, 2.5, 2.5, 3.0],
  ),
  EqPreset(
    id: EqPresetId.vintageDenoise,
    gains: [-4.5, -3.0, -1.0, 0.5, -0.5, 1.5, 2.0, 0.5, -3.0, -5.5],
  ),
];

/// Scaling tiers applied on top of a built-in ASMR preset curve.
enum EqIntensity {
  light(0.7),
  standard(1.0),
  rich(1.35);

  final double scale;
  const EqIntensity(this.scale);
}

/// Result of matching a 10-band curve against a built-in preset and intensity.
class EqPresetMatch {
  final EqPresetId presetId;
  final EqIntensity intensity;

  const EqPresetMatch(this.presetId, this.intensity);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EqPresetMatch &&
          presetId == other.presetId &&
          intensity == other.intensity;

  @override
  int get hashCode => Object.hash(presetId, intensity);
}

/// User-saved 10-band EQ preset curve.
class CustomEqPreset {
  final String name;
  final List<double> gains;

  CustomEqPreset({required String name, required List<double> gains})
    : name = name.trim(),
      gains = List.unmodifiable(_normalizeGains(gains));

  static List<double> _normalizeGains(List<double> gains) =>
      List<double>.generate(eqBandLabels.length, (i) {
        final raw = i < gains.length ? gains[i] : 0.0;
        if (!raw.isFinite) return 0.0;
        final clamped = raw.clamp(eqMinGain, eqMaxGain).toDouble();
        return clamped == 0.0 ? 0.0 : clamped;
      });

  Map<String, dynamic> toJson() => {
    'name': name,
    'gains': List<double>.from(gains),
  };

  static CustomEqPreset? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final nameRaw = raw['name'];
    final gainsRaw = raw['gains'];
    if (nameRaw is! String) return null;
    final name = nameRaw.trim();
    if (name.isEmpty) return null;
    if (gainsRaw is! List || gainsRaw.length != eqBandLabels.length) {
      return null;
    }
    final gains = <double>[];
    for (final item in gainsRaw) {
      if (item is! num || !item.isFinite) return null;
      gains.add(item.toDouble().clamp(eqMinGain, eqMaxGain).toDouble());
    }
    return CustomEqPreset(name: name, gains: gains);
  }
}

/// Scales [baseGains] by [intensity], snapped to 0.5 dB steps and clamped.
List<double> scaleEqGains(List<double> baseGains, EqIntensity intensity) {
  return List<double>.generate(eqBandLabels.length, (i) {
    final raw = i < baseGains.length && baseGains[i].isFinite
        ? baseGains[i]
        : 0.0;
    final scaled = (raw * intensity.scale * 2.0).round() / 2.0;
    final clamped = scaled.clamp(eqMinGain, eqMaxGain).toDouble();
    return clamped == 0.0 ? 0.0 : clamped;
  });
}

bool _gainsMatch(List<double> a, List<double> b, double tolerance) {
  for (var i = 0; i < eqBandLabels.length; i++) {
    final av = i < a.length && a[i].isFinite ? a[i] : 0.0;
    final bv = i < b.length && b[i].isFinite ? b[i] : 0.0;
    if ((av - bv).abs() > tolerance) return false;
  }
  return true;
}

/// Matches [gains] against built-in presets (checking flat, then standard/light/rich).
EqPresetMatch? matchEqPreset(List<double> gains, {double tolerance = 0.05}) {
  final flat = builtInEqPresets.first;
  if (_gainsMatch(gains, flat.gains, tolerance)) {
    return const EqPresetMatch(EqPresetId.flat, EqIntensity.standard);
  }
  const intensityOrder = [
    EqIntensity.standard,
    EqIntensity.light,
    EqIntensity.rich,
  ];
  for (final preset in builtInEqPresets) {
    if (preset.id == EqPresetId.flat) continue;
    for (final intensity in intensityOrder) {
      if (_gainsMatch(gains, scaleEqGains(preset.gains, intensity), tolerance)) {
        return EqPresetMatch(preset.id, intensity);
      }
    }
  }
  return null;
}

/// Matches [gains] against user-saved custom presets within [tolerance] dB.
CustomEqPreset? matchCustomEqPreset(
  List<double> gains,
  List<CustomEqPreset> presets, {
  double tolerance = 0.05,
}) {
  for (final preset in presets) {
    if (_gainsMatch(gains, preset.gains, tolerance)) return preset;
  }
  return null;
}

/// Computes cascaded peaking-EQ magnitude response in dB at [freqHz]
/// using the standard Audio EQ Cookbook biquad transfer function.
double computeEqResponseDbAtFreq(
  double freqHz,
  List<double> gains, {
  double sampleRate = 48000.0,
  double q = eqFilterQ,
}) {
  if (freqHz <= 0 || sampleRate <= 0) return 0.0;
  final w = 2.0 * math.pi * freqHz / sampleRate;
  final cosW = math.cos(w);
  final cos2W = math.cos(2.0 * w);
  final sinW = math.sin(w);
  final sin2W = math.sin(2.0 * w);

  var totalDb = 0.0;
  for (var i = 0; i < eqBandFrequencies.length; i++) {
    final raw = i < gains.length ? gains[i] : 0.0;
    if (!raw.isFinite || raw.abs() < _eqActiveThreshold) continue;
    final gain = raw.clamp(eqMinGain, eqMaxGain).toDouble();
    final f0 = eqBandFrequencies[i];
    if (f0 <= 0 || f0 >= sampleRate / 2.0) continue;

    final a = math.pow(10.0, gain / 40.0).toDouble();
    final w0 = 2.0 * math.pi * f0 / sampleRate;
    final cosW0 = math.cos(w0);
    final alpha = math.sin(w0) / (2.0 * q);

    final b0 = 1.0 + alpha * a;
    final b1 = -2.0 * cosW0;
    final b2 = 1.0 - alpha * a;
    final a0 = 1.0 + alpha / a;
    final a1 = -2.0 * cosW0;
    final a2 = 1.0 - alpha / a;

    // Evaluate |H(e^{jw})|^2 = |b0 + b1*z^-1 + b2*z^-2|^2 / |a0 + a1*z^-1 + a2*z^-2|^2.
    final numRe = b0 + b1 * cosW + b2 * cos2W;
    final numIm = -(b1 * sinW + b2 * sin2W);
    final denRe = a0 + a1 * cosW + a2 * cos2W;
    final denIm = -(a1 * sinW + a2 * sin2W);

    final numMag2 = numRe * numRe + numIm * numIm;
    final denMag2 = denRe * denRe + denIm * denIm;
    if (denMag2 <= 0 || numMag2 <= 0) continue;
    totalDb += 10.0 * math.log(numMag2 / denMag2) / math.ln10;
  }
  return totalDb;
}

/// Samples the cascaded EQ frequency response in dB on a log-spaced frequency grid.
List<double> sampleEqResponseCurve(
  List<double> gains, {
  int points = 80,
  double minHz = 20.0,
  double maxHz = 20000.0,
  double sampleRate = 48000.0,
}) {
  if (points <= 1) {
    return [computeEqResponseDbAtFreq(minHz, gains, sampleRate: sampleRate)];
  }
  final logMin = math.log(minHz);
  final logMax = math.log(maxHz);
  return List<double>.generate(points, (i) {
    final t = i / (points - 1);
    final hz = math.exp(logMin + (logMax - logMin) * t);
    return computeEqResponseDbAtFreq(hz, gains, sampleRate: sampleRate);
  });
}

/// Builds the shared mpv af chain so changing EQ cannot remove channel routing.
/// mpv's native format filter works even when bundled FFmpeg omits pan/aformat.
String buildAudioFilterChain({
  required bool equalizerEnabled,
  required List<double> gains,
  required AudioChannelMode channelMode,
}) {
  final filters = <String>[];
  if (equalizerEnabled) {
    for (var index = 0; index < eqBandLabels.length; index++) {
      final raw = index < gains.length ? gains[index] : 0.0;
      if (!raw.isFinite || raw.abs() < _eqActiveThreshold) continue;
      final gain = raw.clamp(eqMinGain, eqMaxGain).toStringAsFixed(1);
      filters.add(
        'equalizer=f=${eqBandLabels[index]}:t=q:w=${eqFilterQ.toStringAsFixed(2)}:g=$gain',
      );
    }
  }
  // Keep EQ before routing: FFmpeg's EQ accepts the decoded channel layout,
  // whereas reversed labels can require aresample, omitted by bundled builds.
  switch (channelMode) {
    case AudioChannelMode.stereo:
      break;
    case AudioChannelMode.swap:
      // Convert mono/surround input first, then relabel the existing samples.
      // mpv remaps this reversed layout back to the output device's layout.
      filters.add('format=channels=stereo:out-channels=fr-fl');
    case AudioChannelMode.mono:
      // The default stereo->mono->stereo remix gives both ears (L + R) / 2.
      filters.add('format=channels=mono');
      filters.add('format=channels=stereo');
  }
  return filters.join(',');
}
