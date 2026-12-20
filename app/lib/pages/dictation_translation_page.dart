import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data.dart';
import '../services/api_service.dart';
import '../services/app_log.dart';
import '../services/kikoeru_lyrics_writeback.dart';
import '../services/kikoeru_writeback_access.dart';
import '../services/kikoeru_writeback_site.dart';
import '../l10n/writeback_strings.dart';
import '../services/kt_service.dart';
import '../services/kt_settings_cipher.dart';
import '../services/kt_cache_sync.dart';
import '../services/dictation_queue.dart';
import '../widgets/dictation_queue_list.dart';
import '../widgets/kikoeru_writeback_dialog.dart';
import '../l10n/generated/app_localizations.dart';
import '../services/lyrics_library_service.dart';
import '../services/settings_store.dart';
import '../smooth_scroll.dart';
import '../theme.dart';
import '../l10n/strings.dart';

class DictationTranslationPage extends StatefulWidget {
  final AppState app;
  final Work? work;
  final List<MediaNode> tracks;
  final bool automaticallyMatched;

  const DictationTranslationPage({
    super.key,
    required this.app,
    this.work,
    this.tracks = const [],
    this.automaticallyMatched = false,
  });

  @override
  State<DictationTranslationPage> createState() =>
      _DictationTranslationPageState();
}

class _DictationTranslationPageState extends State<DictationTranslationPage> {
  static const _localEndpoint = '127.0.0.1:2370';
  late final TextEditingController _networkController;
  late final TextEditingController _usernameController;
  late final TextEditingController _passwordController;
  late bool _useLocal;
  late bool _writebackEnabled;
  late WritebackDefaultLocation _writebackLocation;
  late KikoeruWritebackConflictStrategy _writebackConflict;
  final _writebackTooltipKey = GlobalKey<TooltipState>();
  late final DictationQueue _session;
  bool _testing = false;
  bool _obscurePassword = true;
  bool _syncing = false;

  AppState get app => widget.app;
  Palette get p => Theme.of(context).brightness == Brightness.dark
      ? AppColors.dark
      : AppColors.light;

  @override
  void initState() {
    super.initState();
    _session = DictationQueue.forApp(widget.app);
    if (widget.work != null && widget.tracks.isNotEmpty) {
      final base = ApiService.resolveBase(app);
      final token = app.isDlsite ? null : ApiService.tokenFor(app, base);
      final site = app.customServer && app.customSites.isNotEmpty
          ? app.customSites[app.customServerIdx]
          : null;
      _session.enqueue(
        work: widget.work!,
        tracks: widget.tracks,
        automaticallyMatched: widget.automaticallyMatched,
        sourceBase: app.isDlsite ? base : site?.url,
        sourceLoginEpoch: app.isDlsite ? app.dlsiteSessionEpoch : null,
        sourceHeaders: token == null || token.isEmpty
            ? const {}
            : {'Authorization': 'Bearer $token'},
      );
    }
    _session.addListener(_onSessionChanged);
    widget.app.addListener(_onAppChanged);
    _useLocal =
        !Platform.isAndroid &&
        SettingsStore.get('kt_connection_mode') != 'network';
    _lastCanWriteback = showDictationWritebackOption(widget.app);
    _writebackEnabled = SettingsStore.get('kt_writeback_enabled') == '1';
    _writebackLocation = WritebackDefaultLocation(
      mode: WritebackLocationMode.fromStorage(
        SettingsStore.get('kt_writeback_loc_mode'),
      ),
      customBase: WritebackCustomPathBase.fromStorage(
        SettingsStore.get('kt_writeback_custom_base'),
      ),
      customFolder: SettingsStore.get('kt_writeback_custom_folder') ?? '',
    );
    _writebackConflict = KikoeruWritebackConflictStrategy.fromStorage(
      SettingsStore.get('kt_writeback_conflict'),
    );
    _networkController = TextEditingController(
      text: SettingsStore.get('kt_network_endpoint') ?? '',
    );
    _usernameController = TextEditingController(
      text: SettingsStore.get('kt_username') ?? KtService.defaultUsername,
    );
    _passwordController = TextEditingController(
      text: SettingsStore.get('kt_password') ?? KtService.defaultPassword,
    );
  }

