part of '../data.dart';

extension AppStatePlayback on AppState {
  // ---------- 播放状态记忆（重启恢复，默认暂停） ----------
  bool get _samePlaybackStructure =>
      identical(_currentWork, _savedPlaybackWork) &&
      identical(queue, _savedPlaybackQueue) &&
      queue.length == _savedPlaybackQueueLength;

  /// Save work and queue only when a new playback structure is selected.
  void savePlayState({bool forceStructure = false}) {
    final w = currentWork;
    if (w == null || queue.isEmpty) {
      clearPlayState();
      return;
    }
    if (!forceStructure &&
        _samePlaybackStructure &&
        _savedPlaybackStateId != null) {
      savePlayPosition();
      return;
    }
    final stateId =
        '${DateTime.now().microsecondsSinceEpoch}:${_playbackStateSequence++}';
    _writePlaybackSetting(
      'play_state',
      jsonEncode({
        'stateId': stateId,
        'queueOrderVersion': 1,
        'work': _workToJson(w),
        'queue': queue.map(_nodeToJson).toList(),
        'trackIdx': trackIdx,
        'position': doNotRememberPlaybackProgress ? 0 : resumePosition,
      }),
    );
    _rememberSavedPlayback(stateId);
  }

  /// A small checkpoint avoids re-encoding the work and full queue on each tick.
  void savePlayPosition() {
    if (currentWork == null ||
        queue.isEmpty ||
        !_samePlaybackStructure ||
        _savedPlaybackStateId == null) {
      savePlayState();
      return;
    }
    final position = doNotRememberPlaybackProgress ? 0 : resumePosition;
    if (trackIdx == _savedPlaybackTrackIndex &&
        position == _savedPlaybackPosition) {
      return;
    }
    _writePlaybackSetting(
      'play_state_position',
      jsonEncode({
        'stateId': _savedPlaybackStateId,
        'trackIdx': trackIdx,
        'position': position,
      }),
    );
    _savedPlaybackTrackIndex = trackIdx;
    _savedPlaybackPosition = position;
    _lastPlaybackPositionTick = resumePosition;
  }

  /// Global player events and lifecycle saves share one throttle and restore guard.
  void persistPlaybackPosition(
    int position, {
    required bool mediaOpened,
    bool force = false,
  }) {
    if (currentWork == null || queue.isEmpty || restoringPlaybackPosition) {
      return;
    }
    // A stopped/previous media session must not save into the newly selected track.
    if (!mediaOpened) return;
    if (!force && position <= 0) return;
    if (!force && (position - _lastPlaybackPositionTick).abs() < 5) return;
    _lastPlaybackPositionTick = position;
    resumePosition = max(0, position);
    recordLocalResume(position, force: force);
    savePlayPosition();
  }

  /// 按作品记录本次播放位置，供作品页的本机续播使用。
  ///
  /// 播放中每 15 秒最多写一次，暂停、切页等 [force] 场景立即落盘。
  void recordLocalResume(int position, {bool force = false}) {
    if (doNotRememberPlaybackProgress) return;
    final w = currentWork;
    if (w == null || queue.isEmpty || position <= 0) return;
    final index = trackIdx.clamp(0, queue.length - 1).toInt();
    final node = queue[index];
    final previousSeconds =
        (localResume[w.rj]?['seconds'] as num?)?.toInt() ?? -1;
    if (!force && (position - previousSeconds).abs() < 15) return;
    localResume[w.rj] = {
      'site': resumeScope,
      'track': node.url ?? node.path,
      'index': index,
      'seconds': position,
      'at': DateTime.now().millisecondsSinceEpoch,
    };
    while (localResume.length > AppState.localResumeLimit) {
      String? oldestKey;
      var oldestAt = 1 << 62;
      localResume.forEach((key, value) {
        final at = (value['at'] as num?)?.toInt() ?? 0;
        if (at < oldestAt) {
          oldestAt = at;
          oldestKey = key;
        }
      });
      if (oldestKey == null) break;
      localResume.remove(oldestKey);
    }
    _saveLocalResume();
  }

  void _saveLocalResume() =>
      _writePlaybackSetting('local_resume', jsonEncode(localResume));

