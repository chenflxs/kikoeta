import 'dart:async';

import 'package:flutter/material.dart';

import 'data.dart';
import 'pages/dlsite_login_page.dart';
import 'services/api_service.dart';
import 'services/audio_effects.dart';
import 'services/kikoeru_lyrics_writeback.dart';
import 'widgets/kikoeru_writeback_settings.dart';
import 'widgets/form_sheet.dart';
import 'services/player_service.dart';
import 'services/sleep_timer.dart';
import 'theme.dart';
import 'widgets.dart';
import 'l10n/strings.dart';

Palette _p(BuildContext c) => Theme.of(c).brightness == Brightness.dark
    ? AppColors.dark
    : AppColors.light;

// ---------------- 服务器 ----------------
enum _ServerSource { one, custom, dlsite }

enum _ServerSheetResult { openDlsiteLogin }

Future<void> showServerSheet(BuildContext context, AppState app) async {
  final result = await showModalBottomSheet<_ServerSheetResult>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _ServerSheet(app: app),
  );
  if (result == _ServerSheetResult.openDlsiteLogin && context.mounted) {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => DlsiteLoginPage(app: app)));
  }
}

class _ServerSheet extends StatefulWidget {
  final AppState app;
  const _ServerSheet({required this.app});

  @override
  State<_ServerSheet> createState() => _ServerSheetState();
}

class _ServerSheetState extends State<_ServerSheet> {
  late _ServerSource _source;
  late int _idx;
  bool _applying = false;

  AppState get app => widget.app;
  Palette get p => Theme.of(context).brightness == Brightness.dark
      ? AppColors.dark
      : AppColors.light;

  @override
  void initState() {
    super.initState();
    _source = app.isDlsite
        ? _ServerSource.dlsite
        : app.customServer
        ? _ServerSource.custom
        : _ServerSource.one;
    _idx = app.customServerIdx;
  }

