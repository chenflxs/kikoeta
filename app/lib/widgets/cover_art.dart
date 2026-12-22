import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../data.dart';
import '../services/app_paths.dart';
import '../services/cover_cache.dart';
import '../ui/motion/app_motion.dart';
import 'work_card.dart';

final List<List<Color>> coverGrads = [
  [const Color(0xFF3B82F6), const Color(0xFF6366F1)],
  [const Color(0xFF2563EB), const Color(0xFF06B6D4)],
  [const Color(0xFF4F46E5), const Color(0xFF8B5CF6)],
  [const Color(0xFF1D4ED8), const Color(0xFF3B82F6)],
  [const Color(0xFF0EA5E9), const Color(0xFF6366F1)],
  [const Color(0xFF4338CA), const Color(0xFF0EA5E9)],
  [const Color(0xFF1E3A8A), const Color(0xFF2563EB)],
  [const Color(0xFF0284C7), const Color(0xFF38BDF8)],
];

/// 卡片封面的解码宽度：显示宽度 × DPR，按 64px 档取整，限制在 [160, 560]。
///
/// 上限 560 即源图宽度（asmr.one 封面固定 560×420），再高没有额外信息；
/// 按 64px 量化是为了避免拖动窗口时每个像素宽度都生成新的解码缓存条目。
int coverDecodeWidth(double displayWidth, double devicePixelRatio) {
  final raw = displayWidth * devicePixelRatio;
  final stepped = (raw / 64).ceil() * 64;
  return stepped.clamp(160, 560);
}

class CoverArt extends StatefulWidget {
  final Work work;
  final double radius;
  final Widget? child;
  final bool showBadges;
  const CoverArt({
    super.key,
    required this.work,
    this.radius = 14,
    this.child,
    this.showBadges = true,
  });

  @override
  State<CoverArt> createState() => _CoverArtState();
}

class _CoverArtState extends State<CoverArt> {
  static const _maxRetryCount = 3;
  int _attempt = 0;
  bool _retryPending = false;

  Work get work => widget.work;
  double get radius => widget.radius;
  Widget? get child => widget.child;
  bool get showBadges => widget.showBadges;

  @override
  void didUpdateWidget(CoverArt oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.work.coverUrl != work.coverUrl) {
      _attempt = 0;
      _retryPending = false;
    }
  }

  void _retryAfterDelay(Object error) {
    final url = work.coverUrl;
    if (url == null) return;
    if (_attempt >= _maxRetryCount) {
      _logImageError(url, error.toString());
      return;
    }
    if (_retryPending) return;
    _retryPending = true;
    Future<void>.delayed(const Duration(seconds: 1), () {
      if (!mounted) return;
      setState(() {
        _attempt++;
        _retryPending = false;
      });
    });
  }

  /// 渐变占位：无封面 / 加载中 / 加载失败时显示。
  ///
  /// [opacity] 直接乘进颜色 alpha，而不是套 `Opacity`——`Opacity` 会给每张
  /// 卡片建立一张等大的离屏图层，滚动时同时淡入的多张卡会带来大量合成开销。
  Widget _gradientPlaceholder(List<Color> colors, {double opacity = 1}) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [for (final c in colors) c.withValues(alpha: c.a * opacity)],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final g = coverGrads[work.grad % coverGrads.length];
    final coverImage = work.coverUrl == null
        ? null
        : RustImageProvider(work.coverUrl!);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(radius)),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 没有封面地址时渐变占位常驻；有封面时占位交给图片自己管理（见下）
          if (coverImage == null) _gradientPlaceholder(g),
          if (coverImage != null)
            Positioned.fill(
              child: LayoutBuilder(
                builder: (_, c) {
                  // 按屏上实际尺寸解码（此前按源图 560×420 全尺寸解码）：
                  // 解码像素与内存按 (显示宽度×DPR / 源图宽度)² 下降。
                  final image = ResizeImage.resizeIfNeeded(
                    coverDecodeWidth(
                      c.maxWidth,
                      MediaQuery.of(context).devicePixelRatio,
                    ),
                    null,
                    coverImage,
                  );
                  return Image(
                    image: image,
                    fit: BoxFit.cover,
                    frameBuilder: (ctx, child, frame, _) {
                      // 占位不垫在封面底下，而是盖在封面之上淡出：
                      // 垫在底下时，贴边像素只有部分覆盖率，蓝色会在四周比中间
                      // 更浓，勾出一圈彩色细线；盖在上面淡出时贴边的蓝色只会
                      // 比中间更淡，四周就不会出现蓝边。淡出结束后占位不再绘制。
                      return TweenAnimationBuilder<double>(
                        key: ValueKey('${work.coverUrl}:$_attempt'),
                        tween: Tween(begin: 0, end: frame == null ? 0 : 1),
                        duration: AppMotion.duration(ctx, AppMotion.emphasized),
                        curve: AppMotion.standardCurve,
                        child: child,
                        builder: (ctx, v, imageChild) => Stack(
                          fit: StackFit.expand,
                          children: [
                            ?imageChild,
                            if (v < 1) _gradientPlaceholder(g, opacity: 1 - v),
                          ],
                        ),
                      );
                    },
                    errorBuilder: (_, error, _) {
                      unawaited(image.evict());
                      _retryAfterDelay(error);
                      return _gradientPlaceholder(g);
                    },
                  );
                },
              ),
            ),
          if (showBadges)
            Positioned(
              top: 8,
              left: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.black45,
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Text(
                  work.rj,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: .4,
                  ),
                ),
              ),
            ),
          if (showBadges)
            if (work.ageKnown)
              Positioned(top: 8, right: 8, child: AgeBadge(age: work.age)),
          ?child,
        ],
      ),
    );
  }
}

/// 通过 Rust（reqwest/rustls）加载网络图片，规避 dart:io 在部分网络下的 TLS 问题
class RustImageProvider extends ImageProvider<RustImageProvider> {
  final String url;
  RustImageProvider(this.url);

  @override
  Future<RustImageProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<RustImageProvider>(this);

  @override
  ImageStreamCompleter loadImage(
    RustImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return OneFrameImageStreamCompleter(_load(key, decode));
  }

  Future<ImageInfo> _load(
    RustImageProvider key,
    ImageDecoderCallback decode,
  ) async {
    // 磁盘缓存优先，命中则完全不产生网络请求（进程重启后依然生效）。
    final bytes = await CoverCache.fetchWithCache(key.url);
    // 使用传入的 decode 回调（而非直接解码），使 ResizeImage 的按尺寸解码能真正生效：
    // 封面按实际显示尺寸解码，避免全尺寸解码造成的内存与栅格压力。
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final codec = await decode(buffer);
    final frame = await codec.getNextFrame();
    return ImageInfo(image: frame.image);
  }

  @override
  bool operator ==(Object other) =>
      other is RustImageProvider && other.url == url;

  @override
  int get hashCode => url.hashCode;
}

void _logImageError(String url, String error) {
  try {
    // 写入应用数据目录（Windows 为 exe 旁 data/，不污染 Temp）
    AppPaths.dataDir().then((dir) {
      final f = File('$dir${Platform.pathSeparator}kikoeta_image_error.log');
      f.writeAsStringSync('$url\n$error\n---\n', mode: FileMode.append);
    });
  } catch (_) {}
}
