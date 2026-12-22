import 'dart:async';

import 'package:flutter/material.dart';

import '../data.dart';
import '../routes.dart';
import '../services/api_service.dart';
import '../ui/interaction/smooth_scroll.dart';
import '../ui/primitives/app_bar_backdrop.dart';
import '../ui/theme/app_theme.dart';
import '../widgets/cover_art.dart';
import '../l10n/strings.dart';
import '../l10n/tag_names.dart';

class HistoryPage extends StatelessWidget {
  final AppState app;
  const HistoryPage({super.key, required this.app});

  Work _entryWork(Map<String, dynamic> e) => Work(
    rj: e['rj'] as String? ?? '',
    title: e['title'] as String? ?? appL10n.historyPageEntryWorkTitle,
    circle: e['circle'] as String? ?? '',
    va: '',
    age: Age.all,
    dur: '',
    tags: List<String>.from((e['tags'] as List?) ?? const []),
    grayTags: List<String>.from((e['grayTags'] as List?) ?? const []),
    tagNames: TagNames.fromJson(e['tagNames']),
    grad: 0,
    coverUrl: e['coverUrl'] as String?,
  );

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final p = Theme.of(context).brightness == Brightness.dark
            ? AppColors.dark
            : AppColors.light;
        final hiddenBySfw = app.sfwMode;
        final list = hiddenBySfw
            ? const <Map<String, dynamic>>[]
            : app.playHistory;
        return Scaffold(
          appBar: AppBar(
            flexibleSpace: const AppBarScrollBackdrop(),
            title: Text(context.l10n.playHistory),
            leading: const BackButton(),
            actions: [
              if (list.isNotEmpty)
                TextButton(
                  onPressed: () {
                    final entries = List<Map<String, dynamic>>.of(
                      app.playHistory,
                    );
                    app.clearPlayHistory();
                    // 自建站的播放历史同时也保存在服务器上，一起清掉，
                    // 避免网页端仍显示已删除的记录。
                    if (app.customServer && !app.isDlsite) {
                      for (final entry in entries) {
                        final id = ApiService.apiIdFromRj(
                          entry['rj'] as String? ?? '',
                        );
                        if (id != null) {
                          unawaited(ApiService.deletePlayHistory(app, id));
                        }
                      }
                    }
                  },
                  child: Text(
                    context.l10n.clear,
                    style: TextStyle(fontSize: 13, color: p.accent),
                  ),
                ),
            ],
          ),
          body: list.isEmpty
              ? Center(
                  child: Text(
                    hiddenBySfw
                        ? context.l10n.historyPageBuildText2
                        : context.l10n.historyPageBuildText,
                    style: TextStyle(fontSize: 13, color: p.dim),
                  ),
                )
              : SmoothListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
                  itemCount: list.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (ctx, i) {
                    final e = list[i];
                    final rj = e['rj'] as String? ?? '';
                    final title = e['title'] as String? ?? '';
                    final circle = e['circle'] as String? ?? '';
                    final at = e['at'] as int? ?? 0;
                    final w = _entryWork(e);
                    return InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () async {
                        Work? found;
                        for (final x in app.remoteWorks) {
                          if (x.rj == rj) {
                            found = x;
                            break;
                          }
                        }
                        if (found == null && rj.isNotEmpty) {
                          try {
                            final result = await ApiService.searchWorks(
                              app,
                              rj,
                              perPage: 10,
                            );
                            for (final x in result.works) {
                              if (x.rj == rj) {
                                found = x;
                                break;
                              }
                            }
                          } catch (_) {}
                        }
                        if (!ctx.mounted) return;
                        Navigator.of(ctx).push(buildWorkRoute(app, found ?? w));
                      },
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: p.surface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: p.line),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 58,
                              height: 58,
                              child: CoverArt(
                                work: w,
                                radius: 10,
                                showBadges: false,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '$rj · $circle · ${_fmtTime(at)}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: p.dim,
                                    ),
                                  ),
                                  if (w.tags.isNotEmpty) ...[
                                    const SizedBox(height: 6),
                                    Wrap(
                                      spacing: 4,
                                      runSpacing: 4,
                                      children: w.tags
                                          .map(
                                            (t) => _tagChip(
                                              ctx,
                                              w.tagLabel(
                                                t,
                                                Localizations.localeOf(ctx),
                                              ),
                                              gray: w.grayTags.contains(t),
                                            ),
                                          )
                                          .toList(),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            const SizedBox(width: 4),
                            Padding(
                              padding: const EdgeInsets.only(top: 20),
                              child: Icon(
                                Icons.chevron_right,
                                size: 18,
                                color: p.dim,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        );
      },
    );
  }

  Widget _tagChip(BuildContext context, String t, {required bool gray}) {
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: p.surface2,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: gray ? p.dim : p.line),
      ),
      child: Text(
        t,
        style: TextStyle(
          fontSize: 9.5,
          color: gray ? p.dim : p.muted,
          fontStyle: gray ? FontStyle.italic : FontStyle.normal,
        ),
      ),
    );
  }

  String _fmtTime(int ms) {
    if (ms <= 0) return '';
    final t = DateTime.fromMillisecondsSinceEpoch(ms);
    final now = DateTime.now();
    final sameDay =
        t.year == now.year && t.month == now.month && t.day == now.day;
    if (sameDay) {
      return appL10n.historyPageFmtTimeText(
        (t.hour.toString().padLeft(2, '0')).toString(),
        (t.minute.toString().padLeft(2, '0')).toString(),
      );
    }
    return appL10n.historyPageFmtTimeText2(
      (t.month).toString(),
      (t.day).toString(),
      (t.hour.toString().padLeft(2, '0')).toString(),
      (t.minute.toString().padLeft(2, '0')).toString(),
    );
  }
}