  @override
  void dispose() {
    widget.app.removeListener(_onAppChanged);
    _session.removeListener(_onSessionChanged);
    _networkController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _onSessionChanged() {
    if (mounted) setState(() {});
  }

  bool _lastCanWriteback = false;

  void _onAppChanged() {
    final canWriteback = showDictationWritebackOption(widget.app);
    if (mounted && canWriteback != _lastCanWriteback) {
      _lastCanWriteback = canWriteback;
      setState(() {});
    }
  }

  List<MediaNode> get _tracks => _session.tracks;
  String get _endpoint => _useLocal ? _localEndpoint : _networkController.text;
  double get _progress {
    if (_tracks.isEmpty) return 0;
    return ((_session.finishedFiles + _session.stageFraction) / _tracks.length)
        .clamp(0.0, 1.0);
  }

  void _persistConnection() {
    SettingsStore.set('kt_connection_mode', _useLocal ? 'local' : 'network');
    SettingsStore.set('kt_network_endpoint', _networkController.text.trim());
    SettingsStore.set('kt_username', _usernameController.text.trim());
    SettingsStore.set('kt_password', _passwordController.text);
  }

  KtService _service() {
    final username = _usernameController.text.trim();
    final password = _passwordController.text;
    if (username.isEmpty || password.isEmpty) {
      throw FormatException(
        context.l10n.dictationTranslationPageServiceFormatException2,
      );
    }
    if (username.contains(':')) {
      throw FormatException(
        context.l10n.dictationTranslationPageServiceFormatException,
      );
    }
    return KtService(_endpoint, username: username, password: password);
  }

  Future<void> _testConnection() async {
    final l10n = context.l10n;
    if (_testing) return;
    setState(() => _testing = true);
    KtService? service;
    try {
      service = _service();
      final result = await service.health();
      if (result['ok'] != true) {
        throw FormatException(
          l10n.dictationTranslationPageTestConnectionFormatException,
        );
      }
      _persistConnection();
      _toast(l10n.dictationTranslationPageTestConnectionToast);
    } catch (error) {
      _toast(
        l10n.dictationTranslationPageTestConnectionToast2((error).toString()),
      );
    } finally {
      service?.close();
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _openKikoetaTranslDownload() async {
    final l10n = context.l10n;
    final opened = await launchUrl(
      Uri.parse('https://github.com/chenflxs/kikoeta-transl'),
      mode: LaunchMode.externalApplication,
    );
    if (!opened) {
      _toast(l10n.dictationTranslationPageOpenKikoetaTranslDownloadToast);
    }
  }

  Future<void> _openConsole() async {
    final l10n = context.l10n;
    if (_session.running || _syncing) {
      _toast(l10n.dictationTranslationPageConsoleRunning);
      return;
    }

    final candidates = <({KtService service, bool remote})>[];
    ({KtService service, bool remote})? active;
    var loaded = false;
    try {
      final username = _usernameController.text.trim();
      final password = _passwordController.text;
      final configured = _service().endpoint;
      candidates.add((
        service: KtService(configured, username: username, password: password),
        remote: true,
      ));
      // 旧版 KT 的设置接口只在本机控制端口（默认 18765）提供，保留回退以兼容。
      final control = 'http://${Uri.parse(configured).host}:18765';
      if (control != configured) {
        candidates.add((
          service: KtService(control, username: username, password: password),
          remote: false,
        ));
      }

      Map<String, dynamic>? settings;
      Object? lastError;
      for (final candidate in candidates) {
        try {
          settings = candidate.remote
              ? await candidate.service.readRemoteSettings()
              : await candidate.service.readSettings();
          active = candidate;
          break;
        } catch (error) {
          lastError = error;
        }
      }
      if (settings == null || active == null) {
        _toast(
          l10n.dictationTranslationPageConsoleLoadFailed(
            (lastError ?? '').toString(),
          ),
        );
        return;
      }
      loaded = true;
      if (!mounted) return;

      final updated = await showDialog<Map<String, dynamic>>(
        context: context,
        builder: (_) => _KtConsoleDialog(
          settings: settings!,
          remote: active!.remote,
          password: password,
        ),
      );
      if (updated == null || !mounted) return;
      if (active.remote) {
        await active.service.writeRemoteSettings(updated);
      } else {
        await active.service.writeSettings(updated);
      }
      if (mounted) _toast(l10n.dictationTranslationPageConsoleSaved);
    } catch (error) {
      if (mounted) {
        final text = (error).toString();
        _toast(
          loaded
              ? l10n.dictationTranslationPageConsoleSaveFailed(text)
              : l10n.dictationTranslationPageConsoleLoadFailed(text),
        );
      }
    } finally {
      for (final candidate in candidates) {
        if (candidate.service != active?.service) candidate.service.close();
      }
      active?.service.close();
    }
  }

  Future<void> _start({bool restartCancelled = true}) async {
    final l10n = context.l10n;
    if (_session.running ||
        !(restartCancelled ? _session.canStart : _session.hasPending)) {
      return;
    }
    KtService? service;
    try {
      final connection = _service();
      service = connection;
      _session.activeService = connection;
      _persistConnection();
      if (restartCancelled) _session.restartCancelled();
      await _session.run((entry) => _processEntry(connection, entry, l10n));
    } catch (error, stack) {
      AppLog.recordError('dictation start queue', error, stack);
      _appendLog(l10n.dictationTranslationPageStartAppendLog(error.toString()));
      _toast(l10n.dictationTranslationPageStartToast(error.toString()));
    } finally {
      service?.close();
      _session.activeService = null;
    }
  }

  // Connection and strings are captured before navigation can dispose this page.
  Future<DictationQueueStatus> _processEntry(
    KtService connection,
    DictationQueueEntry entry,
    AppLocalizations l10n,
  ) async {
    final currentWork = entry.work;
    final tracks = entry.tracks;
    final pausedJob = entry.backendJob;
    final isDlsitePlay = _isDlsitePlayBase(entry.sourceBase);
    bool loginChanged() =>
        isDlsitePlay &&
        (!app.hasDlsiteSession ||
            app.dlsiteSessionEpoch != entry.sourceLoginEpoch);
    final service = pausedJob?.connect() ?? connection;
    _session.activeService = service;
    var submissionAttempted = false;
    var terminalObserved = false;
    _appendLog(l10n.dictationQueueProcessing(entry.label));
    try {
      if (loginChanged()) return DictationQueueStatus.failed;
      if (tracks.isEmpty) {
        throw FormatException(l10n.dictationTranslationPageStartToast3);
      }
      final missing = tracks.where((track) {
        final url = track.downloadUrl ?? track.url;
        return url == null || url.isEmpty;
      }).length;
      if (missing > 0) {
        throw FormatException(
          l10n.dictationTranslationPageStartToast4(missing.toString()),
        );
      }
      await service.health();
      if (loginChanged()) return DictationQueueStatus.cancelled;
      if (_session.stopRequested) return DictationQueueStatus.cancelled;
      if (_session.preemptRequested) return DictationQueueStatus.pending;
      final sources = <KtSourceFile>[];
      for (var i = 0; i < tracks.length; i++) {
        if (_session.stopRequested) return DictationQueueStatus.cancelled;
        if (_session.preemptRequested) return DictationQueueStatus.pending;
        if (loginChanged()) return DictationQueueStatus.cancelled;
        final track = tracks[i];
        final url = await ApiService.resolveMediaUrl(
          app,
          track.downloadUrl ?? track.url!,
        );
        if (_session.stopRequested || loginChanged()) {
          return DictationQueueStatus.cancelled;
        }
        if (_session.preemptRequested) return DictationQueueStatus.pending;
        sources.add(
          KtSourceFile(
            url: url,
            name: ktUploadName(i, track.title),
            headers: entry.sourceHeaders,
          ),
        );
      }
      submissionAttempted = true;
      final created = await service.startOrRecoverJob(
        sources,
        existingJobId: pausedJob?.jobId,
        cacheWorkId: currentWork.rj,
        cacheSourceBase: entry.sourceBase,
        cacheTrackPaths: tracks.map((track) => track.path).toList(),
      );
      if (loginChanged()) {
        final submittedJobId = created['job_id']?.toString() ?? '';
        if (submittedJobId.isNotEmpty) {
          _session.jobId = submittedJobId;
          await _cancelSubmittedJob(service, submittedJobId, l10n);
        }
        return DictationQueueStatus.cancelled;
      }
      final jobId = created['job_id']?.toString() ?? '';
      if (jobId.isEmpty) {
        throw FormatException(
          l10n.dictationTranslationPageStartFormatException,
        );
      }
      _session.jobId = jobId;
      entry.backendJob = service.reference(jobId);
      if (_session.stopRequested) {
        await _cancelSubmittedJob(service, jobId, l10n);
      } else if (_session.preemptRequested) {
        await _preemptSubmittedJob(service, jobId, l10n);
      }
      _appendLog(
        l10n.dictationTranslationPageStartAppendLog2(
          (jobId).toString(),
          (tracks.length).toString(),
        ),
      );
      _session.update(
        () => _session.stage = l10n.dictationTranslationPageStartUpdate2,
      );

      var cursor = (created['event_cursor'] as num?)?.toInt() ?? 0;
      _session.update(() {
        _session.finishedFiles =
            (created['completed_files'] as num?)?.toInt() ?? 0;
      });
      var closed = false;
      while (!closed) {
        final batch = await service.events(jobId, cursor);
        if (loginChanged() && !_session.stopRequested) {
          _session.stopRequested = true;
          await _cancelSubmittedJob(service, jobId, l10n);
        }
        cursor = batch.cursor;
        closed = batch.closed;
        for (final event in batch.events) {
          _applyEvent(event);
          if (event['type'] == 'job_done') closed = true;
        }
      }

      final job = await service.job(jobId);
      if (loginChanged() && !_session.stopRequested) {
        _session.stopRequested = true;
        await _cancelSubmittedJob(service, jobId, l10n);
      }
      final status = job['status']?.toString() ?? 'failed';
      if (status == 'completed' ||
          status == 'failed' ||
          status == 'cancelled' ||
          status == 'paused') {
        terminalObserved = true;
        _session.update(() {
          _session.stage = l10n.dictationTranslationPageStartUpdate5;
          if (status == 'completed') {
            _session.finishedFiles = tracks.length;
          } else {
            _session.finishedFiles =
                (job['completed_files'] as num?)?.toInt() ??
                _session.finishedFiles;
          }
          _session.stageFraction = 0;
        });
        try {
          _session.savedFiles = await _saveOutputs(service, job, entry, l10n);
        } catch (error, stack) {
          // The backend checkpoint remains resumable even if writing an
          // already finished lyric to the local library fails.
          if (status != 'paused') rethrow;
          AppLog.recordError('dictation save paused outputs', error, stack);
          _appendLog(
            l10n.dictationTranslationPageStartAppendLog(error.toString()),
          );
          _toast(l10n.dictationTranslationPageStartToast(error.toString()));
        }
        if (_session.savedFiles > 0) {
          _appendLog(
            l10n.dictationTranslationPageStartAppendLog3(
              (currentWork.rj).toString(),
              (_session.savedFiles).toString(),
            ),
          );
        }
      }
      if (status == 'completed') {
        if (_session.savedFiles == 0) {
          throw FormatException(
            l10n.dictationTranslationPageStartFormatException2,
          );
        }
        _session.update(
          () => _session.stage = l10n.dictationTranslationPageStartUpdate4,
        );
        return DictationQueueStatus.completed;
      } else if (status == 'paused') {
        _session.update(() => _session.stage = l10n.dictationQueuePending);
        return DictationQueueStatus.pending;
      } else if (status == 'cancelled') {
        _session.update(
          () => _session.stage = l10n.dictationTranslationPageStartUpdate3,
        );
        return DictationQueueStatus.cancelled;
      } else {
        throw Exception(
          job['error']?.toString().trim().isNotEmpty == true
              ? job['error'].toString()
              : l10n.dictationTranslationPageStartException,
        );
      }
    } catch (error, stack) {
      AppLog.recordError('dictation process work', error, stack);
      // A polling/submission error does not prove the backend stopped. Pause
      // rather than submit another work while the first job may still run.
      if (submissionAttempted && !terminalObserved) {
        _session.stopRequested = true;
      }
      _appendLog(l10n.dictationTranslationPageStartAppendLog(error.toString()));
      _session.update(
        () => _session.stage = l10n.dictationTranslationPageStartUpdate,
      );
      _toast(l10n.dictationTranslationPageStartToast(error.toString()));
      return DictationQueueStatus.failed;
    } finally {
      if (!identical(service, connection)) service.close();
    }
  }

  Future<int> _saveOutputs(
    KtService service,
    Map<String, dynamic> job,
    DictationQueueEntry entry,
    AppLocalizations l10n,
  ) async {
    final rawResults = job['results'];
    if (rawResults is! List) return 0;
    final files = job['files'];
    final tracks = entry.tracks;
    final work = entry.work;
    final workId = work.apiId;
    final sourceBase = entry.sourceBase;
    final isCustomWork =
        job['status'] == 'completed' &&
        workId != null &&
        sourceBase != null &&
        !_isDlsitePlayBase(sourceBase);
    var saved = 0;
    final savedItems = <({String trackPath, String content})>[];
    for (
      var index = 0;
      index < rawResults.length && index < tracks.length;
      index++
    ) {
      final raw = rawResults[index];
      if (raw is! Map || raw['status'] != 'done') continue;
      final trackIndex =
          (raw['file_index'] as num?)?.toInt() ??
          (files is List ? files.indexOf(raw['path']) : index);
      if (trackIndex < 0 || trackIndex >= tracks.length) continue;
      final urls = raw['download_urls'];
      if (urls is! List || urls.isEmpty) continue;
      String? lrcUrl;
      final outputs = raw['outputs'];
      if (outputs is List) {
        for (var i = 0; i < outputs.length && i < urls.length; i++) {
          if (outputs[i].toString().toLowerCase().endsWith('.lrc')) {
            lrcUrl = urls[i].toString();
            break;
          }
        }
      }
      final bytes = await service.download(lrcUrl ?? urls.first.toString());
      final content = utf8.decode(bytes, allowMalformed: true);
      final track = tracks[trackIndex];
      await LyricsLibraryService.instance.saveTranslatedLyrics(
        workId: work.rj,
        relativePath: ktLyricsRelativePath(work.rj, track.path),
        content: content,
      );
      saved++;
      if (isCustomWork && lrcUrl != null) {
        savedItems.add((trackPath: track.path, content: content));
      }
    }
    if (isCustomWork && savedItems.isNotEmpty) {
      if (!_writebackEnabled) {
        // Keep paths so toggling writeback on later allows manual upload.
        entry.pendingWritebackPaths.addAll(savedItems.map((e) => e.trackPath));
      } else {
        final writer = KikoeruLyricsWriteback.connect(
          sourceBase,
          credentials: () => writebackCredentialsFor(widget.app, sourceBase),
        );
        if (writer != null) {
          var wroteCount = 0;
          final failures = <String>{};
          try {
            final capability = await writer.checkCapability();
            if (capability == KikoeruWritebackStatus.unsupported) {
              entry.writebackUnsupported = true;
              _appendLog(l10n.writebackUnsupported);
            } else if (capability != KikoeruWritebackStatus.allowed) {
              entry.pendingWritebackPaths.addAll(
                savedItems.map((e) => e.trackPath),
              );
              failures.add(capability.label(l10n));
            } else {
              final tree = await writer.fetchTree(workId);
              if (tree == null) {
                entry.pendingWritebackPaths.addAll(
                  savedItems.map((e) => e.trackPath),
                );
                final label = writer.status.label(l10n);
                final detail = writer.lastErrorMessage;
                failures.add(
                  detail != null && detail.isNotEmpty
                      ? '$label: $detail'
                      : label,
                );
              } else if (!tree.writable) {
                _appendLog(l10n.writebackRemoteReadonly);
              } else {
                final knownDirs = Set<String>.of(tree.existingDirectories);
                for (final item in savedItems) {
                  final targetDir = _writebackLocation.resolveDirForTrack(
                    item.trackPath,
                  );
                  final fileName = suggestedLrcFileName(item.trackPath);
                  final result = await writer.upload(
                    workId: workId,
                    targetDir: targetDir,
                    fileName: fileName,
                    content: item.content,
                    onConflict: _writebackConflict,
                    knownExistingDirs: knownDirs,
                  );
                  if (result.success) {
                    entry.pendingWritebackPaths.remove(item.trackPath);
                    wroteCount++;
                    final path =
                        result.savedPath ??
                        joinWorkRelativePath(targetDir, fileName);
                    _appendLog(l10n.writebackSavedPath(path));
                  } else {
                    entry.pendingWritebackPaths.add(item.trackPath);
                    final label = result.status.label(l10n);
                    final detail = result.errorMessage;
                    failures.add(
                      detail != null && detail.isNotEmpty
                          ? '$label: $detail'
                          : label,
                    );
                  }
                }
              }
            }
          } catch (error) {
            entry.pendingWritebackPaths.addAll(
              savedItems.map((e) => e.trackPath),
            );
            failures.add(
              '${KikoeruWritebackStatus.failed.label(l10n)}: $error',
            );
          } finally {
            writer.close();
            if (wroteCount > 0) {
              ApiService.invalidateTracks(sourceBase, workId);
            }
            for (final failure in failures) {
              _appendLog(failure);
            }
            if (failures.isNotEmpty) {
              _appendLog(l10n.dictationSourceWritebackFailed);
            }
          }
        }
      }
    }
    return saved;
  }

  void _applyEvent(Map<String, dynamic> event) {
    final type = event['type']?.toString() ?? '';
    final message = event['message']?.toString() ?? '';
    if (message.isNotEmpty) _appendLog(message);
    _session.update(() {
      if (type == 'status') {
        final stage = event['stage']?.toString() ?? '';
        _session.stage = message.isEmpty ? stage : message;
        _session.stageFraction = switch (stage) {
          'running' => 0.02,
          'transcoding' => 0.12,
          'asr' => 0.38,
          'correcting' => 0.62,
          'translating' => 0.74,
          'exporting' => 0.92,
          _ => _session.stageFraction,
        };
      } else if (type == 'file_done' || type == 'file_error') {
        _session.finishedFiles = (_session.finishedFiles + 1).clamp(
          0,
          _session.tracks.length,
        );
        _session.stageFraction = 0;
      }
    });
  }

  void _appendLog(String message) {
    _session.appendLog(message);
  }

  Future<void> _retryEntry(DictationQueueEntry entry) async {
    if (_syncing || !_session.retry(entry)) return;
    if (!_session.running) await _start(restartCancelled: false);
  }

  Future<void> _writebackEntry(DictationQueueEntry entry) async {
    final base = entry.sourceBase;
    final id = entry.work.apiId;
    if (base == null ||
        id == null ||
        _isDlsitePlayBase(base) ||
        entry.retryingWriteback ||
        entry.writebackUnsupported ||
        !mounted) {
      return;
    }
    final pendingTracks = entry.tracks
        .where((track) => entry.pendingWritebackPaths.contains(track.path))
        .toList();
    if (pendingTracks.isEmpty) return;

    final writer = KikoeruLyricsWriteback.connect(
      base,
      credentials: () => writebackCredentialsFor(widget.app, base),
    );
    if (writer == null) return;

    final l10n = context.l10n;
    final items = [
      for (final track in pendingTracks)
        KikoeruWritebackItem(
          trackPath: track.path,
          defaultDir: _writebackLocation.resolveDirForTrack(track.path),
          defaultFileName: suggestedLrcFileName(track.path),
        ),
    ];

    try {
      final plan = await showKikoeruWritebackDialog(
        context,
        workLabel: entry.label,
        workTitle: entry.work.title,
        workId: id,
        writer: writer,
        items: items,
        initialConflict: _writebackConflict,
      );
      if (plan == null || !mounted) return;

      final targetByPath = {
        for (final target in plan.targets) target.trackPath: target,
      };
      final knownDirs = Set<String>.of(plan.existingDirs);
      _session.update(() => entry.retryingWriteback = true);
      final failures = <String>{};
      var wroteCount = 0;
      try {
        for (final track in pendingTracks) {
          final target = targetByPath[track.path];
          if (target == null) continue;
          final local = await LyricsLibraryService.instance.readForTranslation(
            workId: entry.work.rj,
            relativePath: ktLyricsRelativePath(entry.work.rj, track.path),
          );
          if (local == null) {
            failures.add(
              KikoeruWritebackStatus.localLyricsMissing.label(l10n),
            );
            continue;
          }
          final result = await writer.upload(
            workId: id,
            targetDir: target.targetDir,
            fileName: target.fileName,
            content: local.sourceText,
            onConflict: plan.onConflict,
            knownExistingDirs: knownDirs,
          );
          if (result.success) {
            entry.pendingWritebackPaths.remove(track.path);
            wroteCount++;
            final path =
                result.savedPath ??
                joinWorkRelativePath(target.targetDir, target.fileName);
            _appendLog(l10n.writebackSavedPath(path));
          } else {
            final label = result.status.label(l10n);
            final detail = result.errorMessage;
            failures.add(
              detail != null && detail.isNotEmpty ? '$label: $detail' : label,
            );
          }
        }
      } catch (error) {
        failures.add('${KikoeruWritebackStatus.failed.label(l10n)}: $error');
      } finally {
        if (wroteCount > 0) ApiService.invalidateTracks(base, id);
        _session.update(() => entry.retryingWriteback = false);
        for (final failure in failures) {
          _appendLog(failure);
        }
        if (failures.isNotEmpty && mounted) {
          _toast('${l10n.dictationSourceWritebackFailed} ${failures.first}');
        } else if (wroteCount > 0 && mounted) {
          _toast(l10n.writebackSuccessSummary(wroteCount.toString()));
        }
      }
    } finally {
      writer.close();
    }
  }

  bool _isDlsitePlayBase(String? sourceBase) {
    final uri = sourceBase == null ? null : Uri.tryParse(sourceBase.trim());
    return uri?.scheme == 'https' &&
        uri?.host.toLowerCase() == 'play.dlsite.com';
  }

  Future<void> _jumpEntry(DictationQueueEntry entry) async {
    final l10n = context.l10n;
    if (!_session.jumpAhead(entry)) return;
    final service = _session.activeService;
    final jobId = _session.jobId;
    if (service != null && jobId != null) {
      await _preemptSubmittedJob(service, jobId, l10n);
    }
  }

  Future<void> _preemptSubmittedJob(
    KtService service,
    String jobId,
    AppLocalizations l10n,
  ) async {
    if (_session.jobId != jobId ||
        !_session.preemptRequested ||
        _session.preempting ||
        _session.stopRequested) {
      return;
    }
    final revision = _session.runRevision;
    _session.update(() => _session.preempting = true);
    try {
      await service.preempt(jobId);
    } catch (error) {
      if (_session.jobId != jobId || _session.runRevision != revision) return;
      _session.update(() {
        _session.preemptRequested = false;
        _session.preempting = false;
      });
      _toast(l10n.dictationTranslationPageStartToast(error.toString()));
    }
  }

  Future<void> _deleteEntry(DictationQueueEntry entry) async {
    if (entry.status == DictationQueueStatus.running) {
      await _cancel(deleteOnFinish: true);
    } else {
      _session.remove(entry);
    }
  }

  Future<void> _clearQueue() async {
    final current = _session.current;
    _session.clear();
    if (current?.status == DictationQueueStatus.running) {
      await _cancel(deleteOnFinish: true);
    }
  }

  Future<void> _cancel({bool deleteOnFinish = false}) async {
    final l10n = context.l10n;
    final service = _session.activeService;
    if (!_session.running || service == null) return;
    if (_session.cancelling) {
      if (deleteOnFinish) _session.update(() => _session.deleteOnFinish = true);
      return;
    }
    _session.update(() {
      _session.stopRequested = true;
      _session.cancelling = true;
      _session.deleteOnFinish = deleteOnFinish;
    });
    final jobId = _session.jobId;
    if (jobId != null) await _cancelSubmittedJob(service, jobId, l10n);
  }

  Future<void> _cancelSubmittedJob(
    KtService service,
    String jobId,
    AppLocalizations l10n,
  ) async {
    final revision = _session.runRevision;
    try {
      await service.cancel(jobId);
      if (_session.jobId == jobId && _session.runRevision == revision) {
        _appendLog(l10n.dictationTranslationPageCancelAppendLog);
      }
    } catch (error) {
      if (_session.jobId != jobId || _session.runRevision != revision) return;
      _toast(l10n.dictationTranslationPageCancelToast(error.toString()));
      _session.update(() {
        _session.cancelling = false;
        _session.stopRequested = false;
        _session.deleteOnFinish = false;
      });
    }
  }

  Future<String?> _chooseCachedWritebackSite(List<CustomSite> sites) =>
      showDialog<String>(
        context: context,
        builder: (ctx) => SimpleDialog(
          title: Text(ctx.l10n.cacheWritebackLegacyTitle),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
              child: Text(ctx.l10n.cacheWritebackLegacyHint),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx),
              child: Text(ctx.l10n.cacheWritebackLocalOnly),
            ),
            for (final site in sites)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, site.url),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(site.alias),
                    Text(site.url, style: Theme.of(ctx).textTheme.bodySmall),
                  ],
                ),
              ),
          ],
        ),
      );

  Future<void> _syncCachedResults() async {
    final l10n = context.l10n;
    if (_syncing || _session.running) return;
    KtService? service;
    var saved = 0;
    var skipped = 0;
    var failed = 0;
    try {
      setState(() => _syncing = true);
      service = _service();
      _persistConnection();
      final entries = await service.cachedResults();
      if (entries.isEmpty) {
        _toast(l10n.dictationTranslationPageSyncCachedResultsToast2);
        return;
      }
      _appendLog(
        l10n.dictationTranslationPageSyncCachedResultsAppendLog4(
          (entries.length).toString(),
        ),
      );
      final sites = app.customSites
          .where(
            (site) => KikoeruWritebackAccess.normalizeBase(site.url) != null,
          )
          .toList();
      final hasLegacy = entries.any(
        (entry) => entry.sourceBase?.trim().isNotEmpty != true,
      );
      final legacyBase =
          _writebackEnabled && hasLegacy && sites.isNotEmpty && mounted
          ? await _chooseCachedWritebackSite(sites)
          : null;
      if (!mounted) return;
      final connection = service;
      final report = await KtCacheSync(
        download: (url) async =>
            utf8.decode(await connection.download(url), allowMalformed: true),
        save: (work, path, content) async {
          await LyricsLibraryService.instance.saveTranslatedLyrics(
            workId: work,
            relativePath: path,
            content: content,
          );
        },
        loadTracks: (base, id) =>
            ApiService.fetchTracksFromBase(base, id, forceRefresh: true),
        credentials: (base) => writebackCredentialsFor(app, base),
        configuredBases: sites.map((site) => site.url),
        legacySourceBase: legacyBase,
        defaultDirForTrack: _writebackLocation.resolveDirForTrack,
        autoWriteback: _writebackEnabled,
        onConflict: _writebackConflict,
      ).run(entries);
      saved = report.saved;
      skipped = report.skipped;
      failed = report.failed;
      for (final error in report.errors) {
        _appendLog(
          l10n.dictationTranslationPageSyncCachedResultsAppendLog2(
            error.jobId,
            error.name,
            error.error.toString(),
          ),
        );
      }
      _appendLog(
        l10n.cacheWritebackSummary(
          report.written.toString(),
          report.notWritten.toString(),
        ),
      );
      for (final status in report.failures.keys) {
        _appendLog(status.label(l10n));
      }
      for (final detail in report.errorDetails.toSet()) {
        _appendLog(detail);
      }
      if (report.missingSource) _appendLog(l10n.cacheWritebackSourceMissing);
      _appendLog(
        l10n.dictationTranslationPageSyncCachedResultsAppendLog3(
          (saved).toString(),
          (skipped).toString(),
          (failed).toString(),
        ),
      );
      _session.update(
        () => _session.stage =
            l10n.dictationTranslationPageSyncCachedResultsUpdate,
      );
      _toast(
        l10n.dictationTranslationPageSyncCachedResultsToast3(
          (saved).toString(),
          (skipped > 0
                  ? l10n.dictationTranslationPageSyncCachedResultsToast(
                      (skipped).toString(),
                    )
                  : '')
              .toString(),
        ),
      );
    } catch (error) {
      _appendLog(
        l10n.dictationTranslationPageSyncCachedResultsAppendLog(
          (error).toString(),
        ),
      );
      _toast(
        l10n.dictationTranslationPageSyncCachedResultsAppendLog(
          (error).toString(),
        ),
      );
    } finally {
      service?.close();
      if (mounted) setState(() => _syncing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.dictationTranslationPageBuildText),
        actions: [
          IconButton(
            tooltip: context.l10n.dictationTranslationPageConsole,
            onPressed: _openConsole,
            icon: const Icon(Icons.tune_outlined),
          ),
          IconButton(
            tooltip: context.l10n.dictationTranslationPageBuildTooltip,
            onPressed: _session.running || _syncing ? null : _syncCachedResults,
            icon: _syncing
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) => SmoothSingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1120),
                child: constraints.maxWidth >= 900
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: _connectionCard()),
                          const SizedBox(width: 16),
                          Expanded(child: _taskCards()),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _connectionCard(),
                          const SizedBox(height: 14),
                          _taskCards(),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _taskCards() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _workCard(),
      if (_session.current != null) ...[
        const SizedBox(height: 14),
        _progressCard(),
      ],
      if (_session.logs.isNotEmpty) ...[const SizedBox(height: 14), _logCard()],
    ],
  );

  InputDecoration _inputDecoration(
    String label,
    IconData icon, {
    String? hint,
  }) => InputDecoration(
    labelText: label,
    labelStyle: TextStyle(fontSize: 11.5, color: p.muted),
    hintText: hint,
    hintStyle: TextStyle(fontSize: 12, color: p.dim),
    prefixIcon: Icon(icon, size: 18, color: p.muted),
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
    disabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(11),
      borderSide: BorderSide(color: p.line),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(11),
      borderSide: BorderSide(color: p.accent),
    ),
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
  );

  Widget _connectionCard() => _card(
    title: context.l10n.dictationTranslationPageConnectionCardTitle,
    icon: Icons.cable_outlined,
    children: [
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: p.surface2,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: p.line),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.download_outlined, color: p.accent),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.l10n.dictationTranslationPageConnectionCardText4,
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    context.l10n.dictationTranslationPageConnectionCardText5,
                    style: TextStyle(color: p.muted, fontSize: 12, height: 1.4),
                  ),
                  const SizedBox(height: 6),
                  TextButton.icon(
                    onPressed: _openKikoetaTranslDownload,
                    icon: const Icon(Icons.open_in_new, size: 16),
                    label: Text(
                      context.l10n.dictationTranslationPageConnectionCardText3,
                    ),
                    style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      if (!Platform.isAndroid)
        SegmentedButton<bool>(
          segments: [
            ButtonSegment(
              value: true,
              icon: Icon(Icons.computer_outlined, size: 17),
              label: Text(context.l10n.local),
            ),
            ButtonSegment(
              value: false,
              icon: Icon(Icons.wifi_outlined, size: 17),
              label: Text(context.l10n.network),
            ),
          ],
          style: SegmentedButton.styleFrom(
            backgroundColor: p.surface2,
            foregroundColor: p.muted,
            selectedBackgroundColor: p.accent.withValues(alpha: .12),
            selectedForegroundColor: p.accent,
            side: BorderSide(color: p.line),
            textStyle: const TextStyle(
              fontFamily: kAppFontFamily,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(11),
            ),
          ),
          selected: {_useLocal},
          onSelectionChanged: _session.running
              ? null
              : (value) => setState(() => _useLocal = value.first),
        ),
      if (!Platform.isAndroid) const SizedBox(height: 12),
      if (_useLocal)
        TextFormField(
          initialValue: _localEndpoint,
          enabled: false,
          style: TextStyle(fontSize: 13, color: p.muted),
          decoration: _inputDecoration(
            context.l10n.dictationTranslationPageConnectionCardInputDecoration2,
            Icons.dns_outlined,
          ),
        )
      else
        TextField(
          controller: _networkController,
          enabled: !_session.running,
          keyboardType: TextInputType.url,
          style: TextStyle(fontSize: 13, color: p.text),
          decoration: _inputDecoration(
            context.l10n.dictationTranslationPageConnectionCardInputDecoration,
            Icons.dns_outlined,
            hint: '192.168.1.20:2370',
          ),
        ),
      if (Platform.isAndroid)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            context.l10n.dictationTranslationPageConnectionCardText2,
            style: TextStyle(color: p.muted, fontSize: 12),
          ),
        ),
      const SizedBox(height: 12),
      TextField(
        controller: _usernameController,
        enabled: !_session.running,
        autofillHints: const [AutofillHints.username],
        style: TextStyle(fontSize: 13, color: p.text),
        decoration: _inputDecoration(
          context.l10n.username,
          Icons.person_outline,
        ),
      ),
      const SizedBox(height: 10),
      TextField(
        controller: _passwordController,
        enabled: !_session.running,
        obscureText: _obscurePassword,
        autofillHints: const [AutofillHints.password],
        style: TextStyle(fontSize: 13, color: p.text),
        decoration: _inputDecoration(context.l10n.password, Icons.lock_outline)
            .copyWith(
              suffixIcon: IconButton(
                tooltip: _obscurePassword
                    ? context.l10n.dictationTranslationPageConnectionCardTooltip
                    : context
                          .l10n
                          .dictationTranslationPageConnectionCardTooltip2,
                onPressed: () =>
                    setState(() => _obscurePassword = !_obscurePassword),
                icon: Icon(
                  _obscurePassword
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
              ),
            ),
      ),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton(
          onPressed: _session.running
              ? null
              : () => setState(() {
                  _usernameController.text = KtService.defaultUsername;
                  _passwordController.text = KtService.defaultPassword;
                }),
          child: Text(context.l10n.dictationTranslationPageConnectionCardText),
        ),
      ),
      const SizedBox(height: 10),
      Align(
        alignment: Alignment.centerRight,
        child: OutlinedButton.icon(
          onPressed: _testing || _session.running ? null : _testConnection,
          icon: _testing
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.wifi_tethering, size: 18),
          label: Text(context.l10n.testConnection),
        ),
      ),
    ],
  );

  void _setWritebackEnabled(bool value) {
    setState(() => _writebackEnabled = value);
    SettingsStore.set('kt_writeback_enabled', value ? '1' : '0');
  }

  Future<void> _editWritebackLocation() async {
    final result = await showWritebackLocationDialog(
      context,
      initial: _writebackLocation,
    );
    if (result == null || !mounted) return;
    setState(() => _writebackLocation = result);
    SettingsStore.set('kt_writeback_loc_mode', result.mode.storageValue);
    SettingsStore.set(
      'kt_writeback_custom_base',
      result.customBase.storageValue,
    );
    SettingsStore.set('kt_writeback_custom_folder', result.customFolder);
  }

  Future<void> _editWritebackConflict() async {
    final result = await showWritebackConflictDialog(
      context,
      initial: _writebackConflict,
    );
    if (result == null || !mounted) return;
    setState(() => _writebackConflict = result);
    SettingsStore.set('kt_writeback_conflict', result.apiValue);
  }

  Widget _writebackToggleRow() => DictationWritebackSwitchRow(
    value: _writebackEnabled,
    location: _writebackLocation,
    conflictStrategy: _writebackConflict,
    onChanged: _setWritebackEnabled,
    onEditLocation: _editWritebackLocation,
    onEditConflict: _editWritebackConflict,
    tooltipKey: _writebackTooltipKey,
  );

  Widget _workCard() {
    final clearButton = TextButton.icon(
      onPressed: _session.entries.isEmpty ? null : _clearQueue,
      icon: const Icon(Icons.playlist_remove_outlined, size: 18),
      label: Text(context.l10n.dictationQueueClear),
      style: TextButton.styleFrom(
        foregroundColor: p.muted,
        textStyle: const TextStyle(fontFamily: kAppFontFamily, fontSize: 12),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: const Size(0, 36),
      ),
    );
    final canWriteback = showDictationWritebackOption(app);
    if (_session.entries.isEmpty) {
      return _card(
        title: context.l10n.dictationQueueTitle,
        icon: Icons.library_music_outlined,
        action: clearButton,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: Center(
              child: Text(
                context.l10n.dictationQueueEmpty,
                style: TextStyle(color: p.dim, fontSize: 13),
              ),
            ),
          ),
          if (canWriteback) _writebackToggleRow(),
        ],
      );
    }
    return _card(
      title: context.l10n.dictationQueueTitle,
      icon: Icons.library_music_outlined,
      action: clearButton,
      children: [
        DictationQueueList(
          queue: _session,
          onDelete: _deleteEntry,
          onJump: _jumpEntry,
          onRetry: _syncing || _session.cancelling ? null : _retryEntry,
          onRetryWriteback: canWriteback && _writebackEnabled
              ? _writebackEntry
              : null,
        ),
        if (canWriteback) ...[
          const SizedBox(height: 10),
          _writebackToggleRow(),
        ],
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: _session.running ? p.red : p.accent,
              minimumSize: const Size.fromHeight(44),
              textStyle: const TextStyle(
                fontFamily: kAppFontFamily,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            onPressed: _session.running
                ? (_session.cancelling ? null : _cancel)
                : (_syncing || !_session.canStart ? null : _start),
            icon: Icon(
              _session.running ? Icons.stop_circle_outlined : Icons.graphic_eq,
            ),
            label: Text(
              _session.running
                  ? (_session.cancelling
                        ? context.l10n.dictationTranslationPageWorkCardText2
                        : context.l10n.dictationTranslationPageWorkCardText)
                  : context.l10n.dictationTranslationPageWorkCardText3,
            ),
          ),
        ),
      ],
    );
  }

  Widget _progressCard() => _card(
    title: context.l10n.dictationTranslationPageProgressCardTitle,
    icon: Icons.timeline,
    children: [
      LinearProgressIndicator(
        value: _progress,
        minHeight: 6,
        borderRadius: BorderRadius.circular(999),
        backgroundColor: p.surface3,
        color: p.accent,
      ),
      const SizedBox(height: 10),
      Row(
        children: [
          Expanded(
            child: Text(
              _session.stage,
              style: TextStyle(
                color: p.text,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Text(
            '${(_progress * 100).round()}%',
            style: TextStyle(
              color: p.accent,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
      if (_tracks.isNotEmpty) ...[
        const SizedBox(height: 4),
        Text(
          context.l10n.dictationTranslationPageProgressCardText2(
            (_session.finishedFiles).toString(),
            (_tracks.length).toString(),
            (_session.savedFiles > 0
                    ? context.l10n.dictationTranslationPageProgressCardText(
                        (_session.savedFiles).toString(),
                      )
                    : '')
                .toString(),
          ),
          style: TextStyle(color: p.muted, fontSize: 12),
        ),
      ],
    ],
  );

  Widget _logCard() => _card(
    title: context.l10n.dictationTranslationPageLogCardTitle,
    icon: Icons.terminal,
    children: [
      Container(
        width: double.infinity,
        constraints: const BoxConstraints(minHeight: 140, maxHeight: 280),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: p.surface2,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: p.line),
        ),
        child: SmoothSingleChildScrollView(
          reverse: true,
          child: SelectableText(
            _session.logs.isEmpty
                ? context.l10n.dictationTranslationPageLogCardSelectableText
                : _session.logs.join('\n'),
            style: TextStyle(
              color: _session.logs.isEmpty ? p.dim : p.text,
              fontSize: 12,
              height: 1.65,
            ),
          ),
        ),
      ),
    ],
  );

  Widget _card({
    required String title,
    required IconData icon,
    required List<Widget> children,
    Widget? action,
  }) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: p.surface,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: p.line),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 19, color: p.accent),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  color: p.text,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            ?action,
          ],
        ),
        const SizedBox(height: 14),
        ...children,
      ],
    ),
  );

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
}

