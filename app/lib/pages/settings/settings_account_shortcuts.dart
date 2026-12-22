part of '../settings_page.dart';

extension _SettingsAccountShortcuts on _SettingsPageState {
  Widget? _healthBadge(String key) {
    final health = _health[key];
    if (health == null) return null;
    final l10n = context.l10n;
    final text = health.hasData
        ? '${l10n.settingsPageHealthBadgeStartsWith} · ${health.data}ms'
        : health.hasError
        ? l10n.settingsPageAutoCheckSetState2
        : l10n.settingsPageAutoCheckSetState;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          color: health.hasData
              ? p.green
              : health.hasError
              ? p.red
              : p.muted,
        ),
      ),
    );
  }

  Future<void> _autoCheckAll() {
    final jobs = <Future<void>>[];
    if (app.asmrUser.isNotEmpty && app.asmrPass.isNotEmpty) {
      jobs.add(
        _autoCheck('asmr', 'https://api.asmr.one', app.asmrUser, app.asmrPass),
      );
    }
    for (var i = 0; i < app.customSites.length; i++) {
      final s = app.customSites[i];
      if (s.user.isNotEmpty && s.pass.isNotEmpty) {
        jobs.add(_autoCheck('site$i', s.url, s.user, s.pass));
      }
    }
    return Future.wait(jobs);
  }

  /// 检测服务器；可达且已配置账密时自动登录；灰点=服务器不可达/未配置
  Future<void> _autoCheck(
    String key,
    String base,
    String user,
    String pass,
  ) async {
    _update(() {
      _health[key] = const AsyncSnapshot<int>.waiting();
      _loginStatus[key] = 'gray';
    });
    int health;
    try {
      health = await ApiService.checkHealth(app, base);
    } catch (error, stackTrace) {
      if (!mounted) return;
      _update(() {
        _health[key] = AsyncSnapshot<int>.withError(
          ConnectionState.done,
          error,
          stackTrace,
        );
        _loginStatus[key] = 'gray';
      });
      return;
    }
    if (!mounted) return;
    _update(() {
      _health[key] = AsyncSnapshot<int>.withData(ConnectionState.done, health);
    });
    if (user.isEmpty || pass.isEmpty) {
      _update(() => _loginStatus[key] = 'gray');
      return;
    }
    try {
      await ApiService.login(app, base, user, pass);
      if (!app.isDlsite) {
        app.loginEpoch++;
        app.notify();
      }
      if (mounted) _update(() => _loginStatus[key] = 'ok');
    } catch (_) {
      if (mounted) _update(() => _loginStatus[key] = 'fail');
    }
  }

  String _dlsiteAccountStatus() {
    if (!app.hasDlsiteSession) return context.l10n.settingsPageSectionsSub;
    return switch (Localizations.localeOf(context)) {
      Locale(languageCode: 'zh', scriptCode: 'Hant') => '已儲存登入',
      Locale(languageCode: 'zh') => '已保存登录',
      Locale(languageCode: 'ja') => 'ログイン情報を保存済み',
      Locale(languageCode: 'ru') => 'Вход сохранён',
      _ => 'Sign-in saved',
    };
  }

  String _dlsiteForgetLabel() => switch (Localizations.localeOf(context)) {
    Locale(languageCode: 'zh', scriptCode: 'Hant') => '登出 DLsite Play',
    Locale(languageCode: 'zh') => '退出 DLsite Play 登录',
    Locale(languageCode: 'ja') => 'DLsite Play からログアウト',
    Locale(languageCode: 'ru') => 'Выйти из DLsite Play',
    _ => 'Sign out of DLsite Play',
  };

  Future<void> _configureDlsite() async {
    await DlsiteLoginPage.showAccountSettings(context, app);
  }

  Future<void> _confirmForgetDlsite() async {
    final label = _dlsiteForgetLabel();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: p.surface,
        title: Text(
          label,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(label),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await app.signOutDlsite();
      if (mounted && app.loginRequired) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) _toast(context.l10n.settingsPageAutoCheckSetState2);
    }
  }

  Widget _loginDot(String key) {
    final s = _loginStatus[key];
    final color = s == 'ok'
        ? p.green
        : s == 'fail'
        ? p.red
        : p.dim;
    return _accountStatusDot(color);
  }

  Widget _accountStatusDot(Color color) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
    );
  }

  /// 打开项目仓库主页
  Future<void> _openRepo() async {
    final l10n = context.l10n;
    final ok = await launchUrl(
      Uri.parse('https://github.com/chenflxs/kikoeta'),
      mode: LaunchMode.externalApplication,
    );
    if (!ok) _toast(l10n.settingsPageOpenRepoToast);
  }

  /// 版本号彩蛋：像安卓开发者模式一样连续点击——前 3 次静默，
  /// 之后提示剩余步数；3 秒内没有下一次点击则重置计数；归零后弹窗
  void _onVersionTap() {
    _devTimer?.cancel();
    _devTaps++;
    if (_devTaps >= 7) {
      _devTaps = 0;
      showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          backgroundColor: p.surface,
          title: Text(
            context.l10n.settingsPageOnVersionTapText2,
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          content: Text(
            context.l10n.settingsPageOnVersionTapText3,
            style: TextStyle(fontSize: 13),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(
                context.l10n.settingsPageOnVersionTapText,
                style: TextStyle(color: p.accent),
              ),
            ),
          ],
        ),
      );
      return;
    }
    if (_devTaps > 3) {
      _toast(
        context.l10n.settingsPageOnVersionTapToast((7 - _devTaps).toString()),
      );
    }
    _devTimer = Timer(const Duration(seconds: 3), () {
      _devTaps = 0;
      _devTimer = null;
    });
  }

  Widget _playbackShortcutRow({
    required IconData icon,
    required String title,
    required String action,
    required int keyId,
    bool physical = false,
    required ValueChanged<int> onChanged,
  }) {
    return _row(
      icon: icon,
      title: title,
      sub: context.l10n.settingsPagePlaybackShortcutRowSub,
      trailing: _shortcutTrailing(_shortcutLabel(keyId, physical: physical)),
      onTap: () => _editPlaybackShortcut(
        action: action,
        title: title,
        keyId: keyId,
        physical: physical,
        onChanged: onChanged,
      ),
    );
  }

  Widget _shortcutTrailing(String label) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: p.accent,
        ),
      ),
      const SizedBox(width: 6),
      Icon(Icons.chevron_right, size: 18, color: p.dim),
    ],
  );

  String _shortcutLabel(int keyId, {bool physical = false}) {
    final key = LogicalKeyboardKey.findKeyByKeyId(keyId);
    if (key == LogicalKeyboardKey.space) return 'Space';
    if (key == LogicalKeyboardKey.pageUp) return 'PageUp';
    if (key == LogicalKeyboardKey.pageDown) return 'PageDown';
    if (key == LogicalKeyboardKey.arrowLeft) {
      return context.l10n.settingsPageShortcutLabelText3;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      return context.l10n.settingsPageShortcutLabelText2;
    }
    return key?.debugName ??
        key?.keyLabel ??
        context.l10n.settingsPageShortcutLabelText;
  }

  Future<void> _editPlaybackShortcut({
    required String action,
    required String title,
    required int keyId,
    required bool physical,
    required ValueChanged<int> onChanged,
  }) async {
    final l10n = context.l10n;
    final focusNode = FocusNode();
    try {
      final nextKeyId = await showDialog<int>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: p.surface,
          title: Text(
            title,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          content: KeyboardListener(
            focusNode: focusNode,
            autofocus: true,
            onKeyEvent: (event) {
              if (event is! KeyDownEvent) return;
              final key = event.logicalKey;
              if (key == LogicalKeyboardKey.escape) {
                Navigator.of(ctx).pop();
              } else if (!_isModifierKey(key)) {
                Navigator.of(
                  ctx,
                ).pop(physical ? event.physicalKey.usbHidUsage : key.keyId);
              }
            },
            child: SizedBox(
              width: 260,
              child: Text(
                l10n.settingsPageNextKeyIdText(
                  (_shortcutLabel(keyId, physical: physical)).toString(),
                ),
                style: TextStyle(fontSize: 13, color: p.text),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(l10n.cancel),
            ),
          ],
        ),
      );
      if (!mounted || nextKeyId == null) return;
      final conflict = _shortcutConflict(action, nextKeyId, physical: physical);
      if (conflict != null) {
        _toast(
          l10n.settingsPageEditPlaybackShortcutToast((conflict).toString()),
        );
        return;
      }
      onChanged(nextKeyId);
    } finally {
      focusNode.dispose();
    }
  }

  String _desktopLyricsShortcutLabel(DesktopLyricsShortcut shortcut) => [
    if (shortcut.control) 'Ctrl',
    if (shortcut.alt) 'Alt',
    if (shortcut.shift) 'Shift',
    if (shortcut.key.keyId < 0x80 && shortcut.key != LogicalKeyboardKey.space)
      shortcut.key.keyLabel.toUpperCase()
    else
      _shortcutLabel(shortcut.key.keyId),
  ].join(' + ');

  Future<void> _editDesktopLyricsShortcut() async {
    final l10n = context.l10n;
    final current = _desktopLyricsShortcutLabel(app.desktopLyricsShortcut);
    final tray = WindowsTrayService.instance;
    tray.recordingLyricsShortcut = true;
    try {
      var invalidKey = false;
      final shortcut = await showDialog<DesktopLyricsShortcut>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            backgroundColor: p.surface,
            title: Text(
              l10n.desktopLyrics,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            content: Focus(
              autofocus: true,
              onKeyEvent: (_, event) {
                if (event is! KeyDownEvent) return KeyEventResult.ignored;
                final key = event.logicalKey;
                if (key == LogicalKeyboardKey.escape) {
                  Navigator.of(ctx).pop();
                  return KeyEventResult.handled;
                }
                if (_isModifierKey(key)) return KeyEventResult.ignored;
                final keyboard = HardwareKeyboard.instance;
                final shortcut = keyboard.isMetaPressed
                    ? null
                    : DesktopLyricsShortcut.fromKey(
                        key,
                        control: keyboard.isControlPressed,
                        alt: keyboard.isAltPressed,
                        shift: keyboard.isShiftPressed,
                      );
                if (shortcut == null) {
                  setDialogState(() => invalidKey = true);
                } else {
                  Navigator.of(ctx).pop(shortcut);
                }
                return KeyEventResult.handled;
              },
              child: SizedBox(
                width: 260,
                child: Text(
                  l10n.desktopLyricsShortcutHint(current),
                  style: TextStyle(
                    fontSize: 13,
                    color: invalidKey ? p.red : p.text,
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text(l10n.cancel),
              ),
            ],
          ),
        ),
      );
      if (mounted && shortcut != null) {
        await _changeDesktopLyricsShortcut(shortcut);
      }
    } finally {
      tray.recordingLyricsShortcut = false;
    }
  }

  Future<void> _changeDesktopLyricsShortcut(
    DesktopLyricsShortcut shortcut,
  ) async {
    try {
      await WindowsTrayService.instance.changeLyricsShortcut(shortcut);
    } catch (error, stack) {
      AppLog.recordError('change desktop lyrics shortcut', error, stack);
      if (mounted) _toast(context.l10n.desktopLyricsShortcutUnavailable);
    }
  }

  Future<void> _resetShortcutKeys() async {
    app.resetPlaybackShortcutKeys();
    if (Platform.isWindows) {
      await _changeDesktopLyricsShortcut(DesktopLyricsShortcut.defaultValue);
    }
  }

  String? _shortcutConflict(
    String action,
    int keyId, {
    required bool physical,
  }) {
    if (physical) {
      if (action != 'seek_forward' &&
          keyId == app.playbackSeekForwardShortcutKey) {
        return context.l10n.seekForward;
      }
      if (action != 'seek_backward' &&
          keyId == app.playbackSeekBackwardShortcutKey) {
        return context.l10n.seekBackward;
      }
      return null;
    }
    if (action != 'toggle' && keyId == app.playbackToggleShortcutKey) {
      return context.l10n.settingsPageShortcutConflictText3;
    }
    if (action != 'previous' && keyId == app.playbackPreviousShortcutKey) {
      return context.l10n.settingsPageShortcutConflictText2;
    }
    if (action != 'next' && keyId == app.playbackNextShortcutKey) {
      return context.l10n.settingsPageShortcutConflictText;
    }
    return null;
  }

  bool _isModifierKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.controlLeft ||
      key == LogicalKeyboardKey.controlRight ||
      key == LogicalKeyboardKey.shiftLeft ||
      key == LogicalKeyboardKey.shiftRight ||
      key == LogicalKeyboardKey.altLeft ||
      key == LogicalKeyboardKey.altRight ||
      key == LogicalKeyboardKey.metaLeft ||
      key == LogicalKeyboardKey.metaRight;

  /// 完全重置：5 秒倒计时确认 → 停止播放/隐藏悬浮窗 → 清空全部数据 → 自动回到登录页
  Future<void> _confirmReset() async {
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _ResetConfirmDialog(),
    );
    if (ok != true || !mounted) return;
    // 停止播放与悬浮窗
    try {
      await AppPlayer.instance.stop();
    } catch (_) {}
    DesktopLyricsOverlay.instance.hide();
    await AndroidLyricsOverlay.instance.hide();
    await LyricsLibraryBroadcastService.instance.stop();
    // 清空内存 + SQLite（loginRequired 回到 true，自动切到登录页）
    app.resetAll();
    LyricsLibraryService.instance.resetIndexCache();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(l10n.settingsPageConfirmResetText)),
      );
  }
}