  /// 本机续播的作用域：one 站、DLsite 与不同自建站地址互不共用进度。
  String get resumeScope {
    if (isDlsite) return 'dlsite';
    if (!customServer) return 'one';
    if (customSites.isEmpty) return 'custom';
    final index = customServerIdx.clamp(0, customSites.length - 1).toInt();
    return 'custom:${customSites[index].url}';
  }

  /// 作品页读取本机续播记录；没有记录或不属于当前站点时返回 null。
  Map<String, dynamic>? localResumeFor(String rj) {
    final record = localResume[rj];
    if (record == null || record['site'] != resumeScope) return null;
    return record;
  }

  void _rememberSavedPlayback(String? stateId) {
    _savedPlaybackWork = _currentWork;
    _savedPlaybackQueue = queue;
    _savedPlaybackQueueLength = queue.length;
    _savedPlaybackStateId = stateId;
    _savedPlaybackTrackIndex = trackIdx;
    _savedPlaybackPosition = doNotRememberPlaybackProgress ? 0 : resumePosition;
    _lastPlaybackPositionTick = resumePosition;
  }

  /// 清空播放状态记忆（重置/播放完成时）
  void clearPlayState() {
    _writePlaybackSetting('play_state', '');
    _writePlaybackSetting('play_state_position', '');
    resumePosition = 0;
    _pendingResumeSeconds = null;
    _savedPlaybackWork = null;
    _savedPlaybackQueue = null;
    _savedPlaybackQueueLength = -1;
    _savedPlaybackStateId = null;
    _savedPlaybackTrackIndex = -1;
    _savedPlaybackPosition = -1;
    _lastPlaybackPositionTick = 0;
  }

  /// Old play_state records remain readable; checkpoints must match the queue.
  void restorePlayState(String? raw, {String? checkpoint}) {
    currentWork = null;
    queue = [];
    trackIdx = 0;
    resumePosition = 0;
    playing = false;
    String? stateId;
    var migratedOrder = false;
    if (raw != null && raw.isNotEmpty) {
      try {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        final wm = m['work'] as Map<String, dynamic>;
        currentWork = _workFromJson(wm);
        queue = ((m['queue'] as List?) ?? const [])
            .map((e) => _nodeFromJson(e as Map<String, dynamic>))
            .toList();
        if (queue.isEmpty) throw const FormatException('Empty playback queue');
        trackIdx = ((m['trackIdx'] as int?) ?? 0).clamp(0, queue.length - 1);
        resumePosition = max(0, (m['position'] as int?) ?? 0);
        stateId = m['stateId'] as String?;
        if (stateId != null && checkpoint != null && checkpoint.isNotEmpty) {
          try {
            final saved = jsonDecode(checkpoint) as Map<String, dynamic>;
            final index = saved['trackIdx'];
            final position = saved['position'];
            if (saved['stateId'] == stateId &&
                index is int &&
                index >= 0 &&
                index < queue.length &&
                position is int &&
                position >= 0) {
              trackIdx = index;
              resumePosition = position;
            }
          } catch (_) {
            // A bad checkpoint must not discard the valid work and queue.
          }
        }
        if (doNotRememberPlaybackProgress) resumePosition = 0;
        if (!m.containsKey('queueOrderVersion')) {
          migratedOrder = _migrateLegacyPlaybackOrder();
        }
      } catch (_) {
        currentWork = null;
        queue = [];
        trackIdx = 0;
        resumePosition = 0;
        stateId = null;
      }
    }
    _rememberSavedPlayback(migratedOrder ? null : stateId);
    if (migratedOrder) {
      try {
        // Save the remapped checkpoint as part of the new queue snapshot.
        savePlayState();
      } catch (error, stack) {
        AppLog.recordError('save migrated playback queue', error, stack);
      }
    }
  }

