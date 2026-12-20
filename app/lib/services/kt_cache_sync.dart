import '../data.dart';
import '../widgets/kikoeru_writeback_dialog.dart';
import 'api_service.dart';
import 'dlsite_play_service.dart';
import 'kikoeru_lyrics_writeback.dart';
import 'kikoeru_writeback_access.dart';
import 'kt_service.dart';

class KtCacheWritebackRequest {
  final String sourceBase;
  final String workRj;
  final int workId;
  final KikoeruLyricsWriteback writer;
  final List<KikoeruWritebackItem> items;

  const KtCacheWritebackRequest({
    required this.sourceBase,
    required this.workRj,
    required this.workId,
    required this.writer,
    required this.items,
  });
}

class KtCacheSyncReport {
  int saved = 0;
  int skipped = 0;
  int failed = 0;
  int written = 0;
  int notWritten = 0;
  bool missingSource = false;
  final failures = <KikoeruWritebackStatus, int>{};
  final errorDetails = <String>[];
  final errors = <({String jobId, String name, Object error})>[];

  void writebackFailed(KikoeruWritebackStatus status, {String? detail}) {
    notWritten++;
    failures.update(status, (count) => count + 1, ifAbsent: () => 1);
    if (detail != null && detail.isNotEmpty) {
      errorDetails.add(detail);
    }
  }
}

class _PendingRemoteItem {
  final String workRj;
  final int workId;
  final String trackPath;
  final String content;

  const _PendingRemoteItem({
    required this.workRj,
    required this.workId,
    required this.trackPath,
    required this.content,
  });
}

/// Saves cached KT lyrics locally first, then optionally writes them back to
/// configured Kikoeru servers via `/api/files/:id/*` using a user-chosen plan.
class KtCacheSync {
  final Future<String> Function(String url) download;
  final Future<void> Function(String workId, String path, String content) save;
  final Future<List<MediaNode>> Function(String base, int id) loadTracks;
  final KikoeruWritebackCredentials Function(String base) credentials;
  final Future<KikoeruWritebackPlan?> Function(KtCacheWritebackRequest request)?
  choosePlan;
  final String Function(String trackPath)? defaultDirForTrack;
  final bool autoWriteback;
  final KikoeruWritebackConflictStrategy onConflict;
  final KikoeruLyricsWriteback? Function(
    String base,
    KikoeruWritebackCredentials Function() credentials,
  )?
  writerFactory;
  final Map<String, String> _configuredBases;
  final String? legacySourceBase;

  KtCacheSync({
    required this.download,
    required this.save,
    required this.loadTracks,
    required this.credentials,
    required Iterable<String> configuredBases,
    this.choosePlan,
    this.defaultDirForTrack,
    this.autoWriteback = false,
    this.onConflict = KikoeruWritebackConflictStrategy.rename,
    this.writerFactory,
    this.legacySourceBase,
  }) : _configuredBases = _bindSites(configuredBases);

  static Map<String, String> _bindSites(Iterable<String> sites) {
    final bindings = <String, String>{};
    for (final site in sites) {
      final normalized = KikoeruWritebackAccess.normalizeBase(site);
      if (normalized != null) {
        bindings.putIfAbsent(
          normalized,
          () => site.trim().replaceFirst(RegExp(r'/+$'), ''),
        );
      }
    }
    return bindings;
  }

  KikoeruLyricsWriteback? _createWriter(String base) {
    if (writerFactory != null) {
      return writerFactory!(base, () => credentials(base));
    }
    return KikoeruLyricsWriteback.connect(
      base,
      credentials: () => credentials(base),
    );
  }

