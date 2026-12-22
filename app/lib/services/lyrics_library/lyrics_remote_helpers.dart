part of '../lyrics_library_service.dart';

extension _LyricsLibraryRemote on LyricsLibraryService {
  void _saveRemoteUrls() => _writeSetting(
    LyricsLibraryService._remoteSourcesKey,
    jsonEncode(_remoteUrls),
  );

  void _saveRemoteTokens() => _writeSetting(
    LyricsLibraryService._remoteTokensKey,
    jsonEncode(_remoteTokens),
  );

  String _tokenForRemoteUrl(String url) => _remoteTokens[url] ?? '';

  void _setRemoteToken(String url, String token) {
    final normalized = LyricsLibraryRemoteClient.normalizeToken(token);
    if (normalized.isEmpty) {
      if (_remoteTokens.remove(url) != null) _saveRemoteTokens();
    } else if (_remoteTokens[url] != normalized) {
      _remoteTokens[url] = normalized;
      _saveRemoteTokens();
    }
  }

  /// Serializes index requests, coalesces overlapping requests to the same
  /// source, and spaces repeat requests without skipping an explicit refresh.
  Future<List<RemoteLibraryWork>> _fetchRemoteWorks(
    String url, {
    String? token,
  }) {
    final effectiveToken = LyricsLibraryRemoteClient.normalizeToken(
      token ?? _tokenForRemoteUrl(url),
    );
    final key = (url, effectiveToken);
    final pending = _pendingIndexRequests[key];
    if (pending != null) return pending;
    final request = _indexRequestTail.then((_) async {
      var next = DateTime.now();
      final lastGlobal = _lastIndexRequestAt;
      if (lastGlobal != null) {
        final allowed = lastGlobal.add(LyricsLibraryService._globalRequestGap);
        if (allowed.isAfter(next)) next = allowed;
      }
      final lastSource = _lastSourceRequestAt[url];
      if (lastSource != null) {
        final allowed = lastSource.add(LyricsLibraryService._sourceRequestGap);
        if (allowed.isAfter(next)) next = allowed;
      }
      final delay = next.difference(DateTime.now());
      if (delay > Duration.zero) await Future.delayed(delay);
      final started = DateTime.now();
      _lastIndexRequestAt = started;
      _lastSourceRequestAt[url] = started;
      return LyricsLibraryRemoteClient.fetchWorks(url, token: effectiveToken);
    });
    _pendingIndexRequests[key] = request;
    _indexRequestTail = request.then<void>((_) {}, onError: (_) {});
    request.then(
      (_) {
        _pendingIndexRequests.remove(key);
      },
      onError: (_) {
        _pendingIndexRequests.remove(key);
      },
    );
    return request;
  }

  Future<void> _replaceRemoteIndex(
    String url, {
    bool register = false,
    String? tokenOverride,
    bool Function()? shouldCancel,
  }) async {
    final works = await _fetchRemoteWorks(url, token: tokenOverride);
    if (shouldCancel?.call() ?? false) return;
    final localWorkIds = _records
        .where((record) => !record.online)
        .map((record) => record.workId)
        .toSet();
    final addedWorkIds = <String>{};
    _records.removeWhere((record) => record.online && record.remoteUrl == url);
    for (final work in works) {
      if (localWorkIds.contains(work.workId) ||
          !addedWorkIds.add(work.workId)) {
        continue;
      }
      _records.add(
        LyricsLibraryRecord(
          workId: work.workId,
          relativePath: work.workId,
          isAi: work.isAi,
          isTranslated: work.isTranslated,
          online: true,
          remoteUrl: url,
          fileCount: work.fileCount,
        ),
      );
    }
    if (tokenOverride != null) {
      _setRemoteToken(url, tokenOverride);
    }
    if (register) {
      if (!_remoteUrls.contains(url)) {
        _remoteUrls.add(url);
        _saveRemoteUrls();
      }
      _writeSetting('lyrics_library_remote_last_url', url);
    }
    await _save();
    _notifyChanged();
  }

