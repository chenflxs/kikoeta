part of '../data.dart';

extension AppStatePersistence on AppState {
  // ---------- Rust 设置持久化 ----------
  Future<void> loadFromRust({bool restorePlayback = true}) async {
    final theme = SettingsStore.get('theme');
    if (theme == 'light') {
      themeMode = ThemeMode.light;
    } else if (theme == 'dark') {
      themeMode = ThemeMode.dark;
    } else {
      themeMode = ThemeMode.system;
    }
    final uiScale = int.tryParse(SettingsStore.get('ui_scale_percent') ?? '');
    if (uiScale != null) {
      uiScalePercent = AppState._normalizeUiScalePercent(uiScale);
    }
    final engine = SettingsStore.get('engine');
    if (engine != null && engine.isNotEmpty) this.engine = engine;
    final asmrUser = SettingsStore.get('asmr_user');
    if (asmrUser != null && asmrUser.isNotEmpty) this.asmrUser = asmrUser;
    final asmrPass = SettingsStore.get('asmr_pass');
    if (asmrPass != null) this.asmrPass = asmrPass;
    final sites = SettingsStore.get('sites');
    if (sites != null && sites.isNotEmpty) {
      try {
        final list = jsonDecode(sites) as List;
        customSites
          ..clear()
          ..addAll(
            list.map(
              (e) => CustomSite(
                alias: e['alias'] as String,
                url: e['url'] as String,
                user: (e['user'] as String?) ?? '',
                pass: (e['pass'] as String?) ?? '',
              ),
            ),
          );
      } catch (_) {}
    }
    // 服务器选择持久化恢复（容错：无站点时回退 one 站）
    final srvCustom = SettingsStore.get('server_custom');
    if (srvCustom != null) customServer = srvCustom == '1';
    final srvIdx = SettingsStore.get('server_idx');
    if (srvIdx != null) customServerIdx = int.tryParse(srvIdx) ?? 0;
    if (customSites.isEmpty) customServer = false;
    if (customServer &&
        (customServerIdx < 0 || customServerIdx >= customSites.length)) {
      customServer = false;
      customServerIdx = 0;
    }
    final source = SettingsStore.get('login_source');
    if (!hasDlsiteSession) {
      try {
        _dlsiteSession = DlsitePlaySession.active =
            await DlsitePlaySession.restore();
      } catch (_) {
        _dlsiteSession = DlsitePlaySession.active = null;
      }
    }
    _useDlsite = source == 'dlsite' && hasDlsiteSession;
    if (isDlsite) {
      customServer = false;
    } else if (!customServer && !hasOneCredentials) {
      customServer = customSites.isNotEmpty;
    }
    final recommenderUuid = SettingsStore.get('recommender_uuid');
    if (recommenderUuid != null && recommenderUuid.isNotEmpty) {
      this.recommenderUuid = recommenderUuid;
    } else {
      this.recommenderUuid = newUuidV4();
      SettingsStore.set('recommender_uuid', this.recommenderUuid);
    }
    // Create the remote lyrics library identity on first startup so its daily
    // quota stays stable before the first request.
    LyricsLibraryClientId.ensure();
    final volume = SettingsStore.get('volume');
    if (volume != null) {
      this.volume = (double.tryParse(volume) ?? 100)
          .clamp(0, volumeMax)
          .toDouble();
    }
    final cd = SettingsStore.get('clipboard_detect');
    if (cd != null) clipboardDetect = cd == '1';
    final lsCoverSetting = SettingsStore.get('ls_cover');
    if (lsCoverSetting != null) lsCover = lsCoverSetting == '1';
    final notifCoverSetting = SettingsStore.get('notif_cover');
    if (notifCoverSetting != null) notifCover = notifCoverSetting == '1';
    androidLyricsHideWhenPaused =
        SettingsStore.get('android_lyrics_hide_when_paused') == '1';
    androidExternalDownloads =
        SettingsStore.get(AndroidDownloadStorage.settingKey) == '1';
    final releaseInterfaceSetting = SettingsStore.get('release_interface');
    if (releaseInterfaceSetting != null) {
      releaseInterface = releaseInterfaceSetting == '1';
    }
    final ep = SettingsStore.get('ear_pause');
    if (ep != null) earPause = ep == '1';
    final iae = SettingsStore.get('ignore_audio_focus');
    if (iae != null) ignoreAudioFocus = iae == '1';
    playbackSeekBackwardSeconds = AppState.normalizePlaybackSeekSeconds(
      int.tryParse(SettingsStore.get('playback_seek_backward_seconds') ?? '') ??
          AppState.playbackSeekDefaultSeconds,
    );
    playbackSeekForwardSeconds = AppState.normalizePlaybackSeekSeconds(
      int.tryParse(SettingsStore.get('playback_seek_forward_seconds') ?? '') ??
          AppState.playbackSeekDefaultSeconds,
    );
    playbackToggleShortcutKey = _readShortcutKey(
      'playback_shortcut_toggle',
      LogicalKeyboardKey.space.keyId,
    );
    playbackPreviousShortcutKey = _readShortcutKey(
      'playback_shortcut_previous',
      LogicalKeyboardKey.pageUp.keyId,
    );
    playbackNextShortcutKey = _readShortcutKey(
      'playback_shortcut_next',
      LogicalKeyboardKey.pageDown.keyId,
    );
    playbackSeekBackwardShortcutKey = _readShortcutKey(
      'playback_shortcut_seek_backward',
      LogicalKeyboardKey.arrowLeft.keyId,
    );
    playbackSeekForwardShortcutKey = _readShortcutKey(
      'playback_shortcut_seek_forward',
      LogicalKeyboardKey.arrowRight.keyId,
    );
    desktopLyricsShortcut =
        DesktopLyricsShortcut.decode(
          SettingsStore.get(DesktopLyricsShortcut.settingKey),
        ) ??
        DesktopLyricsShortcut.defaultValue;
    final ipb = SettingsStore.get('initial_path_behavior');
    if (ipb != null && ipb.isNotEmpty) initialPathBehavior = ipb;
    final mediaOnly = SettingsStore.get('media_files_only');
    if (mediaOnly != null) mediaFilesOnly = mediaOnly == '1';
    final sep = SettingsStore.get('se_preference');
    if (sep != null) sePreference = sep == '1';
    final atp = SettingsStore.get('audio_type_preference');
    if (atp != null && atp.isNotEmpty) {
      try {
        audioTypePreference
          ..clear()
          ..addAll((jsonDecode(atp) as List).cast<String>());
      } catch (_) {}
    }
    final sfw = SettingsStore.get('sfw');
    sfwMode = sfw == '1';
    if (sfwMode) {
      ageFilters
        ..clear()
        ..add(0);
    }
    final dl = SettingsStore.get('desktop_lyrics');
    if (dl != null) desktopLyricsOn = dl == '1';
    final libraryBroadcast = SettingsStore.get('lyrics_library_broadcast');
    if (libraryBroadcast != null) {
      lyricsLibraryBroadcastOn = libraryBroadcast == '1';
    }
    final lla = SettingsStore.get('lyrics_library_auto');
    if (lla != null) lyricsLibraryAuto = lla == '1';
    lyricsSkipEmpty = SettingsStore.get('lyrics_skip_empty') == '1';
    final lfs = SettingsStore.get('lyrics_font_size');
    if (lfs != null) {
      lyricsFontSize = (double.tryParse(lfs) ?? 20).clamp(12, 64);
    }
    final lc = SettingsStore.get('lyrics_color');
    if (lc != null) lyricsColor = int.tryParse(lc) ?? 0xFFFFFFFF;
    final loc = SettingsStore.get('lyrics_outline_color');
    if (loc != null) lyricsOutlineColor = int.tryParse(loc) ?? 0xFF000000;
    final low = SettingsStore.get('lyrics_outline_width');
    if (low != null) {
      lyricsOutlineWidth = (double.tryParse(low) ?? 1).clamp(0, 4);
    }
    lyricsOpacityPercent =
        (int.tryParse(SettingsStore.get('lyrics_opacity_percent') ?? '') ?? 100)
            .clamp(10, 100);
    lyricsFollowSystemFont =
        SettingsStore.get('lyrics_follow_system_font') == '1';
    lyricsFontBold =
        !lyricsFollowSystemFont && SettingsStore.get('lyrics_font_bold') == '1';
    final lld = SettingsStore.get('lyrics_locked_desktop');
    if (lld != null) lyricsLockedDesktop = lld == '1';
    final androidLock = SettingsStore.get('lyrics_locked_android');
    if (androidLock != null) {
      lyricsLockedAndroid = androidLock == '1';
    } else {
      // Read the discontinued orientation settings only for one-time migration.
      lyricsLockedAndroid =
          SettingsStore.get('lyrics_locked_portrait') == '1' ||
          SettingsStore.get('lyrics_locked_landscape') == '1';
      SettingsStore.set(
        'lyrics_locked_android',
        lyricsLockedAndroid ? '1' : '0',
      );
    }
    final conv = SettingsStore.get('conv');
    if (conv != null && conv.isNotEmpty) this.conv = conv;
    final eqOn = SettingsStore.get('eq_on');
    if (eqOn != null) this.eqOn = eqOn == '1';
    final eqGains = SettingsStore.get('eq_gains');
    if (eqGains != null && eqGains.isNotEmpty) {
      try {
        final list = jsonDecode(eqGains) as List;
        for (var i = 0; i < 10 && i < list.length; i++) {
          this.eqGains[i] = (list[i] as num).toDouble();
        }
      } catch (_) {}
    }
    eqCustomPresets.clear();
    final eqCustomRaw = SettingsStore.get('eq_custom_presets');
    if (eqCustomRaw != null && eqCustomRaw.isNotEmpty) {
      try {
        final list = jsonDecode(eqCustomRaw) as List;
        final seen = <String>{};
        for (final item in list) {
          final preset = CustomEqPreset.fromJson(item);
          if (preset != null && seen.add(preset.name)) {
            eqCustomPresets.add(preset);
          }
        }
      } catch (_) {}
    }
    limiterOn = SettingsStore.get('limiter_on') == '1';
    keepScreenOn = SettingsStore.get('keep_screen_on') == '1';
    playbackSpeedEnabled = SettingsStore.get('playback_speed_enabled') == '1';
    playbackRate = playbackSpeedEnabled
        ? normalizePlaybackRate(
            double.tryParse(SettingsStore.get('playback_rate') ?? '') ?? 1.0,
          )
        : 1.0;
    final channelMode = SettingsStore.get('audio_channel_mode');
    audioChannelMode = AudioChannelMode.values.firstWhere(
      (mode) => mode.name == channelMode,
      orElse: () => AudioChannelMode.stereo,
    );
    _restoreSourceFavorites();
    final sh = SettingsStore.get('search_history');
    if (sh != null && sh.isNotEmpty) {
      try {
        history
          ..clear()
          ..addAll((jsonDecode(sh) as List).cast<String>());
      } catch (_) {}
    }
    final ph = SettingsStore.get('play_history');
    if (ph != null && ph.isNotEmpty) {
      try {
        playHistory
          ..clear()
          ..addAll((jsonDecode(ph) as List).cast<Map<String, dynamic>>());
      } catch (_) {}
    }
    final lr = SettingsStore.get('local_resume');
    if (lr != null && lr.isNotEmpty) {
      try {
        final raw = jsonDecode(lr) as Map<String, dynamic>;
        localResume.clear();
        raw.forEach((rj, value) {
          if (value is Map) {
            localResume[rj] = Map<String, dynamic>.from(value);
          }
        });
      } catch (_) {}
    }
    final pl = SettingsStore.get('playlists');
    if (pl != null && pl.isNotEmpty) {
      try {
        final raw = jsonDecode(pl) as Map<String, dynamic>;
        playlists.clear();
        raw.forEach((name, entries) {
          playlists[name] = (entries as List).map((rawEntry) {
            final e = rawEntry as Map<String, dynamic>;
            final rawTracks = (e['tracks'] as List?) ?? const [];
            final tracks = rawTracks.map<PlaylistTrack>((rawTrack) {
              if (rawTrack is String) {
                return PlaylistTrack(title: rawTrack, path: rawTrack);
              }
              final t = rawTrack as Map<String, dynamic>;
              return PlaylistTrack(
                title: t['title'] as String? ?? '',
                path: t['path'] as String? ?? t['title'] as String? ?? '',
                url: t['url'] as String?,
                duration: (t['duration'] as num?)?.toInt() ?? 0,
              );
            }).toList();
            return PlaylistEntry(
              rj: e['rj'] as String? ?? '',
              title: e['title'] as String? ?? '',
              circle: e['circle'] as String? ?? '',
              age: Age.values.where((age) => age.name == e['age']).firstOrNull,
              tracks: tracks,
            );
          }).toList();
        });
      } catch (_) {}
    }
    final bl = SettingsStore.get('blacklist');
    if (bl != null && bl.isNotEmpty) {
      try {
        blacklist
          ..clear()
          ..addAll((jsonDecode(bl) as List).cast<Map<String, dynamic>>());
      } catch (_) {}
    }
    final ai = SettingsStore.get('ai_config');
    if (ai != null && ai.isNotEmpty) {
      try {
        final raw = jsonDecode(ai) as Map<String, dynamic>;
        aiConfig['base'] = raw['base'] as String? ?? '';
        aiConfig['model'] = raw['model'] as String? ?? '';
        aiConfig['key'] = raw['key'] as String? ?? '';
      } catch (_) {}
    }
    final indexRaw = SettingsStore.get('index_config');
    _indexModel = AppState.defaultIndexModel;
    if (indexRaw != null && indexRaw.isNotEmpty) {
      try {
        final raw = jsonDecode(indexRaw) as Map<String, dynamic>;
        final model = raw['model'];
        if (model is String && model.trim().isNotEmpty) {
          _indexModel = model.trim();
        }
        if (raw.containsKey('base') || raw.containsKey('key')) {
          _persistIndexModel();
        }
      } catch (_) {}
    }
    final dk = SettingsStore.get('deepl_key');
    if (dk != null) deeplKey = dk;
    AppLanguage.setPreference(AppLanguage.system);
    AppLanguage.setPreference(
      SettingsStore.get('ui_language') ?? AppLanguage.system,
    );
    final translationSource = SettingsStore.get('translation_source');
    this.translationSource =
        const ['auto', 'ja', 'zh', 'en'].contains(translationSource)
        ? translationSource!
        : 'auto';
    translationTarget =
        TranslationLanguage.normalizeSetting(
          SettingsStore.get('translation_target'),
        ) ??
        'zh-CN';
    final tray = SettingsStore.get('keep_tray_on_close');
    if (tray != null) keepTrayOnClose = tray == '1';
    final se = SettingsStore.get('sleep_end_at');
    if (se != null && se.isNotEmpty) {
      final t = DateTime.tryParse(se);
      if (t != null && t.isAfter(DateTime.now())) {
        sleepEndAt = t;
      } else {
        SettingsStore.set('sleep_end_at', '');
      }
    }
    final sm = SettingsStore.get('sleep_mode');
    if (sm != null && sm.isNotEmpty) sleepMode = sm;
    sleepFadeSeconds =
        int.tryParse(
          SettingsStore.get('sleep_fade_seconds') ?? '',
        )?.clamp(0, 60) ??
        0;
    final pe = SettingsStore.get('http_proxy_enabled');
    if (pe != null) httpProxyEnabled = pe == '1';
    final pu = SettingsStore.get('http_proxy');
    if (pu != null) httpProxyUrl = pu;
    _updateDlsiteProxy();
    final uc = SettingsStore.get('update_check_enabled');
    if (uc != null) updateCheckEnabled = uc == '1';
    final uiv = SettingsStore.get('update_ignored_version');
    if (uiv != null) updateIgnoredVersion = uiv;
    final cacheLimit = int.tryParse(
      SettingsStore.get('media_cache_limit_mb') ?? '',
    );
    if (cacheLimit != null) {
      mediaCacheLimitMb = cacheLimit.clamp(512, 10240).toInt();
    }
    _restoreSourceHomePreferences();
    final haf = SettingsStore.get('home_age_filter');
    if (haf != null) {
      // 兼容旧版保存的单值（0/1/2），新版使用逗号分隔的集合。
      ageFilters
        ..clear()
        ..addAll(
          haf
              .split(',')
              .map(int.tryParse)
              .whereType<int>()
              .where((value) => value >= 0 && value <= 2),
        );
    }
    // SFW 始终优先于已保存的年龄筛选。
    if (sfwMode) {
      ageFilters
        ..clear()
        ..add(0);
    }
    final doNotRememberProgress = SettingsStore.get(
      'do_not_remember_playback_progress',
    );
    if (doNotRememberProgress != null) {
      doNotRememberPlaybackProgress = doNotRememberProgress == '1';
    }
    // 恢复上次播放状态（作品/队列/位置，默认暂停，不自动播放）
    if (restorePlayback) {
      restorePlayState(
        SettingsStore.get('play_state'),
        checkpoint: SettingsStore.get('play_state_position'),
      );
    }
  }

