import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'data.dart';
import 'pages/advanced_filter_page.dart';
import 'services/app_paths.dart';
import 'services/cover_cache.dart';
import 'services/lyrics_hub.dart';
import 'services/lyrics_library_service.dart';
import 'services/player_service.dart';
import 'smooth_scroll.dart';
import 'theme.dart';
import 'l10n/strings.dart';
import 'widgets/dropdown_menu.dart';
import 'widgets/mini_player_titles.dart';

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
                        duration: const Duration(milliseconds: 320),
                        curve: Curves.easeOut,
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

/// 脉冲范围：向子树提供呼吸动画的值，由占位块各自按此改变自身颜色。
///
/// 以前是拿 `FadeTransition` 包住整个骨架网格，那会让每帧多一次覆盖整块
/// 网格的离屏合成；现在只让纯色占位块重绘，不产生 saveLayer。
class Pulse extends StatefulWidget {
  final Widget child;
  const Pulse({super.key, required this.child});

  /// 最近的脉冲动画（没有 Pulse 祖先时为 null）
  static Animation<double>? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PulseScope>()?.animation;

  @override
  State<Pulse> createState() => _PulseState();
}

class _PulseScope extends InheritedWidget {
  final Animation<double> animation;
  const _PulseScope({required this.animation, required super.child});

  @override
  bool updateShouldNotify(_PulseScope oldWidget) =>
      oldWidget.animation != animation;
}

class _PulseState extends State<Pulse> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);
  late final Animation<double> _a = Tween(
    begin: 0.45,
    end: 1.0,
  ).animate(CurvedAnimation(parent: _c, curve: Curves.easeInOut));

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _PulseScope(animation: _a, child: widget.child);
}

/// 骨架占位块
class SkeletonBox extends StatelessWidget {
  final double? width;
  final double height;
  final double radius;
  const SkeletonBox({
    super.key,
    this.width,
    required this.height,
    this.radius = 8,
  });

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final pulse = Pulse.of(context);
    if (pulse == null) return _box(p.surface3);
    return AnimatedBuilder(
      animation: pulse,
      builder: (context, _) => _box(
        Color.lerp(
          p.surface3.withValues(alpha: p.surface3.a * .45),
          p.surface3,
          pulse.value,
        )!,
      ),
    );
  }

  Widget _box(Color color) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius),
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

class AgeBadge extends StatelessWidget {
  final Age age;
  const AgeBadge({super.key, required this.age});

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final (label, color) = switch (age) {
      Age.all => (context.l10n.allAges, p.green),
      Age.r15 => ('R15', p.orange),
      Age.r18 => ('R18', p.red),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .30),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class LyricsStatusBadge extends StatefulWidget {
  final Work work;
  const LyricsStatusBadge({super.key, required this.work});

  @override
  State<LyricsStatusBadge> createState() => _LyricsStatusBadgeState();
}

class _LyricsStatusBadgeState extends State<LyricsStatusBadge> {
  final _library = LyricsLibraryService.instance;
  late Future<LyricsLibraryStatus> _status;

  @override
  void initState() {
    super.initState();
    _status = _library.statusForWork(widget.work.rj);
    _library.revision.addListener(_reload);
  }

  @override
  void didUpdateWidget(LyricsStatusBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.work.rj != widget.work.rj) _reload();
  }

  @override
  void dispose() {
    _library.revision.removeListener(_reload);
    super.dispose();
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _status = _library.statusForWork(widget.work.rj);
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    return FutureBuilder<LyricsLibraryStatus>(
      future: _status,
      builder: (context, snapshot) {
        final localStatus = snapshot.data ?? LyricsLibraryStatus.none;
        final (label, color) = switch (localStatus) {
          LyricsLibraryStatus.translated => (
            context.l10n.translatedSubtitleBadge,
            p.accent,
          ),
          LyricsLibraryStatus.ai => (
            context.l10n.widgetsBuildBuilder,
            p.accent,
          ),
          LyricsLibraryStatus.online => (
            context.l10n.widgetsBuildBuilder2,
            p.orange,
          ),
          LyricsLibraryStatus.local => (
            context.l10n.widgetsBuildBuilder3,
            p.orange,
          ),
          LyricsLibraryStatus.none when widget.work.hasSubtitle => (
            context.l10n.widgetsBuildBuilder4,
            p.green,
          ),
          LyricsLibraryStatus.none => ('', Colors.transparent),
        };
        if (label.isEmpty) return const SizedBox.shrink();
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: color.withValues(alpha: .30),
            borderRadius: BorderRadius.circular(7),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 9.5,
              fontWeight: FontWeight.w700,
            ),
          ),
        );
      },
    );
  }
}

