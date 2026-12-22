import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data.dart';
import '../services/android_battery.dart';
import '../services/android_download_storage.dart';
import '../services/android_lyrics_overlay.dart';
import '../services/api_service.dart';
import '../services/app_log.dart';
import '../services/desktop_lyrics_overlay.dart';
import '../services/desktop_lyrics_shortcut.dart';
import '../services/lyrics_library_broadcast_service.dart';
import '../services/lyrics_library_service.dart';
import '../services/player_service.dart';
import '../ui/motion/theme_reveal.dart';
import '../services/update_service.dart';
import '../services/windows_tray_service.dart';
import '../ui/interaction/smooth_scroll.dart';
import '../ui/primitives/app_bar_backdrop.dart';
import '../src/rust/api/translate.dart';
import '../sheets/sheets.dart';
import '../ui/theme/app_theme.dart';
import '../ui/primitives/menu_panel.dart';
import '../ui/primitives/dropdown_menu.dart';
import '../widgets/lyrics_color_picker.dart';
import '../widgets/playback_seek_seconds_control.dart';
import '../widgets/data_sync_settings.dart';
import '../l10n/strings.dart';
import '../l10n/app_language.dart';
import '../l10n/translation_language.dart';
import 'dlsite_login_page.dart';

part 'settings/reset_confirm_dialog.dart';
part 'settings/settings_playback_lyrics.dart';
part 'settings/settings_translate_sync.dart';
part 'settings/settings_account_shortcuts.dart';

class SettingsPage extends StatefulWidget {
  final AppState app;
  final String? sectionKey;

  const SettingsPage({super.key, required this.app, this.sectionKey});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final Map<String, AsyncSnapshot<int>> _health = {};
  final Map<String, String> _loginStatus = {};
  // 电池优化白名单状态（仅安卓）：true=已关闭省电优化 / false=未关闭 / null=未知或非安卓
  bool? _batteryIgnoring;
  bool? _externalDownloadsPermitted;
  bool _togglingExternalDownloads = false;
  bool _exportingLog = false;
  // 版本号彩蛋：连续点击计数（前 3 次静默，超过 3 秒未点击则重置）
  int _devTaps = 0;
  Timer? _devTimer;
  late final TextEditingController _aiBase;
  late final TextEditingController _aiModel;
  late final TextEditingController _aiKey;
  late final TextEditingController _deeplKey;
  late final TextEditingController _proxyCtrl;

  AppState get app => widget.app;

  List<String> get _activeAiModels =>
      app.engine == 'index' ? app.indexModels : app.openAiModels;

  String? get _sectionKey => widget.sectionKey;