  Future<bool> _downloadOnlineWork(String workId) {
    final id = workId.toUpperCase();
    final pending = _pendingOnlineDownloads[id];
    if (pending != null) return pending;
    final download = _downloadOnlineWorkNow(id);
    _pendingOnlineDownloads[id] = download;
    download.then(
      (_) {
        if (identical(_pendingOnlineDownloads[id], download)) {
          _pendingOnlineDownloads.remove(id);
        }
      },
      onError: (Object _) {
        if (identical(_pendingOnlineDownloads[id], download)) {
          _pendingOnlineDownloads.remove(id);
        }
      },
    );
    return download;
  }

  Future<bool> _downloadOnlineWorkNow(String workId) async {
    await _load();
    final id = workId.toUpperCase();
    final remoteRecords = _orderedOnlineRecords(_workRecords(id));
    for (final record in remoteRecords) {
      if (record.remoteUrl.isEmpty) continue;
      try {
        final files = await LyricsLibraryRemoteClient.fetchLyrics(
          record.remoteUrl,
          id,
          token: _tokenForRemoteUrl(record.remoteUrl),
        );
        await _importRemoteWork(id, files);
        return true;
      } catch (_) {
        // Try another connected source for the same work before giving up.
      }
    }
    return false;
  }

  Future<void> _importRemoteWork(
    String workId,
    List<RemoteLibraryFile> files,
  ) async {
    final id = workId.toUpperCase();
    final existing = await listFiles(workId: id);
    if (existing.isNotEmpty) {
      _records.removeWhere((record) => record.online && record.workId == id);
      await _save();
      _notifyChanged();
      return;
    }
    final base = await root;
    final stage = Directory(
      LyricsLibraryService._join(base, '.online-${DateTime.now().microsecondsSinceEpoch}'),
    );
    await stage.create(recursive: true);
    var hasAi = false;
    final translatedRoots = <String>{};
    try {
      for (final file in files) {
        final clean = LyricsLibraryService._cleanRelative(file.relativePath);
        if (clean.isEmpty ||
            clean.split('/').any((part) => part == '.' || part == '..') ||
            !LyricsLibraryService.supportedExtensions.contains(LyricsLibraryService._extension(clean))) {
          continue;
        }
        var output = clean;
        if (file.isTranslated) {
          final first = clean.split('/').first;
          final prefixed = LyricsLibraryService.translatedDirectoryName(id, first);
          final translationRoot = prefixed ?? '$id-tl';
          output = prefixed == null
              ? '$translationRoot/$clean'
              : '$translationRoot/${clean.substring(first.length + 1)}';
          translatedRoots.add(translationRoot);
        }
        final target = File(LyricsLibraryService._join(stage.path, output));
        await target.parent.create(recursive: true);
        await target.writeAsBytes(file.bytes, flush: true);
        hasAi = hasAi || file.isAi;
      }
      if (!(await _containsSupportedFile(stage))) {
        throw FormatException(
          appL10n.lyricsLibraryServiceImportRemoteWorkFormatException,
        );
      }
      final target = Directory(LyricsLibraryService._join(base, id));
      if (await target.exists()) {
        if (await _containsSupportedFile(target)) {
          await _updateImportedWorks({id});
          return;
        }
        await target.delete(recursive: true);
      }
      await stage.rename(target.path);
      _records
        ..removeWhere((record) => record.workId == id)
        ..add(LyricsLibraryRecord(workId: id, relativePath: id, isAi: hasAi));
      for (final translationRoot in translatedRoots) {
        _records.add(
          LyricsLibraryRecord(
            workId: id,
            relativePath: '$id/$translationRoot',
            isTranslated: true,
          ),
        );
      }
      await _save(changedWorkIds: {id});
      _notifyChanged();
    } finally {
      if (await stage.exists()) {
        try {
          await stage.delete(recursive: true);
        } catch (_) {}
      }
    }
  }
}