class WorkCard extends StatelessWidget {
  final Work work;
  final int index;
  final VoidCallback onTap;
  final bool showBadges;
  final bool cardBackground;
  const WorkCard({
    super.key,
    required this.work,
    required this.index,
    required this.onTap,
    this.showBadges = true,
    this.cardBackground = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final tags = work.tags
        .map(
          (t) => _TagMini(
            work.tagLabel(t, Localizations.localeOf(context)),
            p,
            gray: work.grayTags.contains(t),
          ),
        )
        .toList();
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AspectRatio(
          aspectRatio: 4 / 3,
          child: CoverArt(
            work: work,
            showBadges: showBadges,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (showBadges)
                  Positioned(
                    left: 8,
                    bottom: 8,
                    child: LyricsStatusBadge(work: work),
                  ),
                if (work.releaseDate.isNotEmpty)
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: Text(
                        work.releaseDate,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 7),
        Text(
          work.title,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: p.text,
          ),
        ),
        const SizedBox(height: 3),
        Row(
          children: [
            Expanded(
              child: Text(
                work.circle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10.5, color: p.muted),
              ),
            ),
            Text(work.dur, style: TextStyle(fontSize: 10.5, color: p.dim)),
          ],
        ),
        if (work.va.trim().isNotEmpty) ...[
          const SizedBox(height: 2),
          Text(
            work.va,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 10.5, color: p.muted),
          ),
        ],
        const SizedBox(height: 6),
        Wrap(spacing: 4, runSpacing: 4, children: tags),
      ],
    );
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: cardBackground
          ? Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: p.line),
              ),
              child: content,
            )
          : content,
    );
  }
}

class _TagMini extends StatelessWidget {
  final String label;
  final Palette p;
  final bool gray;
  const _TagMini(this.label, this.p, {this.gray = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: p.surface2,
        border: Border.all(color: p.line),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9.5,
          color: gray ? p.dim : p.muted,
          fontStyle: gray ? FontStyle.italic : FontStyle.normal,
        ),
      ),
    );
  }
}

class Pill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Widget? trailing;
  final bool wrapLabel;
  const Pill({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.trailing,
    this.wrapLabel = false,
  });

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final title = Text(
      label,
      style: TextStyle(
        fontSize: 12.5,
        color: selected ? Colors.white : p.muted,
      ),
    );
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? p.accent : p.surface,
          border: Border.all(color: selected ? p.accent : p.line),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (wrapLabel) Flexible(child: title) else title,
            if (trailing != null) ...[const SizedBox(width: 5), trailing!],
          ],
        ),
      ),
    );
  }
}

/// 按可用宽度自适应列数的网格（竖屏约 2 列，横屏/宽窗自动增加）。
/// 行式懒加载：仅构建可视行，滚出视口的卡片会被回收，
/// 每张卡片包一层 RepaintBoundary 隔离重绘。
/// 鼠标滚轮由 [SmoothWheelScope] 接管为逐帧缓动（见 smooth_scroll.dart）。
class ResponsiveGrid extends StatelessWidget {
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final EdgeInsetsGeometry padding;
  final ScrollPhysics? physics;
  final ScrollController? controller;
  final double maxTileWidth;
  final double aspect;
  const ResponsiveGrid({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.padding = EdgeInsets.zero,
    this.physics,
    this.controller,
    this.maxTileWidth = 210,
    this.aspect = .68,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (ctx, c) {
        final cols = (c.maxWidth / maxTileWidth).floor().clamp(2, 8);
        const gap = 13.0;
        final tile = (c.maxWidth - gap * (cols - 1)) / cols;
        final rows = (itemCount + cols - 1) ~/ cols;
        return SmoothListView.builder(
          controller: controller,
          padding: padding,
          physics: physics,
          itemCount: rows,
          itemBuilder: (ctx, r) {
            final start = r * cols;
            final end = start + cols > itemCount ? itemCount : start + cols;
            return Padding(
              padding: EdgeInsets.only(top: r == 0 ? 0 : gap),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = start; i < end; i++) ...[
                    if (i > start) const SizedBox(width: gap),
                    SizedBox(
                      width: tile,
                      child: RepaintBoundary(child: itemBuilder(ctx, i)),
                    ),
                  ],
                ],
              ),
            );
          },
        );
      },
    );
  }
}