  void _showLoginError(Object error) {
    final raw = error.toString().replaceFirst('Exception: ', '').trim();
    final message = raw.isEmpty ? context.l10n.loginPageLoginToast2 : raw;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(context.l10n.loginPageLoginToast3(message))),
      );
  }

  Future<void> _applyServer() async {
    if (_applying) return;
    final source = _source;
    final idx = _idx;
    if (source == _ServerSource.custom && app.customSites.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.sheetsBuildText5)));
      return;
    }
    final route = ModalRoute.of(context);
    setState(() => _applying = true);
    try {
      if (source == _ServerSource.dlsite) {
        if (!app.applyDlsiteServer()) {
          if (mounted && route?.isCurrent == true) {
            Navigator.pop(context, _ServerSheetResult.openDlsiteLogin);
          }
          return;
        }
        if (mounted && route?.isCurrent == true) Navigator.pop(context);
        return;
      }

      final needsOneLogin =
          source == _ServerSource.one && !app.hasOneCredentials;
      if (needsOneLogin) {
        final saved = await showOneConfigSheet(context, app, validate: true);
        if (!mounted || route?.isCurrent != true || saved != true) {
          return;
        }
      }

      if (source == _ServerSource.one &&
          !needsOneLogin &&
          ApiService.tokenFor(app, 'https://api.asmr.one')?.isNotEmpty !=
              true) {
        try {
          await ApiService.login(
            app,
            'https://api.asmr.one',
            app.asmrUser,
            app.asmrPass,
          );
        } catch (error) {
          if (mounted && route?.isCurrent == true) _showLoginError(error);
          return;
        }
      } else if (source == _ServerSource.custom &&
          idx >= 0 &&
          idx < app.customSites.length) {
        final site = app.customSites[idx];
        if (site.user.isNotEmpty && site.pass.isNotEmpty) {
          try {
            await ApiService.login(app, site.url, site.user, site.pass);
          } catch (error) {
            if (mounted && route?.isCurrent == true) _showLoginError(error);
            return;
          }
        }
      }
      if (!mounted || route?.isCurrent != true) return;
      app.applyServer(source == _ServerSource.custom, idx);
      Navigator.pop(context);
    } finally {
      if (mounted && route?.isCurrent == true) {
        setState(() => _applying = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) =>
      AbsorbPointer(absorbing: _applying, child: _buildContent(context));

  Widget _buildContent(BuildContext context) {
    return formSheet(
      context: context,
      title: context.l10n.sheetsBuildTitle,
      sub: context.l10n.sheetsBuildSub,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            Pill(
              label: 'asmr.one',
              selected: _source == _ServerSource.one,
              onTap: () => setState(() => _source = _ServerSource.one),
            ),
            Pill(
              label: context.l10n.sheetsBuildLabel(
                (app.customSites.length).toString(),
              ),
              selected: _source == _ServerSource.custom,
              onTap: () => setState(() => _source = _ServerSource.custom),
            ),
            Pill(
              label: 'DLsite Play',
              selected: _source == _ServerSource.dlsite,
              onTap: () => setState(() => _source = _ServerSource.dlsite),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_source == _ServerSource.custom) ...[
          Text(
            context.l10n.sheetsBuildText4,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: p.dim,
            ),
          ),
          const SizedBox(height: 8),
          if (app.customSites.isEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  context.l10n.sheetsBuildText3,
                  style: TextStyle(fontSize: 12, color: p.dim),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () async {
                    await showSiteSheet(context, app);
                    if (mounted) setState(() {});
                  },
                  icon: const Icon(Icons.add, size: 17),
                  label: Text(
                    context.l10n.settingsPageSectionsText9,
                    style: TextStyle(fontSize: 13),
                  ),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: p.accent,
                    side: BorderSide(color: p.accent.withValues(alpha: .5)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(11),
                    ),
                  ),
                ),
              ],
            )
          else
            ...app.customSites.asMap().entries.map((e) {
              final s = e.value;
              final i = e.key;
              final on = i == _idx;
              return GestureDetector(
                onTap: () => setState(() => _idx = i),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 11,
                  ),
                  decoration: BoxDecoration(
                    color: on ? p.accent.withValues(alpha: .08) : p.surface2,
                    border: Border.all(color: on ? p.accent : p.line),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        on
                            ? Icons.radio_button_checked
                            : Icons.radio_button_off,
                        size: 18,
                        color: on ? p.accent : p.dim,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.alias,
                              style: TextStyle(
                                fontSize: 13,
                                color: p.text,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              s.url,
                              style: TextStyle(fontSize: 11, color: p.dim),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }),
          OutlinedButton(
            onPressed: () {
              Navigator.pop(context);
              Navigator.of(context).pushNamed('/settings');
            },
            style: OutlinedButton.styleFrom(
              foregroundColor: p.muted,
              side: BorderSide(color: p.line),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: Text(
              context.l10n.sheetsBuildText2,
              style: TextStyle(fontSize: 13),
            ),
          ),
          const SizedBox(height: 6),
        ],
        ElevatedButton(
          onPressed: _applying ? null : _applyServer,
          style: ElevatedButton.styleFrom(
            backgroundColor: p.accent,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            padding: const EdgeInsets.symmetric(vertical: 12),
          ),
          child: Text(
            context.l10n.sheetsBuildText,
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

// ---------------- 自建站点编辑 ----------------
Future<void> showSiteSheet(
  BuildContext context,
  AppState app, {
  int? editIndex,
}) {
  final p = _p(context);
  final isEdit = editIndex != null;
  final aliasCtrl = TextEditingController(
    text: isEdit ? app.customSites[editIndex].alias : '',
  );
  final urlCtrl = TextEditingController(
    text: isEdit ? app.customSites[editIndex].url : '',
  );
  final userCtrl = TextEditingController(
    text: isEdit ? app.customSites[editIndex].user : '',
  );
  final passCtrl = TextEditingController(
    text: isEdit ? app.customSites[editIndex].pass : '',
  );
  final savedUrl = urlCtrl.text.trim().replaceFirst(RegExp(r'/+$'), '');
  final savedKey = isEdit ? app.customSites[editIndex].lyricsWritebackKey : '';
  final writebackKeyCtrl = TextEditingController(text: savedKey);
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
      child: formSheet(
        context: ctx,
        title: isEdit
            ? context.l10n.sheetsShowSiteSheetTitle
            : context.l10n.settingsPageSectionsText9,
        sub: context.l10n.loginPageBuildSiteConfigText5,
        children: [
          sheetField(
            ctx,
            context.l10n.sheetsShowSiteSheetField,
            aliasCtrl,
            hint: context.l10n.sheetsShowSiteSheetHint,
          ),
          sheetField(
            ctx,
            context.l10n.sheetsShowSiteSheetField2,
            urlCtrl,
            hint: 'http://192.168.1.100:3000',
            onChanged: (value) {
              if (writebackKeyCtrl.text == savedKey &&
                  value.trim().replaceFirst(RegExp(r'/+$'), '') != savedUrl) {
                writebackKeyCtrl.clear();
              }
            },
          ),
          sheetField(
            ctx,
            context.l10n.account,
            userCtrl,
            hint: context.l10n.loginPageBuildSiteConfigHint2,
          ),
          sheetField(
            ctx,
            context.l10n.password,
            passCtrl,
            hint: context.l10n.loginPageBuildSiteConfigHint,
            obscure: true,
          ),
          KikoeruWritebackSettings(
            app: app,
            url: urlCtrl,
            user: userCtrl,
            password: passCtrl,
            writebackKey: writebackKeyCtrl,
            keyField: (fieldContext) => sheetField(
              fieldContext,
              context.l10n.sheetsLyricsWritebackKey,
              writebackKeyCtrl,
              hint: context.l10n.sheetsLyricsWritebackKeyHint,
              obscure: true,
            ),
          ),
          ElevatedButton(
            onPressed: () async {
              final alias = aliasCtrl.text.trim();
              final url = urlCtrl.text.trim().replaceFirst(RegExp(r'/+$'), '');
              final user = userCtrl.text.trim();
              final pass = passCtrl.text;
              final writebackKey = writebackKeyCtrl.text;
              if (alias.isEmpty ||
                  url.isEmpty ||
                  user.isEmpty != pass.isEmpty) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  SnackBar(
                    content: Text(context.l10n.loginPageSaveNewSiteToast),
                  ),
                );
                return;
              }
              if (writebackKey.isNotEmpty &&
                  !KikoeruLyricsWriteback.isValidKey(writebackKey)) {
                ScaffoldMessenger.of(ctx).showSnackBar(
                  SnackBar(
                    content: Text(context.l10n.sheetsLyricsWritebackKeyHint),
                  ),
                );
                return;
              }
              final isCurrentActiveSite =
                  isEdit &&
                  app.customServer &&
                  editIndex == app.customServerIdx;
              if (isCurrentActiveSite && user.isNotEmpty && pass.isNotEmpty) {
                try {
                  await ApiService.login(app, url, user, pass);
                } catch (_) {}
              }
              if (!ctx.mounted) return;
              app.saveSite(
                CustomSite(
                  alias: alias,
                  url: url,
                  user: user,
                  pass: pass,
                  lyricsWritebackKey: writebackKey,
                ),
                index: editIndex,
              );
              Navigator.pop(ctx);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: p.accent,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              padding: const EdgeInsets.symmetric(vertical: 12),
            ),
            child: Text(
              context.l10n.save,
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    ),
  );
}

// ---------------- ASMR.ONE 账号 ----------------
Future<bool?> showOneConfigSheet(
  BuildContext context,
  AppState app, {
  bool validate = false,
}) {
  final p = _p(context);
  final userCtrl = TextEditingController(text: app.asmrUser);
  final passCtrl = TextEditingController(text: app.asmrPass);
  var saving = false;
  String? error;
  return showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: formSheet(
          context: ctx,
          title: context.l10n.sheetsShowOneConfigSheetTitle,
          children: [
            sheetField(
              ctx,
              context.l10n.account,
              userCtrl,
              hint: context.l10n.sheetsShowOneConfigSheetHint,
            ),
            sheetField(
              ctx,
              context.l10n.password,
              passCtrl,
              hint: context.l10n.password,
              obscure: true,
            ),
            if (error != null)
              Text(error!, style: TextStyle(fontSize: 12, color: p.red)),
            ElevatedButton(
              onPressed: saving
                  ? null
                  : () async {
                      final user = userCtrl.text.trim();
                      final pass = passCtrl.text;
                      if (validate) {
                        final l10n = ctx.l10n;
                        if (user.isEmpty || pass.isEmpty) {
                          setSheetState(() => error = l10n.loginPageLoginToast);
                          return;
                        }
                        setSheetState(() {
                          saving = true;
                          error = null;
                        });
                        try {
                          await ApiService.login(
                            app,
                            'https://api.asmr.one',
                            user,
                            pass,
                          );
                        } catch (_) {
                          if (ctx.mounted) {
                            setSheetState(() {
                              saving = false;
                              error = l10n.loginPageLoginToast2;
                            });
                          }
                          return;
                        }
                      }
                      if (!ctx.mounted ||
                          ModalRoute.of(ctx)?.isCurrent != true) {
                        return;
                      }
                      app.saveAsmr(user, pass);
                      Navigator.pop(ctx, true);
                    },
              style: formSheetActionStyle(p),
              child: Text(
                context.l10n.save,
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

// ---------------- 均衡器 ----------------
Future<void> showEqSheet(BuildContext context, AppState app) {
  final p = _p(context);
  const hz = ['31', '62', '125', '250', '500', '1k', '2k', '4k', '8k', '16k'];
  final presets = {
    context.l10n.sheetsPresetsPresets3: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    context.l10n.sheetsPresetsPresets4: [1, 2, 4, 5, 4, 2, 0, -1, 2, 3],
    context.l10n.sheetsPresetsPresets5: [4, 3, 1, 2, 3, 1, 0, 2, 3, 5],
    context.l10n.sheetsPresetsPresets2: [7, 6, 4, 2, 1, 0, 0, 0, 0, 0],
    context.l10n.sheetsPresetsPresets: [-1, 0, 1, 3, 5, 4, 2, 0, -1, -2],
  };
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) => formSheet(
        context: ctx,
        title: context.l10n.equalizer,
        sub: context.l10n.sheetsShowEqSheetSub,
        children: [
          Row(
            children: [
              Icon(Icons.graphic_eq, size: 17, color: p.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.l10n.sheetsShowEqSheetText3,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
              Switch(
                value: app.eqOn,
                activeTrackColor: p.accent,
                onChanged: (v) {
                  app.setEqOn(v);
                  AppPlayer.instance.applyEqualizer(
                    enabled: app.eqOn,
                    gains: app.eqGains,
                  );
                  setSheet(() {});
                },
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: presets.entries.map((e) {
              return ActionChip(
                label: Text(e.key, style: const TextStyle(fontSize: 12)),
                onPressed: () {
                  app.setEqGains(
                    List.generate(10, (i) => e.value[i].toDouble()),
                  );
                  AppPlayer.instance.applyEqualizer(
                    enabled: app.eqOn,
                    gains: app.eqGains,
                  );
                  setSheet(() {});
                },
                backgroundColor: p.surface2,
                side: BorderSide(color: p.line),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(999),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 190,
            child: Row(
              children: List.generate(10, (i) {
                return Expanded(
                  child: Column(
                    children: [
                      Text(
                        '${app.eqGains[i] > 0 ? '+' : ''}${app.eqGains[i].toStringAsFixed(1)}',
                        style: TextStyle(fontSize: 9.5, color: p.muted),
                      ),
                      Expanded(
                        child: RotatedBox(
                          quarterTurns: 3,
                          child: Slider(
                            value: app.eqGains[i],
                            min: -12,
                            max: 12,
                            divisions: 48,
                            activeColor: p.accent,
                            inactiveColor: p.surface3,
                            onChanged: (v) {
                              app.eqGains[i] = v;
                              app.notify();
                              AppPlayer.instance.applyEqualizer(
                                enabled: app.eqOn,
                                gains: app.eqGains,
                              );
                              setSheet(() {});
                            },
                            onChangeEnd: (_) => app.setEqGains(app.eqGains),
                          ),
                        ),
                      ),
                      Text(
                        hz[i],
                        style: TextStyle(fontSize: 9.5, color: p.dim),
                      ),
                    ],
                  ),
                );
              }),
            ),
          ),
          Row(
            children: [
              Text(
                '31Hz — 16kHz',
                style: TextStyle(fontSize: 11, color: p.dim),
              ),
              const Spacer(),
              Text(
                app.eqOn
                    ? context.l10n.sheetsShowEqSheetText2
                    : context.l10n.sheetsShowEqSheetText,
                style: TextStyle(
                  fontSize: 11,
                  color: app.eqOn ? p.green : p.dim,
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

// ---------------- 倍速 / 声道 ----------------
Future<void> showPlaybackSpeedSheet(BuildContext context, AppState app) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => ListenableBuilder(
      listenable: app,
      builder: (ctx, _) => formSheet(
        context: ctx,
        title: ctx.l10n.playbackSpeed,
        sub: ctx.l10n.playbackSpeedDescription,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final rate in playbackRatePresets)
                Pill(
                  label:
                      '${rate == rate.roundToDouble() ? rate.toInt() : rate}×',
                  selected: app.playbackRate == rate,
                  onTap: () => app.setPlaybackRate(rate),
                ),
            ],
          ),
        ],
      ),
    ),
  );
}

Future<void> showAudioToolsSheet(
  BuildContext context,
  AppState app, {
  int? loopStartMs,
  int? loopEndMs,
  int? Function(String point)? onSetLoop,
  VoidCallback? onStartLoop,
  VoidCallback? onClearLoop,
}) {
  var start = loopStartMs;
  var end = loopEndMs;
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) {
        final p = _p(ctx);
        final a = start;
        final b = end;
        final hasPoints = a != null && b != null;
        final invalidRange = hasPoints && b <= a;
        return formSheet(
          context: ctx,
          title: ctx.l10n.audioTools,
          sub: ctx.l10n.audioToolsSub,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final mode in AudioChannelMode.values)
                  Pill(
                    label: switch (mode) {
                      AudioChannelMode.stereo => ctx.l10n.audioChannelsOriginal,
                      AudioChannelMode.swap => ctx.l10n.audioChannelsSwap,
                      AudioChannelMode.mono => ctx.l10n.audioChannelsMerge,
                    },
                    selected: app.audioChannelMode == mode,
                    onTap: () {
                      app.setAudioChannelMode(mode);
                      setSheet(() {});
                    },
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Icon(Icons.shield_outlined, size: 17, color: p.accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        ctx.l10n.playerLimiterLabel,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        ctx.l10n.playerLimiterHint,
                        style: TextStyle(fontSize: 11, color: p.dim),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: app.limiterOn,
                  activeTrackColor: p.accent,
                  onChanged: (v) {
                    app.setLimiterOn(v);
                    unawaited(AppPlayer.instance.setVolumeMax(app.volumeMax));
                    unawaited(AppPlayer.instance.player.setVolume(app.volume));
                    setSheet(() {});
                  },
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Icon(Icons.repeat, size: 17, color: p.accent),
                const SizedBox(width: 8),
                Text(
                  ctx.l10n.playerLoopLabel,
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                const Spacer(),
                Text(
                  '${a == null ? '--:--' : _fmtMs(a)} – '
                  '${b == null ? '--:--' : _fmtMs(b)}',
                  style: TextStyle(fontSize: 12, color: p.dim),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                Pill(
                  label: ctx.l10n.playerLoopStart,
                  selected: false,
                  onTap: () {
                    final value = onSetLoop?.call('a');
                    if (value != null) start = value;
                    setSheet(() {});
                  },
                ),
                Pill(
                  label: ctx.l10n.playerLoopEnd,
                  selected: false,
                  onTap: () {
                    final value = onSetLoop?.call('b');
                    if (value != null) end = value;
                    setSheet(() {});
                  },
                ),
                Pill(
                  label: ctx.l10n.playerLoopClear,
                  selected: false,
                  onTap: () {
                    onClearLoop?.call();
                    start = null;
                    end = null;
                    setSheet(() {});
                  },
                ),
              ],
            ),
            if (invalidRange) ...[
              const SizedBox(height: 8),
              Text(
                ctx.l10n.playerLoopInvalid,
                style: TextStyle(color: Theme.of(ctx).colorScheme.error),
              ),
            ],
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: hasPoints && !invalidRange ? onStartLoop : null,
                style: formSheetActionStyle(p),
                icon: const Icon(Icons.play_arrow, size: 18),
                label: Text(ctx.l10n.playerLoopStartPlayback),
              ),
            ),
          ],
        );
      },
    ),
  );
}

String _fmtMs(int ms) {
  final seconds = ms ~/ 1000;
  return '${(seconds ~/ 60).toString().padLeft(2, '0')}:'
      '${(seconds % 60).toString().padLeft(2, '0')}';
}

// ---------------- 定时关闭 ----------------
Future<void> showSleepSheet(BuildContext context, AppState app) {
  final p = _p(context);
  final minCtrl = TextEditingController();
  Timer? refreshTimer;
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) {
        refreshTimer ??= Timer.periodic(
          const Duration(seconds: 1),
          (_) => setSheet(() {}),
        );
        final remain = app.sleepEndAt?.difference(DateTime.now()).inSeconds;
        return formSheet(
          context: ctx,
          title: context.l10n.sleepTimer,
          sub: context.l10n.sheetsShowSleepSheetSub,
          children: [
            if (app.sleepEndAt != null || app.sleepPlayEndArmed) ...[
              Container(
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(
                  color: p.surface2,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: p.accent),
                ),
                child: Column(
                  children: [
                    if (app.sleepEndAt != null && remain != null) ...[
                      Text(
                        '${remain ~/ 60}:${(remain % 60).toString().padLeft(2, '0')}',
                        style: TextStyle(
                          fontSize: 30,
                          fontWeight: FontWeight.w800,
                          color: p.accent,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        context.l10n.sheetsShowSleepSheetText4,
                        style: TextStyle(fontSize: 11, color: p.dim),
                      ),
                    ] else ...[
                      Text(
                        context.l10n.playbackComplete,
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: p.accent,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        context.l10n.sheetsShowSleepSheetText3,
                        style: TextStyle(fontSize: 11, color: p.dim),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            Wrap(
              spacing: 8,
              children: [
                Pill(
                  label: context.l10n.sheetsShowSleepSheetLabel3,
                  selected: app.sleepMode == 'after',
                  onTap: () {
                    app.setSleepMode('after');
                    setSheet(() {});
                  },
                ),
                Pill(
                  label: context.l10n.sheetsShowSleepSheetLabel,
                  selected: app.sleepMode == 'at',
                  onTap: () {
                    app.setSleepMode('at');
                    setSheet(() {});
                  },
                ),
                Pill(
                  label: context.l10n.playbackComplete,
                  selected: app.sleepMode == 'end',
                  onTap: () {
                    app.setSleepMode('end');
                    setSheet(() {});
                  },
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (app.sleepMode == 'after') ...[
              Wrap(
                spacing: 8,
                children: [10, 15, 30, 60].map((m) {
                  return Pill(
                    label: context.l10n.sheetsShowSleepSheetLabel2(
                      (m).toString(),
                    ),
                    selected: app.sleepMin == m,
                    onTap: () {
                      app.sleepMin = m;
                      app.notify();
                      setSheet(() {});
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: minCtrl,
                      keyboardType: TextInputType.number,
                      style: TextStyle(fontSize: 13, color: p.text),
                      decoration: InputDecoration(
                        hintText: context.l10n.sheetsShowSleepSheetHintText,
                        hintStyle: TextStyle(fontSize: 12, color: p.dim),
                        isDense: true,
                        filled: true,
                        fillColor: p.surface2,
                        suffixText: context.l10n.sheetsShowSleepSheetSuffixText,
                        suffixStyle: TextStyle(fontSize: 12, color: p.dim),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(color: p.line),
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                      ),
                      onSubmitted: (_) {
                        final v = int.tryParse(minCtrl.text.trim());
                        if (v == null || v <= 0) return;
                        app.sleepMin = v.clamp(1, 1440);
                        app.notify();
                        setSheet(() {});
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: () {
                      final v = int.tryParse(minCtrl.text.trim());
                      if (v == null || v <= 0) return;
                      app.sleepMin = v.clamp(1, 1440);
                      app.notify();
                      setSheet(() {});
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: p.accent,
                      side: BorderSide(color: p.line),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: Text(
                      context.l10n.confirm,
                      style: TextStyle(fontSize: 12.5),
                    ),
                  ),
                ],
              ),
            ] else if (app.sleepMode == 'at')
              _timePicker(ctx, app, setSheet)
            else ...[
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Text(
                  context.l10n.sheetsShowSleepSheetText5,
                  style: TextStyle(fontSize: 12.5, color: p.dim),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Text(
              context.l10n.sleepFadeLabel,
              style: TextStyle(fontSize: 12, color: p.muted),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              children: [0, 15, 30, 60]
                  .map(
                    (seconds) => Pill(
                      label: seconds == 0
                          ? context.l10n.sleepFadeOff
                          : '${seconds}s',
                      selected: app.sleepFadeSeconds == seconds,
                      onTap: () {
                        app.setSleepFadeSeconds(seconds);
                        setSheet(() {});
                      },
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () {
                if (app.sleepMode == 'end') {
                  app.armPlayEnd();
                  Navigator.pop(ctx);
                  return;
                }
                final typed = int.tryParse(minCtrl.text.trim());
                if (typed != null && typed > 0) {
                  app.sleepMin = typed.clamp(1, 1440);
                }
                final now = DateTime.now();
                DateTime end;
                if (app.sleepMode == 'after') {
                  end = now.add(Duration(minutes: app.sleepMin));
                } else {
                  final t =
                      app.sleepTime ?? const TimeOfDay(hour: 23, minute: 59);
                  end = DateTime(
                    now.year,
                    now.month,
                    now.day,
                    t.hour,
                    t.minute,
                  );
                  if (!end.isAfter(now)) end = end.add(const Duration(days: 1));
                }
                app.armSleep(end);
                Navigator.pop(ctx);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: p.accent,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
              child: Text(
                context.l10n.sheetsShowSleepSheetText2,
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () {
                app.clearSleep();
                SleepTimer.resetFade(app);
                app.disarmPlayEnd();
                Navigator.pop(ctx);
              },
              style: OutlinedButton.styleFrom(
                foregroundColor: p.muted,
                side: BorderSide(color: p.line),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text(
                context.l10n.sheetsShowSleepSheetText,
                style: TextStyle(fontSize: 13),
              ),
            ),
          ],
        );
      },
    ),
  ).whenComplete(() {
    refreshTimer?.cancel();
    minCtrl.dispose();
  });
}

Widget _timePicker(BuildContext context, AppState app, StateSetter setSheet) {
  final p = _p(context);
  return Row(
    children: [
      Text(
        context.l10n.sheetsTimePickerText,
        style: TextStyle(fontSize: 12, color: p.muted),
      ),
      const SizedBox(width: 10),
      Expanded(
        child: OutlinedButton.icon(
          onPressed: () async {
            final t = await showTimePicker(
              context: context,
              initialTime:
                  app.sleepTime ?? const TimeOfDay(hour: 23, minute: 59),
            );
            if (t != null) {
              app.sleepTime = t;
              app.notify();
              setSheet(() {});
            }
          },
          icon: const Icon(Icons.schedule, size: 16),
          label: Text(
            (app.sleepTime ?? const TimeOfDay(hour: 23, minute: 59)).format(
              context,
            ),
            style: const TextStyle(fontSize: 13),
          ),
          style: OutlinedButton.styleFrom(
            foregroundColor: p.muted,
            side: BorderSide(color: p.line),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(11),
            ),
          ),
        ),
      ),
    ],
  );
}