  @override
  void initState() {
    super.initState();
    // 设置页大量控件直接渲染 AppState 字段（开关、分段按钮等），
    // 自行监听以在状态变化时刷新（此前依赖根级全树重建）
    app.addListener(_onAppChanged);
    _aiBase = TextEditingController(text: app.aiConfig['base']);
    _aiModel = TextEditingController(text: app.activeAiConfig['model']);
    _aiKey = TextEditingController(text: app.aiConfig['key']);
    _deeplKey = TextEditingController(text: app.deeplKey);
    _proxyCtrl = TextEditingController(text: app.httpProxyUrl);
    if (Platform.isAndroid) {
      AndroidBattery.instance.isIgnoring().then((v) {
        if (mounted) setState(() => _batteryIgnoring = v);
      });
      AndroidDownloadStorage.instance.hasPermission().then((v) {
        if (mounted) setState(() => _externalDownloadsPermitted = v);
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _autoCheckAll());
  }

  @override
  void dispose() {
    app.removeListener(_onAppChanged);
    _devTimer?.cancel();
    _aiBase.dispose();
    _aiModel.dispose();
    _aiKey.dispose();
    _deeplKey.dispose();
    _proxyCtrl.dispose();
    super.dispose();
  }

  Palette get p => Theme.of(context).brightness == Brightness.dark
      ? AppColors.dark
      : AppColors.light;


  void _onAppChanged() {
    if (mounted) setState(() {});
  }

  void _update(VoidCallback fn) => setState(fn);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        flexibleSpace: const AppBarScrollBackdrop(),
        title: Text(
          _sectionKey == null
              ? context.l10n.settings
              : _sectionTitle(_sectionKey!),
        ),
        leading: const BackButton(),
      ),
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isAndroid = defaultTargetPlatform == TargetPlatform.android;
            final isWindows = defaultTargetPlatform == TargetPlatform.windows;
            final isDesktop =
                isWindows ||
                defaultTargetPlatform == TargetPlatform.macOS ||
                defaultTargetPlatform == TargetPlatform.linux;
            final sections = <Widget>[
              _section(
                'account',
                context.l10n.settingsPageSectionsSection5,
                _group([
                  _row(
                    icon: Icons.dns_outlined,
                    title: 'ASMR.ONE',
                    sub: app.asmrUser.isEmpty
                        ? context.l10n.settingsPageSectionsSub
                        : context.l10n.settingsPageSectionsSub8(
                            (app.asmrUser).toString(),
                          ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _healthBadge('asmr') ?? const SizedBox.shrink(),
                        _loginDot('asmr'),
                        _miniBtn(
                          context.l10n.settingsPageSectionsMiniBtn,
                          () => _autoCheck(
                            'asmr',
                            'https://api.asmr.one',
                            app.asmrUser,
                            app.asmrPass,
                          ),
                        ),
                        const SizedBox(width: 8),
                        _miniBtn(
                          context.l10n.settingsPageSectionsMiniBtn2,
                          () async {
                            await showOneConfigSheet(context, app);
                            _autoCheck(
                              'asmr',
                              'https://api.asmr.one',
                              app.asmrUser,
                              app.asmrPass,
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                  _row(
                    icon: Icons.dns_outlined,
                    title: 'DLsite Play',
                    sub: _dlsiteAccountStatus(),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _accountStatusDot(
                          app.hasDlsiteSession ? p.green : p.dim,
                        ),
                        _miniBtn(
                          context.l10n.settingsPageSectionsMiniBtn2,
                          _configureDlsite,
                        ),
                        if (app.hasDlsiteSession) ...[
                          const SizedBox(width: 4),
                          IconButton(
                            tooltip: _dlsiteForgetLabel(),
                            visualDensity: VisualDensity.compact,
                            icon: Icon(
                              Icons.delete_outline,
                              size: 17,
                              color: p.dim,
                            ),
                            onPressed: _confirmForgetDlsite,
                          ),
                        ],
                      ],
                    ),
                  ),
                  ...app.customSites.asMap().entries.map((e) {
                    final s = e.value;
                    final i = e.key;
                    return _row(
                      icon: Icons.dns_outlined,
                      title: s.alias,
                      sub: s.url + (s.user.isEmpty ? '' : ' · ${s.user}'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _healthBadge('site$i') ?? const SizedBox.shrink(),
                          _loginDot('site$i'),
                          _miniBtn(
                            context.l10n.settingsPageSectionsMiniBtn,
                            () => _autoCheck('site$i', s.url, s.user, s.pass),
                          ),
                          const SizedBox(width: 4),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: Icon(
                              Icons.edit_outlined,
                              size: 17,
                              color: p.dim,
                            ),
                            onPressed: () async {
                              await showSiteSheet(context, app, editIndex: i);
                              final fresh = app.customSites[i];
                              _autoCheck(
                                'site$i',
                                fresh.url,
                                fresh.user,
                                fresh.pass,
                              );
                            },
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: Icon(
                              Icons.delete_outline,
                              size: 17,
                              color: p.dim,
                            ),
                            onPressed: () {
                              app.removeSite(i);
                            },
                          ),
                        ],
                      ),
                    );
                  }),
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        await showSiteSheet(context, app);
                        if (app.customSites.isNotEmpty) {
                          final fresh = app.customSites.last;
                          _autoCheck(
                            'site${app.customSites.length - 1}',
                            fresh.url,
                            fresh.user,
                            fresh.pass,
                          );
                        }
                      },
                      icon: const Icon(Icons.add, size: 17),
                      label: Text(
                        context.l10n.settingsPageSectionsText9,
                        style: TextStyle(fontSize: 13),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: p.muted,
                        side: BorderSide(color: p.line),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                ]),
                rootVisible: true,
              ),
              _section(
                'translation',
                context.l10n.languageAndTranslation,
                _group([
                  _row(
                    icon: Icons.language_outlined,
                    title: context.l10n.interfaceLanguage,
                    trailing: _uiLanguageDropdown(),
                  ),
                  _row(
                    icon: Icons.translate,
                    title: context.l10n.translationEngine,
                    trailing: _engineDropdown(),
                    showDivider: false,
                  ),
                  if (app.engine == 'deepl') ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                      child: Column(
                        children: [
                          _input(
                            _deeplKey,
                            context.l10n.settingsPageSectionsInput3,
                            context.l10n.settingsPageSectionsInput4,
                            obscure: true,
                            onChanged: (_) => app.setDeeplKey(_deeplKey.text),
                          ),
                          OutlinedButton(
                            onPressed: () async {
                              final l10n = context.l10n;
                              _toast(l10n.settingsPageSectionsToast3);
                              try {
                                final r = await apiTranslateDeepl(
                                  text: 'こんにちは',
                                  src: 'ja',
                                  dst: 'zh-CN',
                                  apiKey: _deeplKey.text,
                                );
                                if (mounted) {
                                  _toast(
                                    l10n.settingsPageSectionsToast7(
                                      (r).toString(),
                                    ),
                                  );
                                }
                              } catch (e) {
                                if (mounted) {
                                  _toast(
                                    l10n.settingsPageSectionsToast6(
                                      (e).toString(),
                                    ),
                                  );
                                }
                              }
                            },
                            style: OutlinedButton.styleFrom(
                              foregroundColor: p.muted,
                              side: BorderSide(color: p.line),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: Text(
                              context.l10n.testConnection,
                              style: TextStyle(fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (app.engine == 'openai' || app.engine == 'index') ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                      child: Column(
                        children: [
                          if (app.engine == 'openai')
                            _input(
                              _aiBase,
                              context.l10n.settingsPageSectionsInput2,
                              context.l10n.settingsPageSectionsInput5,
                            ),
                          _aiModelInput(),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: _detectOpenAiModels,
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: p.muted,
                                    side: BorderSide(color: p.line),
                                  ),
                                  child: Text(
                                    context.l10n.settingsPageSectionsText8,
                                    style: TextStyle(fontSize: 13),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          if (app.engine == 'openai')
                            _input(
                              _aiKey,
                              context.l10n.settingsPageSectionsInput,
                              'sk-...',
                              obscure: true,
                            ),
                          OutlinedButton(
                            onPressed: () async {
                              final l10n = context.l10n;
                              final isIndex = app.engine == 'index';
                              final config = app.activeAiConfig;
                              _toast(l10n.settingsPageSectionsToast2);
                              try {
                                final r = await apiTranslateTest(
                                  baseUrl: config['base']!,
                                  model: config['model']!,
                                  apiKey: config['key']!,
                                );
                                if (mounted) _toast(r);
                              } catch (e) {
                                if (mounted) {
                                  _toast(
                                    isIndex
                                        ? l10n.settingsPageAutoCheckSetState2
                                        : l10n.settingsPageSectionsToast(
                                            e.toString(),
                                          ),
                                  );
                                }
                              }
                            },
                            style: OutlinedButton.styleFrom(
                              foregroundColor: p.muted,
                              side: BorderSide(color: p.line),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: Text(
                              context.l10n.testConnection,
                              style: TextStyle(fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  _row(
                    icon: null,
                    title: context.l10n.translationSourceLanguage,
                    trailing: _translationSourceDropdown(),
                  ),
                  _row(
                    icon: null,
                    title: context.l10n.translationTargetLanguage,
                    sub: context.l10n.settingsPageSectionsSub11(
                      _translationSourceLabel(app.translationSource),
                      _translationTargetLabel(app.translationTarget),
                    ),
                    trailing: _translationTargetDropdown(),
                    showDivider: false,
                  ),
                ]),
                rootVisible: false,
                rootCardRadius: const BorderRadius.vertical(
                  top: Radius.circular(16),
                ),
                rootCardMargin: const EdgeInsets.only(top: 14),
              ),
              _section(
                'lyrics_desktop',
                context.l10n.lyrics,
                _group([
                  _row(
                    icon: null,
                    title: context.l10n.chineseConversion,
                    sub: context.l10n.settingsPageSectionsSub3,
                    trailing: _convDropdown(),
                  ),
                  _switchRow(
                    Icons.filter_alt_outlined,
                    context.l10n.lyricsSkipEmpty,
                    context.l10n.lyricsSkipEmptyDescription,
                    app.lyricsSkipEmpty,
                    app.setLyricsSkipEmpty,
                  ),
                ]),
                rootVisible: false,
                rootEntry: false,
              ),
              _section(
                'lyrics_desktop',
                context.l10n.settingsPageSectionsSection6,
                _group([
                  _switchRow(
                    Icons.lyrics_outlined,
                    context.l10n.desktopLyrics,
                    context.l10n.settingsPageSectionsSwitchRow9,
                    app.desktopLyricsOn,
                    (v) async {
                      final l10n = context.l10n;
                      if (v && Platform.isAndroid) {
                        // 开启时先请求悬浮窗权限（未授权会拉起系统授权页）
                        final ok = await AndroidLyricsOverlay.instance
                            .requestPermission();
                        if (!ok) {
                          if (mounted) {
                            _toast(l10n.playerPageToggleDesktopLyricsToast);
                          }
                          return; // 保持关闭
                        }
                      }
                      app.setDesktopLyricsOn(v);
                    },
                  ),
                  _switchRow(
                    Icons.cell_tower,
                    context.l10n.settingsPageSectionsSwitchRow2,
                    context.l10n.settingsPageSectionsSwitchRow25,
                    app.lyricsLibraryBroadcastOn,
                    (v) async {
                      final l10n = context.l10n;
                      try {
                        await LyricsLibraryBroadcastService.instance.setEnabled(
                          v,
                        );
                        app.setLyricsLibraryBroadcastOn(v);
                      } catch (e) {
                        if (mounted) {
                          _toast(
                            v
                                ? l10n.settingsPageSectionsToast5(
                                    (e).toString(),
                                  )
                                : l10n.settingsPageSectionsToast4(
                                    (e).toString(),
                                  ),
                          );
                        }
                      }
                    },
                  ),
                  _lyricsSliderRow(
                    icon: Icons.format_size,
                    label: context.l10n.settingsPageSectionsText6,
                    displayValue: '${app.lyricsFontSize.round()}',
                    value: app.lyricsFontSize,
                    min: 12,
                    max: 64,
                    onChanged: app.setLyricsFontSize,
                    padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
                  ),
                  LyricsColorRow(
                    icon: Icons.palette_outlined,
                    label: context.l10n.settingsPageSectionsLabel,
                    value: app.lyricsColor,
                    onChanged: app.setLyricsColor,
                    previewTextColor: app.lyricsColor,
                    previewOutlineColor: app.lyricsOutlineColor,
                    previewOutlineWidth: app.lyricsOutlineWidth,
                    previewBold:
                        app.lyricsFontBold && !app.lyricsFollowSystemFont,
                  ),
                  LyricsColorRow(
                    icon: Icons.border_color_outlined,
                    label: context.l10n.settingsPageSectionsLabel2,
                    value: app.lyricsOutlineColor,
                    onChanged: app.setLyricsOutlineColor,
                    previewTextColor: app.lyricsColor,
                    previewOutlineColor: app.lyricsOutlineColor,
                    previewOutlineWidth: app.lyricsOutlineWidth,
                    previewBold:
                        app.lyricsFontBold && !app.lyricsFollowSystemFont,
                    editingOutline: true,
                  ),
                  _lyricsSliderRow(
                    icon: Icons.line_weight,
                    label: context.l10n.settingsPageSectionsText5,
                    displayValue: app.lyricsOutlineWidth.toStringAsFixed(1),
                    value: app.lyricsOutlineWidth,
                    min: 0,
                    max: 4,
                    divisions: 8,
                    onChanged: app.setLyricsOutlineWidth,
                  ),
                  if (isWindows || isAndroid) ...[
                    _lyricsSliderRow(
                      icon: Icons.opacity,
                      label: context.l10n.lyricsOpacity,
                      displayValue: '${app.lyricsOpacityPercent}%',
                      value: app.lyricsOpacityPercent.toDouble(),
                      min: 10,
                      max: 100,
                      divisions: 18,
                      onChanged: (v) => app.setLyricsOpacityPercent(v.round()),
                    ),
                    _switchRow(
                      Icons.format_bold,
                      context.l10n.lyricsFontBold,
                      null,
                      app.lyricsFontBold,
                      app.setLyricsFontBold,
                    ),
                    _switchRow(
                      Icons.font_download_outlined,
                      context.l10n.lyricsFollowSystemFont,
                      null,
                      app.lyricsFollowSystemFont,
                      app.setLyricsFollowSystemFont,
                    ),
                  ],
                  if (isAndroid)
                    _switchRow(
                      Icons.lock_outline,
                      context.l10n.lockDesktopLyrics,
                      context.l10n.androidLyricsLockDescription,
                      app.lyricsLockedAndroid,
                      app.setLyricsLockedAndroid,
                      showDivider: false,
                    )
                  else
                    _lockRow(
                      context.l10n.settingsPageSectionsLockRow,
                      app.lyricsLockedDesktop,
                      () => app.setLyricsLockedDesktop(false),
                      showDivider: false,
                    ),
                ]),
                rootVisible: false,
                rootCardRadius: BorderRadius.zero,
              ),
              _section(
                'playback',
                context.l10n.play,
                _group([
                  _switchRow(
                    Icons.content_paste_search,
                    context.l10n.settingsPageSectionsSwitchRow3,
                    context.l10n.settingsPageSectionsSwitchRow15,
                    app.clipboardDetect,
                    (v) {
                      app.setClipboardDetect(v);
                    },
                  ),
                  _switchRow(
                    Icons.restart_alt_outlined,
                    context.l10n.settingsPageSectionsSwitchRow7,
                    context.l10n.settingsPageSectionsSwitchRow24,
                    app.doNotRememberPlaybackProgress,
                    app.setDoNotRememberPlaybackProgress,
                  ),
                  _switchRow(
                    Icons.speed,
                    context.l10n.playbackSpeedEntry,
                    context.l10n.playbackSpeedEntryDescription,
                    app.playbackSpeedEnabled,
                    app.setPlaybackSpeedEnabled,
                  ),
                  _row(
                    icon: Icons.fast_rewind,
                    title: context.l10n.settingsPageSectionsTitle3,
                    sub: context.l10n.settingsPageSectionsSub6,
                    trailing: PlaybackSeekSecondsControl(
                      label: context.l10n.seekBackward,
                      value: app.playbackSeekBackwardSeconds,
                      onChanged: app.setPlaybackSeekBackwardSeconds,
                    ),
                  ),
                  _row(
                    icon: Icons.fast_forward,
                    title: context.l10n.settingsPageSectionsTitle4,
                    sub: context.l10n.settingsPageSectionsSub6,
                    trailing: PlaybackSeekSecondsControl(
                      label: context.l10n.seekForward,
                      value: app.playbackSeekForwardSeconds,
                      onChanged: app.setPlaybackSeekForwardSeconds,
                    ),
                  ),
                  if (isDesktop)
                    _row(
                      icon: Icons.keyboard_outlined,
                      title: context.l10n.playbackShortcuts,
                      trailing: Icon(
                        Icons.chevron_right,
                        size: 20,
                        color: p.dim,
                      ),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => SettingsPage(
                            app: app,
                            sectionKey: 'playback_shortcuts',
                          ),
                        ),
                      ),
                    ),
                  if (isAndroid) ...[
                    _switchRow(
                      Icons.light_mode_outlined,
                      context.l10n.playerKeepScreenOn,
                      context.l10n.playerKeepScreenOnHint,
                      app.keepScreenOn,
                      app.setKeepScreenOn,
                    ),
                    _switchRow(
                      Icons.headphones_outlined,
                      context.l10n.settingsPageSectionsSwitchRow8,
                      context.l10n.settingsPageSectionsSwitchRow18,
                      app.earPause,
                      (v) => app.setEarPause(v),
                    ),
                    _switchRow(
                      Icons.speaker_group_outlined,
                      context.l10n.settingsPageSectionsSwitchRow5,
                      context.l10n.settingsPageSectionsSwitchRow19,
                      app.ignoreAudioFocus,
                      (v) => app.setIgnoreAudioFocus(v),
                    ),
                    _row(
                      icon: _batteryIgnoring == true
                          ? Icons.battery_saver
                          : Icons.battery_alert_outlined,
                      title: context.l10n.settingsPageSectionsTitle10,
                      sub: _batteryIgnoring == true
                          ? context.l10n.settingsPageSectionsSub7
                          : context.l10n.settingsPageSectionsSub4,
                      onTap: _requestBatteryIgnore,
                      trailing: _batteryIgnoring == null
                          ? null
                          : _miniBtn(
                              _batteryIgnoring!
                                  ? context.l10n.settingsPageSectionsMiniBtn4
                                  : context.l10n.settingsPageSectionsMiniBtn3,
                              _requestBatteryIgnore,
                            ),
                    ),
                  ],
                  if (isWindows)
                    _switchRow(
                      Icons.desktop_windows_outlined,
                      context.l10n.settingsPageSectionsSwitchRow10,
                      app.keepTrayOnClose
                          ? context.l10n.settingsPageSectionsSwitchRow23
                          : context.l10n.settingsPageSectionsSwitchRow22,
                      app.keepTrayOnClose,
                      app.setKeepTrayOnClose,
                    ),
                  _mediaCacheLimitRow(showDivider: false),
                ]),
                rootVisible: false,
                rootEntry: true,
                rootCardRadius: BorderRadius.zero,
              ),
              _section(
                'tracks',
                context.l10n.settingsPageSectionsSection,
                _group([
                  _switchRow(
                    Icons.route_outlined,
                    context.l10n.settingsPageSectionsSwitchRow,
                    context.l10n.settingsPageSectionsSwitchRow14,
                    app.initialPathBehavior == 'auto',
                    (v) => app.setInitialPathBehavior(v ? 'auto' : 'root'),
                    showDivider: app.initialPathBehavior == 'auto',
                  ),
                  if (app.initialPathBehavior == 'auto') ...[
                    _switchRow(
                      Icons.hearing_outlined,
                      context.l10n.settingsPageSectionsSwitchRow4,
                      context.l10n.settingsPageSectionsSwitchRow13,
                      app.sePreference,
                      (v) => app.setSePreference(v),
                    ),
                    _row(
                      icon: Icons.audiotrack_outlined,
                      title: context.l10n.settingsPageSectionsTitle8,
                      sub: app.audioTypePreference.join(' > '),
                      onTap: _editAudioTypePreference,
                      trailing: Icon(
                        Icons.drag_indicator,
                        size: 18,
                        color: p.dim,
                      ),
                      showDivider: false,
                    ),
                  ],
                ]),
                rootVisible: false,
                rootEntry: true,
                rootCardRadius: BorderRadius.zero,
                // 隐私区仅安卓可见；桌面端本项紧邻底部圆角卡「数据与网络」，
                // 由下一张卡的上边框负责分隔线，避免叠出 2px 粗线。
                bottomDivider: isAndroid,
              ),
              if (isAndroid)
                _section(
                  'privacy',
                  context.l10n.settingsPageSectionTitleText,
                  _group([
                    _switchRow(
                      Icons.notifications_off_outlined,
                      context.l10n.settingsPageSectionsSwitchRow11,
                      context.l10n.settingsPageSectionsSwitchRow20,
                      app.lsCover,
                      app.setLsCover,
                    ),
                    _switchRow(
                      Icons.branding_watermark_outlined,
                      context.l10n.settingsPageSectionsSwitchRow21,
                      context.l10n.settingsPageSectionsSwitchRow26,
                      app.notifCover,
                      app.setNotifCover,
                    ),
                    _switchRow(
                      Icons.subtitles_off_outlined,
                      context.l10n.androidLyricsHideWhenPaused,
                      context.l10n.androidLyricsHideWhenPausedDescription,
                      app.androidLyricsHideWhenPaused,
                      app.setAndroidLyricsHideWhenPaused,
                    ),
                    _switchRow(
                      Icons.privacy_tip_outlined,
                      context.l10n.settingsPageSectionsSwitchRow12,
                      context.l10n.settingsPageSectionsSwitchRow16,
                      app.releaseInterface,
                      app.setReleaseInterface,
                      showDivider: false,
                    ),
                  ]),
                  rootVisible: false,
                  rootCardRadius: BorderRadius.zero,
                  // 下一张卡（数据与网络）是圆角收尾卡，它自己的上边框负责这条线
                  bottomDivider: false,
                )
              else
                const SizedBox.shrink(),
              _section(
                'other',
                context.l10n.settingsPageSectionsSection2,
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    DataSyncSettings(
                      rowBuilder: _row,
                      switchRowBuilder: _switchRow,
                      groupBuilder: _group,
                    ),
                    if (isAndroid) ...[
                      const SizedBox(height: 10),
                      _group([
                        _switchRow(
                          Icons.folder_outlined,
                          context.l10n.androidExternalDownloadsTitle,
                          !app.androidExternalDownloads
                              ? context.l10n.androidExternalDownloadsPrivateHint
                              : _externalDownloadsPermitted == false
                              ? context
                                    .l10n
                                    .androidExternalDownloadsPermissionMissingHint
                              : context
                                    .l10n
                                    .androidExternalDownloadsEnabledHint,
                          app.androidExternalDownloads,
                          _togglingExternalDownloads
                              ? null
                              : _setAndroidExternalDownloads,
                          showDivider: false,
                        ),
                      ]),
                    ],
                    const SizedBox(height: 10),
                    _group([_proxySettings()]),
                    const SizedBox(height: 10),
                    _group([
                      _switchRow(
                        Icons.receipt_long_outlined,
                        context.l10n.logCapture,
                        context.l10n.logCaptureHint,
                        AppLog.enabled,
                        app.setAppLoggingEnabled,
                      ),
                      _row(
                        icon: Icons.file_upload_outlined,
                        title: context.l10n.logExport,
                        trailing: Icon(
                          Icons.chevron_right,
                          size: 20,
                          color: p.dim,
                        ),
                        onTap: _exportingLog ? null : _exportLog,
                        showDivider: false,
                      ),
                    ]),
                  ],
                ),
                rootVisible: false,
                rootEntry: true,
                rootCardRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(16),
                ),
                rootCardMargin: const EdgeInsets.only(bottom: 14),
              ),
              _section(
                'appearance',
                context.l10n.settingsPageSectionsSection3,
                _group([
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
                    child: Row(
                      children: [
                        Icon(
                          Icons.zoom_out_map_outlined,
                          size: 17,
                          color: p.accent,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            context.l10n.settingsPageSectionsText7,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Text(
                          '${app.uiScalePercent}%',
                          style: TextStyle(fontSize: 12, color: p.dim),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
                    child: Slider(
                      value: (app.uiScalePercent / 25 - 1).toDouble(),
                      min: 0,
                      max: 7,
                      divisions: 7,
                      label: '${app.uiScalePercent}%',
                      activeColor: p.accent,
                      onChanged: (value) =>
                          app.setUiScalePercent((value.round() + 1) * 25),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          app.themeMode == ThemeMode.system
                              ? Icons.brightness_auto_outlined
                              : app.themeMode == ThemeMode.light
                              ? Icons.light_mode_outlined
                              : Icons.dark_mode_outlined,
                          size: 17,
                          color: p.accent,
                        ),
                        const SizedBox(width: 12),
                        Text(
                          context.l10n.settingsPageSectionsText,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const Spacer(),
                        // 三段按钮按内容自适应宽度，不撑满整行
                        SegmentedButton<ThemeMode>(
                          segments: [
                            ButtonSegment(
                              value: ThemeMode.system,
                              label: Text(context.l10n.followSystem),
                            ),
                            ButtonSegment(
                              value: ThemeMode.light,
                              label: Text(
                                context.l10n.settingsPageSectionsText2,
                              ),
                            ),
                            ButtonSegment(
                              value: ThemeMode.dark,
                              label: Text(
                                context.l10n.settingsPageSectionsText3,
                              ),
                            ),
                          ],
                          selected: {app.themeMode},
                          showSelectedIcon: false,
                          style: ButtonStyle(
                            backgroundColor: WidgetStateProperty.resolveWith(
                              (states) => states.contains(WidgetState.selected)
                                  ? p.accent.withValues(alpha: .12)
                                  : p.surface2,
                            ),
                            foregroundColor: WidgetStateProperty.resolveWith(
                              (states) => states.contains(WidgetState.selected)
                                  ? p.accent
                                  : p.muted,
                            ),
                            // 选中段加一圈同色细边：浅色调下 12% 底色对比很弱，
                            // 只靠底色不容易一眼看出当前选的是哪一段
                            side: WidgetStateProperty.resolveWith(
                              (states) => BorderSide(
                                color: states.contains(WidgetState.selected)
                                    ? p.accent.withValues(alpha: .6)
                                    : p.line,
                                width: 1,
                              ),
                            ),
                            // 视觉高度收窄到与设置页其它内联控件（如 _selectPill）齐平；
                            // 点击热区仍由 MaterialTapTargetSize.padded 保证 48
                            minimumSize: const WidgetStatePropertyAll(
                              Size(0, 36),
                            ),
                            // 字号只在这里定义：段内 Text 不再各写一个 fontSize，
                            // 否则 11.5 与 12 互相覆盖，且字重拿不到 w600
                            textStyle: const WidgetStatePropertyAll(
                              TextStyle(
                                fontFamily: kAppFontFamily,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            padding: const WidgetStatePropertyAll(
                              EdgeInsets.symmetric(horizontal: 10),
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                          // 设置页切换主题：圆形揭示从窗口中心扩散
                          onSelectionChanged: (s) =>
                              ThemeReveal.instance.fromCenter(s.first),
                        ),
                      ],
                    ),
                  ),
                ]),
                rootVisible: true,
              ),
              _section(
                'other',
                context.l10n.settingsPageSectionsSection2,
                _group([
                  _row(
                    icon: Icons.restart_alt,
                    title: context.l10n.settingsPageSectionsTitle12,
                    sub: context.l10n.settingsPageSectionsSub5,
                    onTap: _confirmReset,
                    trailing: Text(
                      context.l10n.settingsPageSectionsText4,
                      style: TextStyle(fontSize: 12, color: p.red),
                    ),
                    showDivider: false,
                  ),
                ]),
                rootVisible: false,
                rootEntry: false,
              ),
              _section(
                'about',
                context.l10n.settingsPageSectionsSection4,
                _group([
                  _switchRow(
                    Icons.system_update_outlined,
                    context.l10n.settingsPageSectionsSwitchRow6,
                    context.l10n.settingsPageSectionsSwitchRow17,
                    app.updateCheckEnabled,
                    app.setUpdateCheckEnabled,
                  ),
                  _row(
                    icon: Icons.refresh_outlined,
                    title: context.l10n.settingsPageSectionsTitle5,
                    sub: context.l10n.settingsPageSectionsSub2,
                    onTap: () => UpdateService.checkManually(context, app),
                  ),
                  _row(
                    icon: null,
                    title: context.l10n.settingsPageSectionsTitle,
                    sub: null,
                    trailing: Text(
                      'Kikoeta ${UpdateService.currentVersion}',
                      style: TextStyle(fontSize: 12),
                    ),
                    onTap: _onVersionTap,
                  ),
                  _row(
                    icon: null,
                    title: context.l10n.settingsPageSectionsTitle2,
                    sub: null,
                    trailing: const Text(
                      'https://github.com/chenflxs/kikoeta',
                      style: TextStyle(fontSize: 12),
                    ),
                    onTap: _openRepo,
                    showDivider: false,
                  ),
                ]),
              ),
              _section(
                'playback_shortcuts',
                context.l10n.playbackShortcuts,
                _group([
                  _playbackShortcutRow(
                    icon: Icons.play_circle_outline,
                    title: context.l10n.settingsPageSectionsTitle14,
                    action: 'toggle',
                    keyId: app.playbackToggleShortcutKey,
                    onChanged: app.setPlaybackToggleShortcutKey,
                  ),
                  _playbackShortcutRow(
                    icon: Icons.skip_previous_outlined,
                    title: context.l10n.settingsPageSectionsTitle9,
                    action: 'previous',
                    keyId: app.playbackPreviousShortcutKey,
                    onChanged: app.setPlaybackPreviousShortcutKey,
                  ),
                  _playbackShortcutRow(
                    icon: Icons.skip_next_outlined,
                    title: context.l10n.settingsPageSectionsTitle11,
                    action: 'next',
                    keyId: app.playbackNextShortcutKey,
                    onChanged: app.setPlaybackNextShortcutKey,
                  ),
                  _playbackShortcutRow(
                    icon: Icons.fast_rewind,
                    title: context.l10n.settingsPageSectionsTitle6,
                    action: 'seek_backward',
                    keyId: app.playbackSeekBackwardShortcutKey,
                    onChanged: app.setPlaybackSeekBackwardShortcutKey,
                  ),
                  _playbackShortcutRow(
                    icon: Icons.fast_forward,
                    title: context.l10n.settingsPageSectionsTitle7,
                    action: 'seek_forward',
                    keyId: app.playbackSeekForwardShortcutKey,
                    onChanged: app.setPlaybackSeekForwardShortcutKey,
                  ),
                  if (isWindows)
                    _row(
                      icon: Icons.subtitles_outlined,
                      title: context.l10n.desktopLyrics,
                      sub: context.l10n.desktopLyricsShortcutScope,
                      trailing: _shortcutTrailing(
                        _desktopLyricsShortcutLabel(app.desktopLyricsShortcut),
                      ),
                      onTap: _editDesktopLyricsShortcut,
                    ),
                  _row(
                    icon: Icons.restart_alt_outlined,
                    title: context.l10n.settingsPageSectionsTitle13,
                    sub: isWindows
                        ? '${context.l10n.settingsPageSectionsSub9} / '
                              '${_desktopLyricsShortcutLabel(DesktopLyricsShortcut.defaultValue)}'
                        : context.l10n.settingsPageSectionsSub9,
                    trailing: Icon(Icons.refresh, size: 18, color: p.dim),
                    onTap: _resetShortcutKeys,
                    showDivider: false,
                  ),
                ]),
                rootVisible: false,
                rootEntry: false,
              ),
            ];
            // Keep the detailed settings pages as a single readable column.
            // The root page follows the same wide two-column treatment as the
            // dictation translation page, while retaining the connected
            // navigation-row group in the right column.
            final isWideRoot =
                _sectionKey == null && constraints.maxWidth >= 900;
            final content = isWideRoot
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [sections[0], sections[8], sections[10]],
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: sections.sublist(1, 8),
                        ),
                      ),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: sections,
                  );
            return SmoothSingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                16,
                _sectionKey == null ? 4 : 8,
                16,
                40,
              ),
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1120),
                  child: content,
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  String _sectionTitle(String key) => switch (key) {
    'translation' => context.l10n.languageAndTranslation,
    'lyrics_desktop' => context.l10n.settingsPageSectionsSection6,
    'playback' => context.l10n.play,
    'playback_shortcuts' => context.l10n.playbackShortcuts,
    'tracks' => context.l10n.settingsPageSectionsSection,
    'privacy' => context.l10n.settingsPageSectionTitleText,
    'other' => context.l10n.settingsPageSectionsSection2,
    _ => key,
  };

  Widget _section(
    String key,
    String title,
    Widget content, {
    bool rootVisible = true,
    bool rootEntry = true,
    BorderRadius? rootCardRadius,
    EdgeInsets? rootCardMargin,
    bool bottomDivider = true,
  }) {
    if (_sectionKey != null) {
      return _sectionKey == key
          ? Padding(padding: const EdgeInsets.only(bottom: 10), child: content)
          : const SizedBox.shrink();
    }
    if (rootVisible) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [_sec(title), content],
      );
    }
    if (!rootEntry) return const SizedBox.shrink();
    final hasTopRadius =
        rootCardRadius != null &&
        (rootCardRadius.topLeft.x > 0 || rootCardRadius.topRight.x > 0);
    final hasBottomRadius =
        rootCardRadius != null &&
        (rootCardRadius.bottomLeft.x > 0 || rootCardRadius.bottomRight.x > 0);
    final row = _row(
      icon: _sectionIcon(key),
      title: title,
      sub: context.l10n.settingsPageRowSub,
      trailing: Icon(Icons.chevron_right, size: 20, color: p.dim),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => SettingsPage(app: app, sectionKey: key),
        ),
      ),
      // 有圆角的卡片由它自己的边框负责上/下那条分隔线：
      // _row 再画一条会差 1px，两条线叠成 2px 的粗线
      showDivider: bottomDivider && !hasBottomRadius && !hasTopRadius,
    );
    if (rootCardRadius == null) return row;
    return Container(
      margin: rootCardMargin,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: p.surface,
        // 有圆角时必须用「均匀」边框：Flutter 的非均匀 Border（只画部分边）会忽略
        // borderRadius，release 下按直角把边画到圆角之外（圆角处多出一小段方角，
        // 就是鼠标划过时看到的那块异常阴影），debug 下更是直接断言失败。
        // 均匀边框沿圆角路径绘制，圆角才正确。
        border: hasTopRadius || hasBottomRadius
            ? Border.all(color: p.line)
            : Border(
                left: BorderSide(color: p.line),
                right: BorderSide(color: p.line),
              ),
        borderRadius: rootCardRadius,
      ),
      // 同 _group：让卡片自带墨水层，悬停高亮才受这张卡的圆角裁剪
      child: Material(type: MaterialType.transparency, child: row),
    );
  }

  IconData _sectionIcon(String key) => switch (key) {
    'translation' => Icons.translate_outlined,
    'lyrics_desktop' => Icons.lyrics_outlined,
    'playback' => Icons.play_arrow_outlined,
    'tracks' => Icons.audiotrack_outlined,
    'privacy' => Icons.privacy_tip_outlined,
    'other' => Icons.tune_outlined,
    _ => Icons.settings_outlined,
  };

  Widget _sec(String t) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
    child: Text(
      t,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        letterSpacing: .5,
        color: p.muted,
      ),
    ),
  );

  Widget _group(List<Widget> children) => Container(
    width: double.infinity,
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: p.surface,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: p.line),
    ),
    // 卡片内的悬停高亮 / 水波纹由最近的 Material 绘制。卡片自带一层透明 Material，
    // 墨水才会被这张卡自己的圆角裁掉；否则会画到页面级 Material 上（在卡片裁剪之外），
    // 鼠标划过时圆角缺口处就会漏出一块方形灰影。
    child: Material(
      type: MaterialType.transparency,
      child: Column(children: children),
    ),
  );

  Widget _row({
    IconData? icon,
    Color? iconColor,
    required String title,
    Widget? titleWidget,
    String? sub,
    Widget? trailing,
    VoidCallback? onTap,
    bool showDivider = true,
  }) {
    const titleStyle = TextStyle(fontSize: 13, fontWeight: FontWeight.w600);
    final content = Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      decoration: showDivider
          ? BoxDecoration(
              border: Border(bottom: BorderSide(color: p.line)),
            )
          : null,
      child: Row(
        children: [
          if (icon != null) ...[
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: p.surface2,
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(icon, size: 17, color: iconColor ?? p.accent),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (titleWidget == null)
                  Text(title, style: titleStyle)
                else
                  DefaultTextStyle.merge(style: titleStyle, child: titleWidget),
                if (sub != null) ...[
                  const SizedBox(height: 2),
                  Text(sub, style: TextStyle(fontSize: 11, color: p.dim)),
                ],
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
    if (onTap == null) return content;
    return InkWell(onTap: onTap, child: content);
  }

  Widget _switchRow(
    IconData icon,
    String title,
    String? sub,
    bool value,
    ValueChanged<bool>? onChanged, {
    bool showDivider = true,
  }) {
    return _row(
      icon: icon,
      title: title,
      sub: sub,
      showDivider: showDivider,
      trailing: Switch(
        value: value,
        onChanged: onChanged,
        activeTrackColor: p.accent,
      ),
    );
  }

  Widget _miniBtn(String label, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: p.surface2,
          border: Border.all(color: p.line),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(label, style: TextStyle(fontSize: 11.5, color: p.muted)),
      ),
    );
  }

  PopupMenuItem<String> _menuHead(BuildContext ctx, String title) {
    return PopupMenuItem<String>(
      enabled: false,
      height: 30,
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

  Widget _selectPill(
    String label,
    List<PopupMenuEntry<String>> Function(BuildContext) items,
    ValueChanged<String> onSelected,
  ) {
    return AppPopupMenuButton<String>(
      onSelected: onSelected,
      // _selectPill 的 child 是胶囊形（999），悬停高亮同样要跟着圆角走
      borderRadius: BorderRadius.circular(999),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      color: p.surface,
      itemBuilder: items,
      childBuilder: (_, isOpen) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: p.surface2,
          border: Border.all(color: p.line),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label, style: TextStyle(fontSize: 12, color: p.muted)),
            const SizedBox(width: 5),
            DropdownChevron(
              isOpen: isOpen,
              icon: Icons.keyboard_arrow_down,
              size: 14,
              color: p.dim,
            ),
          ],
        ),
      ),
    );
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          duration: const Duration(milliseconds: 1600),
        ),
      );
  }
}