/// 通用下拉菜单项（单选圆点 / 复选勾）
class MenuItem extends StatelessWidget {
  final String label;
  final bool selected;
  final bool checkbox;
  final bool indeterminate;
  final VoidCallback? onTap;
  final bool enabled;
  const MenuItem({
    super.key,
    required this.label,
    required this.selected,
    this.onTap,
    this.checkbox = false,
    this.indeterminate = false,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    return Opacity(
      opacity: enabled ? 1 : 0.38,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          decoration: BoxDecoration(
            color: selected || indeterminate
                ? p.accent.withValues(alpha: .08)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(11),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    color: selected || indeterminate ? p.accent : p.muted,
                    fontWeight: selected || indeterminate
                        ? FontWeight.w600
                        : FontWeight.normal,
                  ),
                ),
              ),
              if (checkbox)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  width: 19,
                  height: 19,
                  decoration: BoxDecoration(
                    color: selected || indeterminate
                        ? p.accent
                        : Colors.transparent,
                    border: Border.all(
                      color: selected || indeterminate ? p.accent : p.dim,
                      width: 1.5,
                    ),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: selected
                      ? const Icon(Icons.check, size: 13, color: Colors.white)
                      : indeterminate
                      ? Center(
                          child: Container(
                            width: 9,
                            height: 2,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        )
                      : null,
                )
              else
                AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  width: 17,
                  height: 17,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected ? p.accent : Colors.transparent,
                    border: Border.all(
                      color: selected ? p.accent : p.dim,
                      width: 1.5,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class MenuPanel extends StatelessWidget {
  final String title;
  final List<Widget> children;
  final List<Widget>? footer;
  const MenuPanel({
    super.key,
    required this.title,
    required this.children,
    this.footer,
  });

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    return Container(
      width: 176,
      padding: const EdgeInsets.all(7),
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.line),
        boxShadow: const [
          BoxShadow(
            color: Colors.black38,
            blurRadius: 40,
            offset: Offset(0, 12),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 7, 12, 8),
            child: Text(
              title,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: .6,
                color: p.dim,
              ),
            ),
          ),
          ...children,
          if (footer != null) ...[
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Divider(height: 1),
            ),
            ...footer!,
          ],
        ],
      ),
    );
  }
}

/// one 站高级搜索参数。
///
/// 参数名和说明来自 one 站搜索框的高级搜索提示；这里只把文档中的内容
/// 作为联想数据使用，不执行其中任何 HTML 或脚本。
class AdvancedSearchParameter {
  final String token;
  final String description;
  const AdvancedSearchParameter(this.token, this.description);
}

List<AdvancedSearchParameter> get advancedSearchParameters =>
    <AdvancedSearchParameter>[
      AdvancedSearchParameter(
        r'$tag:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter8,
      ),
      AdvancedSearchParameter(
        r'$tagw:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter11,
      ),
      AdvancedSearchParameter(
        r'$circle:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter2,
      ),
      AdvancedSearchParameter(
        r'$va:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter3,
      ),
      AdvancedSearchParameter(
        r'$duration:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter17,
      ),
      AdvancedSearchParameter(
        r'$rate:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter13,
      ),
      AdvancedSearchParameter(
        r'$price:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter15,
      ),
      AdvancedSearchParameter(
        r'$sell:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter14,
      ),
      AdvancedSearchParameter(
        r'$age:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter9,
      ),
      AdvancedSearchParameter(
        r'$lang:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter4,
      ),
      AdvancedSearchParameter(
        r'$-tag:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter5,
      ),
      AdvancedSearchParameter(
        r'$-tagw:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter12,
      ),
      AdvancedSearchParameter(
        r'$-duration:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter16,
      ),
      AdvancedSearchParameter(
        r'$-circle:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter6,
      ),
      AdvancedSearchParameter(
        r'$-va:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter7,
      ),
      AdvancedSearchParameter(
        r'$-age:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter10,
      ),
      AdvancedSearchParameter(
        r'$-lang:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter,
      ),
    ];

bool _isSearchTokenSeparator(String value, int index) {
  final code = value.codeUnitAt(index);
  return code == 0x20 || code == 0x09 || code == 0x0A || code == 0x0D;
}

List<AdvancedSearchParameter> advancedSearchParameterSuggestions(
  String value, {
  int? cursor,
}) {
  final end = (cursor ?? value.length).clamp(0, value.length).toInt();
  var start = end - 1;
  while (start >= 0 && !_isSearchTokenSeparator(value, start)) {
    start--;
  }
  final token = value.substring(start + 1, end).toLowerCase();
  if (!token.startsWith(r'$')) return const [];
  return advancedSearchParameters
      .where((item) => item.token.startsWith(token))
      .toList(growable: false);
}