/// Whether the server writeback option should be shown on the dictation page.
///
/// Only enabled for self-hosted Kikoeru custom sites (never for asmr.one or DLsite Play).
bool showDictationWritebackOption(AppState app) =>
    app.customServer && !app.isDlsite && app.customSites.isNotEmpty;

class DictationWritebackSwitchRow extends StatelessWidget {
  final bool value;
  final WritebackDefaultLocation location;
  final KikoeruWritebackConflictStrategy conflictStrategy;
  final ValueChanged<bool> onChanged;
  final VoidCallback? onEditLocation;
  final VoidCallback? onEditConflict;
  final GlobalKey<TooltipState>? tooltipKey;

  const DictationWritebackSwitchRow({
    super.key,
    required this.value,
    this.location = const WritebackDefaultLocation(),
    this.conflictStrategy = KikoeruWritebackConflictStrategy.rename,
    required this.onChanged,
    this.onEditLocation,
    this.onEditConflict,
    this.tooltipKey,
  });

  String _conflictSummary(AppLocalizations l10n) => switch (conflictStrategy) {
    KikoeruWritebackConflictStrategy.rename => l10n.writebackConflictRename,
    KikoeruWritebackConflictStrategy.overwrite =>
      l10n.writebackConflictOverwrite,
    KikoeruWritebackConflictStrategy.error => l10n.writebackConflictError,
  };

