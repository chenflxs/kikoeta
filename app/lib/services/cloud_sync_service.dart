import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/widgets.dart';

import 'app_log.dart';
import 'portable_backup.dart';
import 'webdav_client.dart';
import 'webdav_lyrics_sync.dart';

export 'webdav_client.dart' show SyncResolution;

/// One shared gate for cloud sync and file import; widget lifetime does not
/// control synchronization.
class CloudSyncService extends ChangeNotifier with WidgetsBindingObserver {
  static const interval = Duration(hours: 1);
  final String? Function(String) readSetting;
  final void Function(String, String) writeSetting;
  final Future<void> Function(PortableBackup) applyBackup;
  final WebDavClient Function(WebDavConfig) makeClient;
  final DateTime Function() now;
  final WebDavLyricsSync _lyrics;
  final void Function(String code)? onBackgroundError;
  CloudSyncService({
    required this.readSetting,
    required this.writeSetting,
    required this.applyBackup,
    WebDavClient Function(WebDavConfig)? makeClient,
    DateTime Function()? now,
    WebDavLyricsSync? lyrics,
    this.onBackgroundError,
  }) : makeClient = makeClient ?? WebDavClient.new,
       now = now ?? DateTime.now,
       _lyrics = lyrics ?? WebDavLyricsSync();

