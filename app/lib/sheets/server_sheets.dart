import 'package:flutter/material.dart';

import '../data.dart';
import '../l10n/strings.dart';
import '../pages/dlsite_login_page.dart';
import '../services/api_service.dart';
import '../ui/primitives/form_sheet.dart';
import '../ui/primitives/pill.dart';
import '../ui/theme/app_theme.dart';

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
          ElevatedButton(
            onPressed: () async {
              final alias = aliasCtrl.text.trim();
              final url = urlCtrl.text.trim().replaceFirst(RegExp(r'/+$'), '');
              final user = userCtrl.text.trim();
              final pass = passCtrl.text;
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
                CustomSite(alias: alias, url: url, user: user, pass: pass),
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