  String _locationSummary(AppLocalizations l10n) => switch (location.mode) {
    WritebackLocationMode.kikoetaLrc => l10n.writebackLocationKikoetaLrc,
    WritebackLocationMode.mediaDir => l10n.writebackLocationMediaDir,
    WritebackLocationMode.custom => () {
      final folder = normalizeRelativeDir(location.customFolder) ?? '';
      if (folder.isEmpty) return l10n.writebackLocationCustom;
      return location.customBase == WritebackCustomPathBase.workRoot
          ? l10n.writebackLocationPreviewWorkRoot(folder)
          : l10n.writebackLocationPreviewMediaDir(folder);
    }(),
  };

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final l10n = context.l10n;
    final key = tooltipKey;
    return Container(
      decoration: BoxDecoration(
        color: p.surface2,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: p.surface,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(
                    Icons.cloud_upload_outlined,
                    size: 16,
                    color: value ? p.accent : p.muted,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Row(
                    children: [
                      Flexible(
                        child: Text(
                          l10n.dictationWritebackSwitch,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: kAppFontFamily,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: p.text,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Tooltip(
                        key: key,
                        message: l10n.dictationWritebackTooltip,
                        triggerMode: TooltipTriggerMode.tap,
                        waitDuration: const Duration(milliseconds: 200),
                        showDuration: const Duration(seconds: 4),
                        preferBelow: false,
                        verticalOffset: 18,
                        margin: const EdgeInsets.symmetric(horizontal: 16),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        constraints: const BoxConstraints(maxWidth: 300),
                        decoration: BoxDecoration(
                          color: p.toast,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: p.border),
                        ),
                        textStyle: TextStyle(
                          fontFamily: kAppFontFamily,
                          fontSize: 12,
                          height: 1.4,
                          color: p.text,
                        ),
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            key: const Key('dictation_writeback_hint'),
                            behavior: HitTestBehavior.opaque,
                            onTap: () =>
                                key?.currentState?.ensureTooltipVisible(),
                            child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: Icon(
                                Icons.error_outline,
                                size: 16,
                                color: p.orange,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Switch(
                  key: const Key('dictation_writeback_switch'),
                  value: value,
                  onChanged: onChanged,
                  activeTrackColor: p.accent,
                ),
              ],
            ),
          ),
          if (value) ...[
            Divider(height: 1, indent: 12, endIndent: 12, color: p.line),
            InkWell(
              key: const Key('dictation_writeback_location_row'),
              onTap: onEditLocation,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Icon(Icons.folder_outlined, size: 16, color: p.muted),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: Text(
                        l10n.dictationWritebackDefaultLocation,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: kAppFontFamily,
                          fontSize: 12.5,
                          color: p.text,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 3,
                      child: Text(
                        _locationSummary(l10n),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: TextStyle(
                          fontFamily: kAppFontFamily,
                          fontSize: 12,
                          color: p.accent,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(Icons.chevron_right, size: 18, color: p.dim),
                  ],
                ),
              ),
            ),
            Divider(height: 1, indent: 12, endIndent: 12, color: p.line),
            InkWell(
              key: const Key('dictation_writeback_conflict_row'),
              onTap: onEditConflict,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Icon(Icons.rule_outlined, size: 16, color: p.muted),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: Text(
                        l10n.writebackConflictStrategyLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: kAppFontFamily,
                          fontSize: 12.5,
                          color: p.text,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 3,
                      child: Text(
                        _conflictSummary(l10n),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: TextStyle(
                          fontFamily: kAppFontFamily,
                          fontSize: 12,
                          color: p.accent,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(Icons.chevron_right, size: 18, color: p.dim),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

Map<String, dynamic> _ktConsoleMap(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

bool _ktConsoleBool(Object? value) {
  if (value is bool) return value;
  if (value is num) return value != 0;
  if (value is String) {
    final text = value.trim().toLowerCase();
    return text == 'true' || text == '1' || text == 'yes' || text == 'on';
  }
  return false;
}

/// 模型是否已完整配置：远程接口给 `configured`，旧版本机接口按字段非空判断。
bool _configuredFrom(Map<String, dynamic> group) {
  if (group['configured'] == true) return true;
  return ['base_url', 'model', 'api_key'].every(
    (field) => (group[field]?.toString() ?? '').trim().isNotEmpty,
  );
}

/// 递归把 [patch] 合并进 [target]，用于旧版本机接口的整份设置提交。
void _deepMerge(Map<String, dynamic> target, Map<String, dynamic> patch) {
  for (final entry in patch.entries) {
    final current = target[entry.key];
    final value = entry.value;
    if (current is Map && value is Map) {
      final merged = Map<String, dynamic>.from(current);
      _deepMerge(merged, Map<String, dynamic>.from(value));
      target[entry.key] = merged;
    } else {
      target[entry.key] = value;
    }
  }
}

/// Quick adjustment panel for the settings stored by kikoeta-transl.
class _KtConsoleDialog extends StatefulWidget {
  final Map<String, dynamic> settings;
  final bool remote;
  final String password;

  const _KtConsoleDialog({
    required this.settings,
    required this.remote,
    required this.password,
  });

  @override
  State<_KtConsoleDialog> createState() => _KtConsoleDialogState();
}

class _KtConsoleDialogState extends State<_KtConsoleDialog> {
  late final TextEditingController _correctBaseUrl;
  late final TextEditingController _correctModel;
  late final TextEditingController _correctApiKey;
  late final TextEditingController _translateBaseUrl;
  late final TextEditingController _translateModel;
  late final TextEditingController _translateApiKey;
  late bool _enableCorrect;
  late bool _enableThinking;
  late bool _indexCompat;
  late bool _correctConfigured;
  late bool _translateConfigured;
  String? _error;
  bool _submitting = false;
  bool _obscureCorrectKey = true;
  bool _obscureTranslateKey = true;

  Palette get p => Theme.of(context).brightness == Brightness.dark
      ? AppColors.dark
      : AppColors.light;

  @override
  void initState() {
    super.initState();
    final flags = _ktConsoleMap(widget.settings['flags']);
    final correct = _ktConsoleMap(widget.settings['correct']);
    final translate = _ktConsoleMap(widget.settings['translate']);
    final openai = _ktConsoleMap(translate['openai']);
    _enableCorrect = flags['enable_correct'] != false;
    _enableThinking = _ktConsoleBool(translate['enable_thinking']);
    _indexCompat = _ktConsoleBool(translate['index_compat']);
    // 远程接口只回 configured 布尔；旧版本机接口会带完整字段，按非空判断
    _correctConfigured = _configuredFrom(correct);
    _translateConfigured = _configuredFrom(openai);
    // 输入框默认留空：留空表示沿用 KT 已保存的配置，服务端也不再回传模型信息。
    _correctBaseUrl = TextEditingController();
    _correctModel = TextEditingController();
    _correctApiKey = TextEditingController();
    _translateBaseUrl = TextEditingController();
    _translateModel = TextEditingController();
    _translateApiKey = TextEditingController();
  }

  @override
  void dispose() {
    _correctBaseUrl.dispose();
    _correctModel.dispose();
    _correctApiKey.dispose();
    _translateBaseUrl.dispose();
    _translateModel.dispose();
    _translateApiKey.dispose();
    super.dispose();
  }

  InputDecoration _decoration(String label, IconData icon, {String? hint}) =>
      InputDecoration(
        labelText: label,
        hintText: hint,
        hintStyle: TextStyle(fontSize: 11.5, color: p.dim),
        labelStyle: TextStyle(fontSize: 11.5, color: p.muted),
        prefixIcon: Icon(icon, size: 18, color: p.muted),
        filled: true,
        // 输入框位于浅色/深色面板之上，用对话框底色形成层次，和页面卡片一致。
        fillColor: p.surface,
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
          vertical: 12,
        ),
      );

  Widget _apiKeyField({
    required TextEditingController controller,
    required String label,
    required bool obscure,
    required String tooltip,
    required VoidCallback onToggle,
    String? hint,
    ValueChanged<String>? onChanged,
  }) => TextField(
    controller: controller,
    obscureText: obscure,
    onChanged: onChanged,
    style: TextStyle(fontSize: 13, color: p.text),
    decoration: _decoration(label, Icons.key_outlined, hint: hint).copyWith(
      suffixIcon: IconButton(
        tooltip: tooltip,
        onPressed: onToggle,
        icon: Icon(
          obscure ? Icons.visibility_outlined : Icons.visibility_off_outlined,
          size: 18,
        ),
      ),
    ),
  );

  /// 与页面卡片一致的分组面板：图标 + 标题 + 内容。
  Widget _panel({
    required IconData icon,
    required String title,
    required List<Widget> children,
  }) => Container(
    padding: const EdgeInsets.fromLTRB(14, 13, 14, 12),
    decoration: BoxDecoration(
      color: p.surface2,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: p.line),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(icon, size: 18, color: p.accent),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  color: p.text,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        ...children,
      ],
    ),
  );

  /// 与设置页一致的开关行：图标底色、标题/说明、尾部 Switch。
  Widget _switchRow({
    required IconData icon,
    required String title,
    String? sub,
    required bool value,
    ValueChanged<bool>? onChanged,
  }) {
    final enabled = onChanged != null;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: p.surface,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, size: 16, color: enabled ? p.accent : p.dim),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: enabled ? p.text : p.dim,
                  ),
                ),
                if (sub != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    sub,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: p.muted,
                      height: 1.35,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          Switch(
            value: value,
            onChanged: onChanged,
            activeTrackColor: p.accent,
          ),
        ],
      ),
    );
  }

  /// 连接信息（接口地址 / API Key）留空时表示沿用 KT 已保存的值。
  bool _groupReady({
    required TextEditingController url,
    required TextEditingController model,
    required TextEditingController key,
    required bool savedConfigured,
  }) {
    final text = model.text.trim();
    if (url.text.trim().isNotEmpty && text.isNotEmpty && key.text.isNotEmpty) {
      return true;
    }
    if (url.text.trim().isEmpty && key.text.isEmpty) {
      // 全部留空或只改模型名：沿用 KT 的配置
      return savedConfigured;
    }
    return false;
  }

  /// 只改了接口地址或 API Key，却没有把三项配齐。
  bool _partialGroup(
    TextEditingController url,
    TextEditingController model,
    TextEditingController key,
  ) {
    final hasUrl = url.text.trim().isNotEmpty;
    final hasKey = key.text.isNotEmpty;
    if (!hasUrl && !hasKey) return false;
    return !(hasUrl && hasKey && model.text.trim().isNotEmpty);
  }

  bool get _translateReady => _groupReady(
    url: _translateBaseUrl,
    model: _translateModel,
    key: _translateApiKey,
    savedConfigured: _translateConfigured,
  );

  Future<void> _submit() async {
    if (_submitting) return;
    final l10n = context.l10n;
    if (_partialGroup(_correctBaseUrl, _correctModel, _correctApiKey)) {
      setState(() {
        _error = l10n.dictationTranslationPageConsolePartialConfig(
          l10n.dictationTranslationPageConsoleCorrectionModel,
        );
      });
      return;
    }
    if (_partialGroup(_translateBaseUrl, _translateModel, _translateApiKey)) {
      setState(() {
        _error = l10n.dictationTranslationPageConsolePartialConfig(
          l10n.dictationTranslationPageConsoleTranslationModel,
        );
      });
      return;
    }
    setState(() {
      _error = null;
      _submitting = true;
    });
    // 翻译模型未完整配置时，Index 兼容模式退回关闭
    final indexCompat = _indexCompat && _translateReady;
    try {
      final result = await _buildPayload(indexCompat);
      if (!mounted) return;
      Navigator.pop(context, result);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = error.toString();
      });
    }
  }

  Future<Map<String, dynamic>> _buildPayload(bool indexCompat) async {
    final correctSettings = _ktConsoleMap(widget.settings['correct']);
    final translateSettings = _ktConsoleMap(widget.settings['translate']);

    final correct = <String, dynamic>{
      'provider': correctSettings['provider']?.toString() ?? 'online',
    };
    if (_correctBaseUrl.text.trim().isNotEmpty) {
      correct['base_url'] = _correctBaseUrl.text.trim();
    }
    if (_correctModel.text.trim().isNotEmpty) {
      correct['model'] = _correctModel.text.trim();
    }
    if (_correctApiKey.text.isNotEmpty) {
      correct['api_key'] = await _sealSecret(_correctApiKey.text);
    }

    final openai = <String, dynamic>{};
    if (_translateBaseUrl.text.trim().isNotEmpty) {
      openai['base_url'] = _translateBaseUrl.text.trim();
    }
    if (_translateModel.text.trim().isNotEmpty) {
      openai['model'] = _translateModel.text.trim();
    }
    if (_translateApiKey.text.isNotEmpty) {
      openai['api_key'] = await _sealSecret(_translateApiKey.text);
    }

    final patch = <String, dynamic>{
      'flags': {'enable_correct': _enableCorrect},
      'correct': correct,
      'translate': <String, dynamic>{
        'provider': translateSettings['provider']?.toString() ?? 'online',
        'index_compat': indexCompat,
        'enable_thinking': indexCompat ? false : _enableThinking,
        'openai': openai,
      },
    };
    if (widget.remote) return patch;

    // 旧版本机接口要求整份设置：沿用读到的值，再覆盖本次填写的字段
    final merged = Map<String, dynamic>.from(widget.settings);
    _deepMerge(merged, patch);
    return merged;
  }

  Future<String> _sealSecret(String value) {
    if (!widget.remote) return Future.value(value);
    return KtSettingsCipher.encrypt(value, widget.password);
  }

  Widget _correctionPanel(AppLocalizations l10n) => _panel(
    icon: Icons.spellcheck,
    title: l10n.dictationTranslationPageConsoleCorrectionModel,
    children: [
      _switchRow(
        icon: Icons.check_circle_outline,
        title: l10n.dictationTranslationPageConsoleEnableCorrect,
        value: _enableCorrect,
        onChanged: (value) => setState(() => _enableCorrect = value),
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _correctBaseUrl,
        keyboardType: TextInputType.url,
        style: TextStyle(fontSize: 13, color: p.text),
        decoration: _decoration(
          l10n.dictationTranslationPageConsoleBaseUrl,
          Icons.link_outlined,
          hint: _correctConfigured
              ? l10n.dictationTranslationPageConsoleEmptyHint
              : null,
        ),
      ),
      const SizedBox(height: 9),
      TextField(
        controller: _correctModel,
        style: TextStyle(fontSize: 13, color: p.text),
        decoration: _decoration(
          l10n.dictationTranslationPageConsoleModel,
          Icons.smart_toy_outlined,
          hint: _correctConfigured
              ? l10n.dictationTranslationPageConsoleEmptyHint
              : null,
        ),
      ),
      const SizedBox(height: 9),
      _apiKeyField(
        controller: _correctApiKey,
        label: l10n.dictationTranslationPageConsoleApiKey,
        hint: _correctConfigured
            ? l10n.dictationTranslationPageConsoleEmptyHint
            : null,
        obscure: _obscureCorrectKey,
        tooltip: _obscureCorrectKey
            ? l10n.dictationTranslationPageConsoleShowKey
            : l10n.dictationTranslationPageConsoleHideKey,
        onToggle: () => setState(() => _obscureCorrectKey = !_obscureCorrectKey),
      ),
    ],
  );

  Widget _translationPanel(AppLocalizations l10n) => _panel(
    icon: Icons.translate,
    title: l10n.dictationTranslationPageConsoleTranslationModel,
    children: [
      TextField(
        controller: _translateBaseUrl,
        keyboardType: TextInputType.url,
        style: TextStyle(fontSize: 13, color: p.text),
        onChanged: (_) => setState(() {}),
        decoration: _decoration(
          l10n.dictationTranslationPageConsoleBaseUrl,
          Icons.link_outlined,
          hint: _translateConfigured
              ? l10n.dictationTranslationPageConsoleEmptyHint
              : null,
        ),
      ),
      const SizedBox(height: 9),
      TextField(
        controller: _translateModel,
        style: TextStyle(fontSize: 13, color: p.text),
        onChanged: (_) => setState(() {}),
        decoration: _decoration(
          l10n.dictationTranslationPageConsoleModel,
          Icons.smart_toy_outlined,
          hint: _translateConfigured
              ? l10n.dictationTranslationPageConsoleEmptyHint
              : null,
        ),
      ),
      const SizedBox(height: 9),
      _apiKeyField(
        controller: _translateApiKey,
        label: l10n.dictationTranslationPageConsoleApiKey,
        hint: _translateConfigured
            ? l10n.dictationTranslationPageConsoleEmptyHint
            : null,
        obscure: _obscureTranslateKey,
        tooltip: _obscureTranslateKey
            ? l10n.dictationTranslationPageConsoleShowKey
            : l10n.dictationTranslationPageConsoleHideKey,
        onChanged: (_) => setState(() {}),
        onToggle: () =>
            setState(() => _obscureTranslateKey = !_obscureTranslateKey),
      ),
      const SizedBox(height: 14),
      _switchRow(
        icon: Icons.psychology_outlined,
        title: l10n.dictationTranslationPageConsoleEnableThinking,
        value: _indexCompat ? false : _enableThinking,
        onChanged: _indexCompat
            ? null
            : (value) => setState(() => _enableThinking = value),
      ),
      const SizedBox(height: 2),
      _switchRow(
        icon: Icons.swap_horiz,
        title: l10n.dictationTranslationPageConsoleIndexCompat,
        sub: l10n.dictationTranslationPageConsoleIndexCompatHint,
        value: _indexCompat,
        onChanged: (value) => setState(() {
          _indexCompat = value;
          if (value) _enableThinking = false;
        }),
      ),
      if (_indexCompat && !_translateReady) ...[
        const SizedBox(height: 6),
        Text(
          l10n.dictationTranslationPageConsoleIndexNeedsModel,
          style: TextStyle(fontSize: 11.5, color: p.orange, height: 1.35),
        ),
      ],
    ],
  );

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final wide = MediaQuery.orientationOf(context) == Orientation.landscape;
    final correction = _correctionPanel(l10n);
    final translation = _translationPanel(l10n);
    return AlertDialog(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      titlePadding: const EdgeInsets.fromLTRB(24, 20, 24, 6),
      contentPadding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      title: Row(
        children: [
          Icon(Icons.tune_outlined, size: 20, color: p.accent),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              l10n.dictationTranslationPageConsoleTitle,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: p.text,
              ),
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        // 横屏并排两列；竖屏单列。宽度上限同时受对话框 inset 约束。
        constraints: BoxConstraints(maxWidth: wide ? 840 : 480),
        child: SmoothSingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (wide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: correction),
                    const SizedBox(width: 14),
                    Expanded(child: translation),
                  ],
                )
              else ...[
                correction,
                const SizedBox(height: 12),
                translation,
              ],
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: TextStyle(fontSize: 12, color: p.red, height: 1.35),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitting ? null : () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: _submitting ? null : _submit,
          child: _submitting
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(l10n.save),
        ),
      ],
    );
  }
}