/// 保留内联面板，沿用 RawAutocomplete 的快捷键与高亮通知机制。
class AdvancedSearchAutocomplete extends StatefulWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool enabled;
  final ValueChanged<String>? onChanged;
  final Widget Function(
    BuildContext context,
    List<AdvancedSearchParameter> suggestions,
    ValueChanged<AdvancedSearchParameter> onSelected,
  )
  builder;

  const AdvancedSearchAutocomplete({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.builder,
    this.enabled = true,
    this.onChanged,
  });

  @override
  State<AdvancedSearchAutocomplete> createState() =>
      _AdvancedSearchAutocompleteState();
}

class _AdvancedSearchAutocompleteState
    extends State<AdvancedSearchAutocomplete> {
  final _highlightedIndex = ValueNotifier<int>(0);
  bool _dismissed = false;

  List<AdvancedSearchParameter> get _suggestions {
    final value = widget.controller.value;
    if (!widget.enabled ||
        !widget.focusNode.hasFocus ||
        _dismissed ||
        (value.selection.isValid && !value.selection.isCollapsed) ||
        (value.composing.isValid && !value.composing.isCollapsed)) {
      return const [];
    }
    return advancedSearchParameterSuggestions(
      value.text,
      cursor: value.selection.isValid ? value.selection.baseOffset : null,
    );
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_reset);
    widget.focusNode.addListener(_reset);
  }

  @override
  void didUpdateWidget(AdvancedSearchAutocomplete oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_reset);
      widget.controller.addListener(_reset);
      _reset();
    }
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_reset);
      widget.focusNode.addListener(_reset);
      _reset();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_reset);
    widget.focusNode.removeListener(_reset);
    _highlightedIndex.dispose();
    super.dispose();
  }

  void _reset() {
    setState(() => _dismissed = false);
    _highlightedIndex.value = 0;
  }

  void _move(int delta) {
    final suggestions = _suggestions;
    if (suggestions.isEmpty) return;
    _highlightedIndex.value = (_highlightedIndex.value + delta).clamp(
      0,
      suggestions.length - 1,
    );
  }

  void _accept() {
    final suggestions = _suggestions;
    if (suggestions.isNotEmpty) {
      _insert(suggestions[_highlightedIndex.value]);
    }
  }

  void _insert(AdvancedSearchParameter item) {
    final controller = widget.controller;
    final value = controller.value;
    final text = value.text;
    final rawCursor = value.selection.isValid
        ? value.selection.baseOffset
        : text.length;
    final cursor = rawCursor.clamp(0, text.length).toInt();
    var start = cursor - 1;
    while (start >= 0 && !_isSearchTokenSeparator(text, start)) {
      start--;
    }
    final nextText = text.replaceRange(start + 1, cursor, item.token);
    final nextCursor = start + 1 + item.token.length;
    controller.value = value.copyWith(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextCursor),
      composing: TextRange.empty,
    );
    setState(() => _dismissed = true);
    widget.focusNode.requestFocus();
    widget.onChanged?.call(nextText);
  }

  @override
  Widget build(BuildContext context) {
    final suggestions = _suggestions;
    return TextFieldTapRegion(
      child: CallbackShortcuts(
        bindings: suggestions.isEmpty
            ? const {}
            : {
                const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                    _move(-1),
                const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                    _move(1),
                const SingleActivator(LogicalKeyboardKey.enter): _accept,
                const SingleActivator(LogicalKeyboardKey.numpadEnter): _accept,
                const SingleActivator(LogicalKeyboardKey.escape): () =>
                    setState(() => _dismissed = true),
              },
        child: AutocompleteHighlightedOption(
          highlightIndexNotifier: _highlightedIndex,
          child: Builder(
            builder: (context) => widget.builder(context, suggestions, _insert),
          ),
        ),
      ),
    );
  }
}

/// 搜索框中的高级参数联想列表：首页和下载页共用。
class AdvancedSearchSuggestions extends StatefulWidget {
  final List<AdvancedSearchParameter> suggestions;
  final ValueChanged<AdvancedSearchParameter> onSelected;

  const AdvancedSearchSuggestions({
    super.key,
    required this.suggestions,
    required this.onSelected,
  });

  @override
  State<AdvancedSearchSuggestions> createState() =>
      _AdvancedSearchSuggestionsState();
}