  Future<KtCacheSyncReport> run(List<KtCachedResult> entries) async {
    final report = KtCacheSyncReport();
    final localTargets = <String>{};
    final remoteTargets = <String>{};
    final writers = <String, KikoeruLyricsWriteback>{};
    final metadata = <String, Future<Map<String, List<MediaNode>>>>{};
    final groupedRemote = <String, List<_PendingRemoteItem>>{};
    try {
      for (final entry in entries) {
        final work = entry.workId.trim().toUpperCase();
        final origin = entry.sourceBase?.trim();
        final source = KikoeruWritebackAccess.normalizeBase(
          origin == null || origin.isEmpty ? legacySourceBase : origin,
        );
        // Keep the configured spelling for token lookup and media-cache keys.
        final dlsite = source == DlsitePlaySession.origin;
        final base = dlsite ? null : _configuredBases[source];
        if (origin?.isNotEmpty == true && base == null && !dlsite) {
          report.missingSource = true;
        }
        for (final file in entry.files) {
          if (file.trackPath.isEmpty || file.downloadUrl.isEmpty) {
            report.skipped++;
            continue;
          }
          final path = ktLyricsRelativePath(work, file.trackPath);
          final local = localTargets.add('$work\u0000$path');
          if (!local) report.skipped++;
          final remote =
              base != null &&
              remoteTargets.add(
                '$base\u0000$work\u0000${file.trackPath.replaceAll('\\', '/')}',
              );
          if (!local && !remote) continue;
          var localSaved = !local;
          try {
            final content = await download(file.downloadUrl);
            if (ApiService.parseLyrics(content).isEmpty) {
              throw const FormatException('Invalid cached lyrics');
            }
            if (local) {
              await save(work, path, content);
              report.saved++;
              localSaved = true;
            }
            if (!remote) {
              if (local && !dlsite) report.notWritten++;
              continue;
            }
            final id = RegExp(r'^[A-Z]{2}[0-9]+$').hasMatch(work)
                ? ApiService.apiIdFromRj(work)
                : null;
            if (id == null || id <= 0) {
              report.writebackFailed(KikoeruWritebackStatus.sourceUnavailable);
              continue;
            }
            final trackKey = '$base|$id';
            final Map<String, List<MediaNode>> index;
            try {
              index = await metadata.putIfAbsent(
                trackKey,
                () => loadTracks(base, id).then(_indexTracks),
              );
            } catch (_) {
              metadata.remove(trackKey);
              report.writebackFailed(KikoeruWritebackStatus.sourceUnavailable);
              continue;
            }
            final matches =
                index[file.trackPath.replaceAll('\\', '/')] ?? const [];
            if (matches.length != 1) {
              report.writebackFailed(KikoeruWritebackStatus.sourceUnavailable);
              continue;
            }
            final track = matches.single;
            groupedRemote
                .putIfAbsent('$base\u0000$id', () => [])
                .add(
                  _PendingRemoteItem(
                    workRj: work,
                    workId: id,
                    trackPath: track.path,
                    content: content,
                  ),
                );
          } catch (error) {
            if (!localSaved) {
              report.failed++;
              report.errors.add((
                jobId: entry.jobId,
                name: file.name,
                error: error,
              ));
            } else {
              report.writebackFailed(KikoeruWritebackStatus.failed);
            }
          }
        }
      }

      if (choosePlan == null && !autoWriteback) {
        for (final group in groupedRemote.values) {
          report.notWritten += group.length;
        }
        return report;
      }

      for (final entry in groupedRemote.entries) {
        final sep = entry.key.indexOf('\u0000');
        final base = entry.key.substring(0, sep);
        final items = entry.value;
        final workId = items.first.workId;
        final workRj = items.first.workRj;

        final writer = writers.putIfAbsent(base, () => _createWriter(base)!);
        final capability = await writer.checkCapability();
        if (capability != KikoeruWritebackStatus.allowed) {
          for (var i = 0; i < items.length; i++) {
            report.writebackFailed(capability);
          }
          continue;
        }
        final tree = await writer.fetchTree(workId);
        if (tree == null) {
          for (var i = 0; i < items.length; i++) {
            report.writebackFailed(
              writer.status,
              detail: writer.lastErrorMessage,
            );
          }
          continue;
        }
        if (!tree.writable) {
          for (var i = 0; i < items.length; i++) {
            report.writebackFailed(KikoeruWritebackStatus.remoteReadonly);
          }
          continue;
        }

        final requestItems = [
          for (final item in items)
            KikoeruWritebackItem(
              trackPath: item.trackPath,
              defaultDir: (defaultDirForTrack ?? suggestedTrackDir)(
                item.trackPath,
              ),
              defaultFileName: suggestedLrcFileName(item.trackPath),
            ),
        ];
        final plan = choosePlan != null
            ? await choosePlan!(
                KtCacheWritebackRequest(
                  sourceBase: base,
                  workRj: workRj,
                  workId: workId,
                  writer: writer,
                  items: requestItems,
                ),
              )
            : KikoeruWritebackPlan(
                onConflict: onConflict,
                existingDirs: tree.existingDirectories,
                targets: [
                  for (final reqItem in requestItems)
                    KikoeruWritebackFileTarget(
                      trackPath: reqItem.trackPath,
                      targetDir: reqItem.defaultDir,
                      fileName: reqItem.defaultFileName,
                    ),
                ],
              );
        if (plan == null) {
          report.notWritten += items.length;
          continue;
        }

        final targetByPath = {
          for (final target in plan.targets) target.trackPath: target,
        };
        final knownDirs = Set<String>.of(plan.existingDirs);
        var wroteAny = false;
        for (final item in items) {
          final target = targetByPath[item.trackPath];
          if (target == null) {
            report.notWritten++;
            continue;
          }
          final result = await writer.upload(
            workId: workId,
            targetDir: target.targetDir,
            fileName: target.fileName,
            content: item.content,
            onConflict: plan.onConflict,
            knownExistingDirs: knownDirs,
          );
          if (result.success) {
            report.written++;
            wroteAny = true;
          } else {
            report.writebackFailed(result.status, detail: result.errorMessage);
          }
        }
        if (wroteAny) {
          ApiService.invalidateTracks(base, workId);
        }
      }
      return report;
    } finally {
      for (final writer in writers.values) {
        writer.close();
      }
    }
  }

  static Map<String, List<MediaNode>> _indexTracks(List<MediaNode> nodes) {
    final index = <String, List<MediaNode>>{};
    final pending = [...nodes];
    while (pending.isNotEmpty) {
      final node = pending.removeLast();
      if (node.isDir) {
        pending.addAll(node.children);
      } else {
        index.putIfAbsent(node.path.replaceAll('\\', '/'), () => []).add(node);
      }
    }
    return index;
  }
}