  int _readShortcutKey(String setting, int fallback) {
    final keyId = int.tryParse(SettingsStore.get(setting) ?? '');
    return keyId == null || LogicalKeyboardKey.findKeyByKeyId(keyId) == null
        ? fallback
        : keyId;
  }

  void _restoreSourceHomePreferences() {
    randomSeed = null;
    if (isDlsite) {
      final savedSort = SettingsStore.get('dlsite_home_sort');
      sort = switch (savedSort) {
        'date' || 'rj' || 'random' => savedSort!,
        _ => 'collect',
      };
      orderAsc = SettingsStore.get('dlsite_home_order_asc') == '1';
      category = 'all';
      subtitleFilter = SubtitleFilter.none;
      return;
    }
    sort = SettingsStore.get('home_sort') ?? 'collect';
    orderAsc = SettingsStore.get('home_order_asc') == '1';
    category = switch (SettingsStore.get('home_category')) {
      'hot' => 'hot',
      'rec' => 'rec',
      _ => 'all',
    };
    subtitleFilter = switch (SettingsStore.get('home_sub_only')) {
      '2' || 'all' => SubtitleFilter.all,
      '1' || 'online' => SubtitleFilter.online,
      _ => SubtitleFilter.none,
    };
  }

  void _restoreSourceFavorites() {
    favoriteRjs.clear();
    favIds.clear();
    if (isDlsite) return;
    try {
      final saved = jsonDecode(SettingsStore.get('favs') ?? '[]') as List;
      favoriteRjs.addAll(saved.whereType<String>());
    } catch (_) {}
  }

