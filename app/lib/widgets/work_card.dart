import 'package:flutter/material.dart';

import '../data.dart';
import '../l10n/strings.dart';
import '../services/lyrics_library_service.dart';
import '../ui/theme/app_theme.dart';
import 'cover_art.dart';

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