class _AdvancedSearchSuggestionsState extends State<AdvancedSearchSuggestions> {
  final _scrollController = ScrollController();
  final _itemKeys = <String, GlobalKey>{};
  int? _lastHighlightedIndex;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _ensureVisible(int index) {
    final token = widget.suggestions[index].token;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_scrollController.hasClients ||
          index != _lastHighlightedIndex ||
          index >= widget.suggestions.length ||
          widget.suggestions[index].token != token) {
        return;
      }
      final itemContext = _itemKeys[token]?.currentContext;
      if (itemContext != null) {
        Scrollable.ensureVisible(itemContext, alignment: 0.5);
      } else {
        // 与 Material Autocomplete 一致：未构建的边界项先滚到列表端点。
        _scrollController.jumpTo(
          index == 0 ? 0 : _scrollController.position.maxScrollExtent,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final suggestions = widget.suggestions;
    if (suggestions.isEmpty) return const SizedBox.shrink();
    final highlightedIndex = AutocompleteHighlightedOption.of(context);
    if (_lastHighlightedIndex != highlightedIndex) {
      _lastHighlightedIndex = highlightedIndex;
      _ensureVisible(highlightedIndex);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
          child: Text(
            context.l10n.widgetsBuildText,
            style: TextStyle(
              fontSize: 11,
              color: p.dim,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 320),
          child: SmoothListView.separated(
            controller: _scrollController,
            shrinkWrap: true,
            itemCount: suggestions.length,
            separatorBuilder: (_, _) => Divider(height: 1, color: p.line),
            itemBuilder: (_, index) {
              final item = suggestions[index];
              return Semantics(
                selected: index == highlightedIndex,
                // 将背景和水波纹画在条目内，避免被搜索栏的不透明背景遮住。
                child: Material(
                  color: index == highlightedIndex
                      ? p.accent.withValues(alpha: .16)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(9),
                  animationDuration: Duration.zero,
                  child: InkWell(
                    key: _itemKeys.putIfAbsent(item.token, () => GlobalKey()),
                    canRequestFocus: false,
                    onTap: () => widget.onSelected(item),
                    borderRadius: BorderRadius.circular(9),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 7,
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 108,
                            child: Text(
                              item.token,
                              style: TextStyle(
                                fontSize: 13,
                                color: p.accent,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              item.description,
                              style: TextStyle(fontSize: 12, color: p.muted),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// 首页搜索栏（输入 + 历史面板 + 筛选按钮）。
/// 由 Shell 渲染在整页遮罩之上，保证展开时仍可交互。
class HomeSearchBar extends StatefulWidget {
  final AppState app;
  const HomeSearchBar({super.key, required this.app});

  @override
  State<HomeSearchBar> createState() => _HomeSearchBarState();
}

/// 迷你播放器浮窗（首页/收藏/更多/作品详情共用）
class MiniPlayer extends StatelessWidget {
  final AppState app;
  const MiniPlayer({super.key, required this.app});

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final w = app.playWork;
    final t = app.queue.isEmpty
        ? null
        : app.queue[app.trackIdx.clamp(0, app.queue.length - 1)];
    if (w == null) return const SizedBox.shrink();
    return GestureDetector(
      onTap: () => Navigator.of(context).pushNamed('/player'),
      child: Container(
        height: 60,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: p.mini,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: p.line),
          boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 20)],
        ),
        child: Row(
          children: [
            SizedBox(
              width: 42,
              height: 42,
              child: CoverArt(work: w, radius: 10, showBadges: false),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ValueListenableBuilder<String?>(
                valueListenable: LyricsHub.instance.currentLyric,
                builder: (context, lyric, _) => MiniPlayerTitles(
                  key: ValueKey((w.rj, t?.path, t?.url)),
                  playing: app.playing,
                  lyric: lyric,
                  trackTitle: t?.title ?? '',
                  workTitle: w.title,
                  secondaryColor: p.muted,
                ),
              ),
            ),
            IconButton(
              onPressed: () async {
                if (app.playing) {
                  // 真实暂停底层播放器（状态经 playing 事件流自动回同步）
                  try {
                    await AppPlayer.instance.pause();
                  } catch (_) {}
                } else {
                  // 未打开媒体（如重启恢复的队列）：进播放器页打开
                  if (!AppPlayer.instance.opened && app.queue.isNotEmpty) {
                    Navigator.of(context).pushNamed('/player');
                    return;
                  }
                  try {
                    await AppPlayer.instance.play();
                  } catch (_) {}
                }
              },
              icon: Icon(
                app.playing ? Icons.pause_circle : Icons.play_circle,
                size: 30,
                color: p.text,
              ),
            ),
            IconButton(
              onPressed: () {
                if (app.queue.isEmpty) return;
                if (!app.hasNextTrack) {
                  ScaffoldMessenger.of(context)
                    ..clearSnackBars()
                    ..showSnackBar(
                      SnackBar(
                        content: Text(context.l10n.playerAlreadyLastTrack),
                        duration: const Duration(milliseconds: 1600),
                      ),
                    );
                  return;
                }
                app.trackIdx++;
                app.notify();
              },
              icon: const Icon(Icons.skip_next, size: 24),
              color: p.text,
            ),
          ],
        ),
      ),
    );
  }
}

class _HomeSearchBarState extends State<HomeSearchBar> {
  final TextEditingController _ctrl = TextEditingController();
  final FocusNode _focus = FocusNode();
  late String _historySig;
  late String _lastSearchQuery;

  AppState get app => widget.app;
  Palette get p => Theme.of(context).brightness == Brightness.dark
      ? AppColors.dark
      : AppColors.light;

  @override
  void initState() {
    super.initState();
    _ctrl.text = app.searchQuery.isNotEmpty
        ? app.searchQuery
        : (app.peekPendingSearch() ?? '');
    _historySig = _currentHistorySig;
    _lastSearchQuery = app.searchQuery;
    // 搜索框获得焦点即自动展开
    _focus.addListener(_onFocusChanged);
    app.addListener(_onAppChanged);
  }

  @override
  void dispose() {
    app.removeListener(_onAppChanged);
    _focus.removeListener(_onFocusChanged);
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onAppChanged() {
    final queryChanged = _lastSearchQuery != app.searchQuery;
    _lastSearchQuery = app.searchQuery;
    final pending = app.takePendingSearch();
    if (pending != null) {
      _ctrl.text = pending;
      _focus.unfocus();
      app.setSearchExpanded(false);
      return;
    }
    if (queryChanged) {
      _ctrl.text = app.searchQuery;
      if (mounted) setState(() {});
    }
    if (!app.searchExpanded && _focus.hasFocus) {
      _focus.unfocus();
    }
    final historySig = _currentHistorySig;
    if (historySig != _historySig) {
      _historySig = historySig;
      if (mounted) setState(() {});
    }
  }

  String get _currentHistorySig => app.history.join('\u0000');

  void _onFocusChanged() {
    if (_focus.hasFocus && !app.searchExpanded) {
      app.setSearchExpanded(true);
    }
    if (mounted) setState(() {});
  }

  void _submit(String q) {
    final s = q.trim();
    app.requestSearch(s);
    _focus.unfocus();
    app.setSearchExpanded(false);
  }

  void _insertAdvancedSearchGuide() {
    final value = _ctrl.value;
    final text = value.text;
    final rawCursor = value.selection.isValid
        ? value.selection.baseOffset
        : text.length;
    final cursor = rawCursor.clamp(0, text.length).toInt();
    final nextText = text.replaceRange(cursor, cursor, r'$');
    _ctrl.value = value.copyWith(
      text: nextText,
      selection: TextSelection.collapsed(offset: cursor + 1),
      composing: TextRange.empty,
    );
    _focus.requestFocus();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final panelMax = (MediaQuery.sizeOf(context).height * 0.72).clamp(
      180.0,
      560.0,
    );
    return Row(
      children: [
        Expanded(child: _searchBar(panelMax)),
        const SizedBox(width: 8),
        _filterButton(),
      ],
    );
  }

  Widget _searchBar(double panelMax) {
    final expanded = app.searchExpanded;
    return AdvancedSearchAutocomplete(
      controller: _ctrl,
      focusNode: _focus,
      enabled: expanded,
      onChanged: (_) => setState(() {}),
      builder: (context, suggestions, onSelected) => AnimatedSize(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          decoration: BoxDecoration(
            color: p.surface,
            border: Border.all(color: expanded ? p.accent : p.line),
            borderRadius: BorderRadius.circular(expanded ? 16 : 15),
            boxShadow: expanded
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: .24),
                      blurRadius: 32,
                      offset: const Offset(0, 14),
                    ),
                  ]
                : null,
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _inputRow(),
              if (expanded)
                AnimatedOpacity(
                  duration: const Duration(milliseconds: 160),
                  opacity: 1,
                  child: _historyPanel(panelMax, suggestions, onSelected),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _inputRow() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _focus.requestFocus(),
      child: SizedBox(
        height: 46,
        child: Row(
          children: [
            const SizedBox(width: 13),
            Icon(Icons.search, size: 19, color: p.dim),
            const SizedBox(width: 9),
            Expanded(
              child: TextField(
                controller: _ctrl,
                focusNode: _focus,
                style: TextStyle(fontSize: 14, color: p.text),
                decoration: InputDecoration(
                  hintText: context.l10n.widgetsInputRowHintText,
                  hintStyle: TextStyle(fontSize: 14, color: p.dim),
                  border: InputBorder.none,
                  isDense: true,
                ),
                onChanged: (_) => setState(() {}),
                onSubmitted: _submit,
              ),
            ),
            if (_focus.hasFocus)
              Padding(
                padding: EdgeInsets.only(
                  left: 6,
                  right: _ctrl.text.isNotEmpty ? 7 : 0,
                ),
                child: TextFieldTapRegion(
                  child: Tooltip(
                    message: context.l10n.widgetsInputRowMessage,
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        key: const ValueKey('advanced-search-guide'),
                        onTap: _insertAdvancedSearchGuide,
                        borderRadius: BorderRadius.circular(8),
                        child: Ink(
                          width: 30,
                          height: 26,
                          decoration: BoxDecoration(
                            color: p.accent.withValues(alpha: .08),
                            border: Border.all(
                              color: p.accent.withValues(alpha: .36),
                            ),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Center(
                            child: Text(
                              r'$',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: p.accent,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (_ctrl.text.isNotEmpty)
              GestureDetector(
                onTap: () {
                  _ctrl.clear();
                  // TextEditingController 的程序化更新不会触发 onChanged；
                  // 这里需要刷新条件渲染的清除按钮。
                  setState(() {});
                  app.requestSearchClear();
                  app.setSearchExpanded(false);
                },
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: p.surface3,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.close,
                    size: 13,
                    color: Colors.white70,
                  ),
                ),
              ),
            const SizedBox(width: 10),
          ],
        ),
      ),
    );
  }

  Widget _historyPanel(
    double maxH,
    List<AdvancedSearchParameter> suggestions,
    ValueChanged<AdvancedSearchParameter> onSelected,
  ) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxH),
      child: SmoothSingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(13, 10, 13, 14),
        child: suggestions.isNotEmpty
            ? AdvancedSearchSuggestions(
                suggestions: suggestions,
                onSelected: onSelected,
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          context.l10n.widgetsHistoryPanelText,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: p.muted,
                          ),
                        ),
                      ),
                      if (app.history.isNotEmpty)
                        GestureDetector(
                          onTap: () => app.clearHistory(),
                          child: Text(
                            context.l10n.clear,
                            style: TextStyle(
                              fontSize: 12,
                              color: p.accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (app.history.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 26),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.search,
                              size: 36,
                              color: p.dim.withValues(alpha: .6),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              context.l10n.widgetsHistoryPanelText2,
                              style: TextStyle(fontSize: 13, color: p.dim),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    Wrap(
                      spacing: 9,
                      runSpacing: 9,
                      children: app.history.map((value) {
                        void removeHistory() {
                          app.removeHistory(value);
                          ScaffoldMessenger.of(context)
                            ..clearSnackBars()
                            ..showSnackBar(
                              SnackBar(
                                content: Text(
                                  context.l10n.widgetsHistoryPanelText3(
                                    (value).toString(),
                                  ),
                                ),
                                duration: const Duration(milliseconds: 1600),
                              ),
                            );
                        }

                        return GestureDetector(
                          onTap: () {
                            _ctrl.text = value;
                            _submit(value);
                          },
                          onLongPress: removeHistory,
                          onSecondaryTap: removeHistory,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 13,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: p.surface,
                              border: Border.all(color: p.line),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              value,
                              style: TextStyle(fontSize: 12, color: p.muted),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                ],
              ),
      ),
    );
  }

  Widget _filterButton() {
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final active = app.hasAgeFilter || app.subOnly;
        return AppPopupMenuButton<int>(
          tooltip: context.l10n.widgetsFilterButtonTooltip,
          // PopupMenuButton 内部自己包了 InkWell，不给 borderRadius 时悬停高亮是直角，
          // 会从按钮圆角缺口漏出一块方形灰影；与 child 的圆角保持一致
          borderRadius: BorderRadius.circular(15),
          onSelected: (v) {
            if (v == 20) {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => AdvancedFilterPage(app: app)),
              );
              return;
            }
            if (v == 10) {
              app.cycleSubtitleFilter();
            } else {
              // SFW 模式下不允许切到 R15/R18，也不能取消唯一的全年龄限制。
              if (app.sfwMode) return;
              app.toggleAgeFilter(v);
            }
          },
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          color: p.surface,
          itemBuilder: (ctx) => [
            _menuHead(context.l10n.ageRating),
            _FilterMenuEntry<int>(
              value: 2,
              label: 'R18',
              selected: app.ageFilters.contains(2),
              checkbox: true,
              enabled: !app.sfwMode,
            ),
            _FilterMenuEntry<int>(
              value: 1,
              label: 'R15',
              selected: app.ageFilters.contains(1),
              checkbox: true,
              enabled: !app.sfwMode,
            ),
            _FilterMenuEntry<int>(
              value: 0,
              label: context.l10n.allAges,
              selected: app.ageFilters.contains(0),
              checkbox: true,
            ),
            const _FilterMenuDivider<int>(),
            _FilterMenuEntry<int>(
              value: 10,
              label: context.l10n.widgetsFilterButtonLabel,
              selected: app.subtitleFilter == SubtitleFilter.all,
              indeterminate: app.subtitleFilter == SubtitleFilter.online,
              checkbox: true,
            ),
            const _FilterMenuDivider<int>(),
            _FilterMenuEntry<int>(
              value: 20,
              label: context.l10n.advancedFilterPageBuildText,
            ),
          ],
          child: Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: active ? p.accent.withValues(alpha: .1) : p.surface,
              border: Border.all(color: active ? p.accent : p.line),
              borderRadius: BorderRadius.circular(15),
            ),
            child: Stack(
              children: [
                Center(
                  child: Icon(
                    Icons.filter_alt_outlined,
                    size: 20,
                    color: active ? p.accent : p.muted,
                  ),
                ),
                if (active)
                  Positioned(
                    top: 9,
                    right: 9,
                    child: Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: p.accent,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  PopupMenuItem<T> _menuHead<T>(String title) {
    return PopupMenuItem<T>(
      enabled: false,
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          title,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: .6,
            color: p.dim,
          ),
        ),
      ),
    );
  }
}

/// 首页筛选菜单项：采用内缩圆角胶囊悬停与选中态，避免贴边直角高亮与分割线紧贴。
class _FilterMenuEntry<T> extends PopupMenuEntry<T> {
  const _FilterMenuEntry({
    required this.value,
    required this.label,
    this.selected = false,
    this.indeterminate = false,
    this.checkbox = false,
    this.enabled = true,
  });

  final T value;
  final String label;
  final bool selected;
  final bool indeterminate;
  final bool checkbox;
  final bool enabled;

  @override
  double get height => 42;

  @override
  bool represents(T? value) => value == this.value;

  @override
  State<_FilterMenuEntry<T>> createState() => _FilterMenuEntryState<T>();
}

class _FilterMenuEntryState<T> extends State<_FilterMenuEntry<T>> {
  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final highlighted = widget.selected || widget.indeterminate;
    return Opacity(
      opacity: widget.enabled ? 1 : 0.38,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: widget.enabled
                ? () => Navigator.pop<T>(context, widget.value)
                : null,
            borderRadius: BorderRadius.circular(10),
            hoverColor: p.accent.withValues(alpha: .08),
            focusColor: p.accent.withValues(alpha: .12),
            highlightColor: p.accent.withValues(alpha: .12),
            child: Container(
              constraints: BoxConstraints(minHeight: widget.height - 2),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: highlighted
                    ? p.accent.withValues(alpha: .10)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.label,
                      style: TextStyle(
                        fontSize: 13,
                        color: highlighted ? p.accent : p.muted,
                        fontWeight: highlighted
                            ? FontWeight.w600
                            : FontWeight.normal,
                      ),
                    ),
                  ),
                  if (widget.checkbox) ...[
                    const SizedBox(width: 12),
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 150),
                      width: 19,
                      height: 19,
                      decoration: BoxDecoration(
                        color: highlighted ? p.accent : Colors.transparent,
                        border: Border.all(
                          color: highlighted ? p.accent : p.dim,
                          width: 1.5,
                        ),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: widget.selected
                          ? const Icon(
                              Icons.check,
                              size: 13,
                              color: Colors.white,
                            )
                          : widget.indeterminate
                          ? Center(
                              child: Container(
                                width: 9,
                                height: 2,
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            )
                          : null,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FilterMenuDivider<T> extends PopupMenuEntry<T> {
  const _FilterMenuDivider();

  @override
  double get height => 9;

  @override
  bool represents(T? value) => false;

  @override
  State<_FilterMenuDivider<T>> createState() => _FilterMenuDividerState<T>();
}

class _FilterMenuDividerState<T> extends State<_FilterMenuDivider<T>> {
  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Divider(height: 1, thickness: 1, color: p.line),
    );
  }
}