  Timer? _timer;
  bool _started = false;
  bool busy = false;
  WebDavCancellation? _cancellation;
  final _progress = ValueNotifier<double?>(null);
  String? error;
  String? _notifiedError;
  bool get enabled => readSetting('webdav_enabled') == '1';
  bool get syncing => _cancellation != null;
  bool get canCancelSync => _cancellation?.cancelled == false;
  ValueListenable<double?> get progress => _progress;
  bool get syncLyrics => readSetting('webdav_sync_lyrics') == '1';
  String? get lastSuccess => readSetting('webdav_last_success');
  WebDavConfig get config => WebDavConfig(
    url: readSetting('webdav_url') ?? '',
    username: readSetting('webdav_username') ?? '',
    password: readSetting('webdav_password') ?? '',
    folder: readSetting('webdav_folder') ?? 'Kikoeta',
  );
  PortableBackup capture() => PortableBackup.capture(readSetting);

  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    unawaited(syncIfDue());
    _scheduleNext();
  }

  void _scheduleNext() {
    _timer?.cancel();
    if (!_started || !enabled) return;
    final last = DateTime.tryParse(readSetting('webdav_last_attempt') ?? '');
    final remaining = last == null
        ? Duration.zero
        : interval - now().difference(last);
    _timer = Timer(remaining.isNegative ? Duration.zero : remaining, () async {
      if (busy) {
        _timer = Timer(const Duration(minutes: 1), _scheduleNext);
      } else {
        await syncIfDue();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(syncIfDue());
  }

  Future<void> syncIfDue() async {
    if (!enabled || busy) return;
    final last = DateTime.tryParse(readSetting('webdav_last_attempt') ?? '');
    if (last != null && now().difference(last) < interval) {
      _scheduleNext();
      return;
    }
    await sync();
  }

  void setSyncLyrics(bool value) {
    if (busy || value == syncLyrics) return;
    writeSetting('webdav_sync_lyrics', value ? '1' : '0');
    if (value) writeSetting('webdav_last_attempt', '');
    notifyListeners();
    if (value) unawaited(syncIfDue());
  }

  void saveConfig(WebDavConfig value, {required bool autoSync}) {
    if (busy) throw StateError('webdavBusy');
    value.directory; // Validate before writing anything.
    final old = config;
    final changed =
        old.normalizedUrl != value.normalizedUrl ||
        old.username != value.username ||
        old.password != value.password ||
        old.folder != value.folder;
    writeSetting('webdav_url', value.normalizedUrl);
    writeSetting('webdav_username', value.username.trim());
    writeSetting('webdav_password', value.password);
    writeSetting('webdav_folder', value.folder);
    writeSetting('webdav_enabled', autoSync ? '1' : '0');
    if (changed) {
      writeSetting('webdav_base', '');
      writeSetting('webdav_lyrics_base', '');
      writeSetting('webdav_last_attempt', '');
      writeSetting('webdav_last_success', '');
      error = null;
    }
    notifyListeners();
    _scheduleNext();
    if (autoSync) unawaited(syncIfDue());
  }

  Future<void> test(WebDavConfig value) async {
    if (busy) throw StateError('webdavBusy');
    busy = true;
    notifyListeners();
    try {
      await makeClient(value).testConnection();
    } finally {
      busy = false;
      _scheduleNext();
      notifyListeners();
    }
  }

  Future<void> importFile(PortableBackup backup) async {
    if (busy) throw StateError('webdavBusy');
    busy = true;
    notifyListeners();
    try {
      await applyBackup(backup);
      error = null;
    } finally {
      busy = false;
      _scheduleNext();
      notifyListeners();
    }
  }

  void cancelSync() {
    if (!canCancelSync) return;
    _cancellation!.cancel();
    notifyListeners();
  }

  void _fail(
    String code,
    Object failure,
    StackTrace stack, {
    required bool automatic,
  }) {
    error = code;
    if (code == 'webdavSyncCancelled') return;
    AppLog.recordError('webdav sync', failure, stack);
    if (code == 'webdavConflict') return;
    // A silent hourly failure is invisible outside the settings page.
    if (!automatic || _notifiedError == code) return;
    _notifiedError = code;
    onBackgroundError?.call(code);
  }

  Future<void> sync({SyncResolution? resolution}) async {
    if (busy) return;
    final automatic = resolution == null;
    final cancellation = WebDavCancellation();
    busy = true;
    _cancellation = cancellation;
    _progress.value = null;
    error = null;
    notifyListeners();
    try {
      writeSetting('webdav_last_attempt', now().toUtc().toIso8601String());
      final client = makeClient(config).withCancellation(cancellation);
      void report(double value) {
        if (!identical(_cancellation, cancellation) || cancellation.cancelled) {
          return;
        }
        // Emit at most once per percentage point, even with parallel streams.
        final step = (value.clamp(0.0, 1.0) * 100).floor() / 100;
        final current = _progress.value;
        if (current == null || step > current) _progress.value = step;
      }

      for (var attempt = 0; ; attempt++) {
        try {
          await _syncOnce(client, cancellation, resolution, report);
          break;
        } on WebDavException catch (e) {
          if (!automatic ||
              e.code != 'webdavConflict' ||
              attempt >= 1 ||
              cancellation.cancelled) {
            rethrow;
          }
          _progress.value = null;
        }
      }
      cancellation.check();
      writeSetting('webdav_last_success', now().toUtc().toIso8601String());
      _notifiedError = null;
      report(1);
    } on WebDavException catch (e, stack) {
      _fail(e.code, e, stack, automatic: automatic);
    } on FormatException catch (e, stack) {
      _fail(
        e.message == 'backupTooLarge' ? 'backupTooLarge' : 'backupInvalid',
        e,
        stack,
        automatic: automatic,
      );
    } catch (e, stack) {
      // Never expose request headers, endpoints containing secrets, or payloads.
      _fail('webdavRequestFailed', e, stack, automatic: automatic);
    } finally {
      _cancellation = null;
      busy = false;
      _scheduleNext();
      notifyListeners();
    }
  }

  Future<void> _syncOnce(
    WebDavClient client,
    WebDavCancellation cancellation,
    SyncResolution? resolution,
    void Function(double) report,
  ) async {
    final includeLyrics = syncLyrics;
    final settingsShare = includeLyrics ? .1 : 1.0;

    final remoteFile = await client.read(
      onReadProgress: (received, total) =>
          report(settingsShare * .4 * (received / total).clamp(0.0, 1.0)),
    );
    final remote = remoteFile == null || resolution == SyncResolution.local
        ? null
        : await PortableBackup.decode(remoteFile.bytes);
    cancellation.check();
    final local = capture();
    report(settingsShare * .5);
    final base = readSetting('webdav_base');
    String agreed;
    if (resolution == SyncResolution.local) {
      if (remoteFile == null) {
        await client.ensureDirectory();
      }
      await client.write(
        await local.encode(),
        etag: remoteFile?.etag,
        create: remoteFile == null,
      );
      agreed = local.fingerprint;
    } else if (remote?.fingerprint == local.fingerprint) {
      agreed = local.fingerprint;
    } else if (resolution == SyncResolution.cloud) {
      if (remote == null) throw const WebDavException('webdavNoBackup');
      await applyBackup(remote);
      agreed = remote.fingerprint;
    } else if (remote == null) {
      await client.ensureDirectory();
      await client.write(await local.encode(), etag: null, create: true);
      agreed = local.fingerprint;
    } else if (resolution == null && base == remote.fingerprint) {
      await client.write(
        await local.encode(),
        etag: remoteFile!.etag,
        create: false,
      );
      agreed = local.fingerprint;
    } else if (resolution == null && base == local.fingerprint) {
      await applyBackup(remote);
      agreed = remote.fingerprint;
    } else {
      final merged = await local.merge(remote);
      final bytes = await merged.encode();
      if (capture().fingerprint != local.fingerprint) {
        throw const WebDavException('webdavConflict');
      }
      if (merged.fingerprint != remote.fingerprint) {
        await client.write(bytes, etag: remoteFile!.etag, create: false);
      }
      if (capture().fingerprint != local.fingerprint) {
        throw const WebDavException('webdavConflict');
      }
      if (merged.fingerprint != local.fingerprint) {
        cancellation.check();
        await applyBackup(merged);
      }
      agreed = merged.fingerprint;
    }
    writeSetting('webdav_base', agreed);
    cancellation.check();
    if (includeLyrics) {
      report(settingsShare);
      final base = readSetting('webdav_lyrics_base') ?? '';
      const cacheKey = 'webdav_lyrics_scan_cache';
      final agreed = await _lyrics.sync(
        client,
        base,
        resolution,
        scanCache: readSetting(cacheKey) ?? '',
        saveScanCache: (value) => writeSetting(cacheKey, value),
        onProgress: (value) =>
            report(settingsShare + (1 - settingsShare) * value),
      );
      if (agreed != base) writeSetting('webdav_lyrics_base', agreed);
    }
  }

  @override
  void dispose() {
    _started = false;
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _progress.dispose();
    super.dispose();
  }
}