  void _persistIndexModel() =>
      SettingsStore.set('index_config', jsonEncode({'model': _indexModel}));

  void _persistServer() {
    SettingsStore.set('server_custom', customServer ? '1' : '0');
    SettingsStore.set('server_idx', '$customServerIdx');
  }

  void _persistSites() {
    SettingsStore.set(
      'sites',
      jsonEncode(
        customSites
            .map(
              (s) => {
                'alias': s.alias,
                'url': s.url,
                'user': s.user,
                'pass': s.pass,
              },
            )
            .toList(),
      ),
    );
  }

  void _persistFavs() {
    if (!isDlsite) SettingsStore.set('favs', jsonEncode(favoriteRjs));
  }

  void _persistSearchHistory() =>
      SettingsStore.set('search_history', jsonEncode(history));

  void _persistPlayHistory() =>
      _writePlaybackSetting('play_history', jsonEncode(playHistory));

  void _persistPlaylists() => SettingsStore.set(
    'playlists',
    jsonEncode(
      playlists.map(
        (name, entries) => MapEntry(
          name,
          entries
              .map(
                (e) => {
                  'rj': e.rj,
                  'title': e.title,
                  'circle': e.circle,
                  if (e.age != null) 'age': e.age!.name,
                  'tracks': e.tracks
                      .map(
                        (t) => {
                          'title': t.title,
                          'path': t.path,
                          if (t.url != null) 'url': t.url,
                          if (t.duration > 0) 'duration': t.duration,
                        },
                      )
                      .toList(),
                },
              )
              .toList(),
        ),
      ),
    ),
  );

  void _persistBlacklist() =>
      SettingsStore.set('blacklist', jsonEncode(blacklist));
}