  bool _migrateLegacyPlaybackOrder() {
    if (queue.length < 2) return false;
    final firstPath = queue.first.path;
    final folder = firstPath.substring(0, firstPath.lastIndexOf('/') + 1);
    // Only upgrade a single-folder queue that follows the old default sort.
    // A flattened tree or a playlist can have an intentional different order.
    if (queue.any(
      (track) =>
          track.isDir ||
          track.work != null ||
          track.path != '$folder${track.title}',
    )) {
      return false;
    }
    if (!_matchesPlaybackOrder(MediaTitleOrderVersion.original) &&
        !_matchesPlaybackOrder(MediaTitleOrderVersion.chapters)) {
      return false;
    }

    final ordered = [
      for (final (index, track) in queue.indexed)
        (index: index, parts: MediaTitleOrder.parts(track.title)),
    ];
    final needsSorting = ordered.indexed.skip(1).any((entry) {
      final (index, current) = entry;
      return MediaTitleOrder.compare(ordered[index - 1].parts, current.parts) >
          0;
    });
    if (!needsSorting) return false;

    ordered.sort((a, b) {
      final order = MediaTitleOrder.compare(a.parts, b.parts);
      return order == 0 ? a.index.compareTo(b.index) : order;
    });

    trackIdx = ordered.indexWhere((entry) => entry.index == trackIdx);
    queue = [for (final entry in ordered) queue[entry.index]];
    return true;
  }

  bool _matchesPlaybackOrder(MediaTitleOrderVersion version) {
    var previous = MediaTitleOrder.parts(queue.first.title, version: version);
    for (final track in queue.skip(1)) {
      final parts = MediaTitleOrder.parts(track.title, version: version);
      if (MediaTitleOrder.compare(previous, parts, version: version) > 0) {
        return false;
      }
      previous = parts;
    }
    return true;
  }

  Map<String, dynamic> _workToJson(Work w) => {
    'rj': w.rj,
    'title': w.title,
    'circle': w.circle,
    'va': w.va,
    'age': w.age.index,
    'ageKnown': w.ageKnown,
    'dur': w.dur,
    'releaseDate': w.releaseDate,
    'tags': w.tags,
    'grayTags': w.grayTags,
    'tagNames': w.tagNames,
    'grad': w.grad,
    'coverUrl': w.coverUrl,
    'hasSubtitle': w.hasSubtitle,
    'apiId': w.apiId,
    'hasReview': w.hasReview,
  };

  Work _workFromJson(Map<String, dynamic> wm) => Work(
    rj: wm['rj'] as String,
    title: wm['title'] as String,
    circle: wm['circle'] as String,
    va: wm['va'] as String,
    age: Age.values[(wm['age'] as int?) ?? 0],
    ageKnown: wm['ageKnown'] != false,
    dur: wm['dur'] as String? ?? '',
    releaseDate: wm['releaseDate'] as String? ?? '',
    tags: List<String>.from((wm['tags'] as List?) ?? const []),
    grayTags: List<String>.from((wm['grayTags'] as List?) ?? const []),
    tagNames: TagNames.fromJson(wm['tagNames']),
    grad: (wm['grad'] as int?) ?? 0,
    coverUrl: wm['coverUrl'] as String?,
    hasSubtitle: (wm['hasSubtitle'] as bool?) ?? false,
    apiId: wm['apiId'] as int?,
    hasReview: wm['hasReview'] as bool?,
  );

  Map<String, dynamic> _nodeToJson(MediaNode n) => {
    'title': n.title,
    'type': n.type,
    'path': n.path,
    'children': n.children.map(_nodeToJson).toList(),
    if (n.url != null) 'url': n.url,
    if (n.downloadUrl != null) 'downloadUrl': n.downloadUrl,
    if (n.duration > 0) 'duration': n.duration,
    if (n.work != null) 'work': _workToJson(n.work!),
  };

  MediaNode _nodeFromJson(Map<String, dynamic> m) => MediaNode(
    title: m['title'] as String,
    type: m['type'] as String,
    path: m['path'] as String,
    children: ((m['children'] as List?) ?? const [])
        .map((e) => _nodeFromJson(e as Map<String, dynamic>))
        .toList(),
    url: m['url'] as String?,
    downloadUrl: m['downloadUrl'] as String?,
    duration: (m['duration'] as num?)?.toInt() ?? 0,
    work: m['work'] is Map<String, dynamic>
        ? _workFromJson(m['work'] as Map<String, dynamic>)
        : null,
  );
}
