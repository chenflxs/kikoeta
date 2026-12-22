part of '../dictation_translation_page.dart';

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
