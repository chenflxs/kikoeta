part of '../settings_page.dart';

extension _SettingsTranslateSync on _SettingsPageState {
  String _translationTargetLabel(String code) => switch (code) {
    'ui' => context.l10n.followInterfaceLanguage,
    'zh-CN' => context.l10n.simplifiedChineseShort,
    'zh-TW' => context.l10n.traditionalChineseShort,
    'en' => context.l10n.englishLanguage,
    'ru' => context.l10n.translationTargetRussian,
    _ => code,
  };

  Future<void> _detectOpenAiModels() async {
    final l10n = context.l10n;
    final engine = app.engine;
    final config = Map.of(app.activeAiConfig);
    final base = config['base']!.trim().replaceFirst(RegExp(r'/+$'), '');
    if (base.isEmpty) {
      _toast(l10n.settingsPageDetectOpenAiModelsToast2);
      return;
    }
    _toast(l10n.settingsPageDetectOpenAiModelsToast);
    try {
      final body = await _fetchOpenAiModels(base, config['key']!.trim());
      final raw = jsonDecode(body) as Map<String, dynamic>;
      final models =
          ((raw['data'] as List?) ?? const [])
              .map((item) => (item as Map?)?['id']?.toString() ?? '')
              .where((id) => id.isNotEmpty)
              .toSet()
              .toList()
            ..sort();
      if (models.isEmpty) {
        throw FormatException(
          l10n.settingsPageDetectOpenAiModelsFormatException,
        );
      }
      if (!mounted ||
          engine != app.engine ||
          config['base'] != app.activeAiConfig['base'] ||
          config['key'] != app.activeAiConfig['key']) {
        return;
      }
      _activeAiModels
        ..clear()
        ..addAll(models);
      if (_aiModel.text.trim().isEmpty) {
        _aiModel.text = models.first;
        _saveAiModel(models.first);
      }
      _update(() {});
      _toast(
        l10n.settingsPageDetectOpenAiModelsToast4((models.length).toString()),
      );
    } catch (e) {
      if (mounted && engine == app.engine) {
        _toast(
          l10n.settingsPageDetectOpenAiModelsToast3(
            engine == 'index' ? 'Index-Translate' : e.toString(),
          ),
        );
      }
    }
  }

  Future<String> _fetchOpenAiModels(String base, String key) async {
    final uri = Uri.parse('$base/models');
    if (uri.host == 'index-translate.bilibili.com') {
      return apiTranslateIndexModels(baseUrl: base);
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final request = await client.getUrl(uri);
      if (key.isNotEmpty) {
        request.headers.set('Authorization', 'Bearer $key');
      }
      final response = await request.close();
      final body = await utf8.decodeStream(response);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      return body;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _exportLog() async {
    if (_exportingLog) return;
    final l10n = context.l10n;
    _update(() => _exportingLog = true);
    try {
      final bytes = AppLog.snapshot();
      final time = DateTime.now().toIso8601String().substring(0, 19);
      final path = await FilePicker.saveFile(
        fileName: 'kikoeta-${time.replaceAll(':', '-')}.log',
        type: FileType.custom,
        allowedExtensions: ['log'],
        bytes: bytes,
      );
      if (path != null && mounted) _toast(l10n.logExportDone);
    } catch (error, stack) {
      AppLog.recordError('log export', error, stack);
      if (mounted) _toast(l10n.dataOperationFailed);
    } finally {
      if (mounted) _update(() => _exportingLog = false);
    }
  }

  Widget _proxySettings() {
    final enabled = app.httpProxyEnabled;
    final hasAddress = _proxyCtrl.text.trim().isNotEmpty;
    final status = enabled
        ? hasAddress
              ? context.l10n.settingsPageStatusStatus4(
                  (_proxyCtrl.text.trim()).toString(),
                )
              : context.l10n.settingsPageStatusStatus2
        : hasAddress
        ? context.l10n.settingsPageStatusStatus
        : context.l10n.settingsPageStatusStatus3;

    return Column(
      children: [
        _switchRow(
          Icons.vpn_lock_outlined,
          context.l10n.settingsPageProxySettingsSwitchRow,
          status,
          enabled,
          app.setHttpProxyEnabled,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
          child: TextField(
            controller: _proxyCtrl,
            enabled: enabled,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.done,
            style: TextStyle(fontSize: 13, color: enabled ? p.text : p.dim),
            decoration: InputDecoration(
              labelText: context.l10n.loginPageShowProxyDialogLabelText,
              labelStyle: TextStyle(fontSize: 12, color: p.muted),
              hintText: context.l10n.loginPageShowProxyDialogHintText,
              hintStyle: TextStyle(fontSize: 12, color: p.dim),
              helperText: enabled
                  ? context.l10n.settingsPageProxySettingsHelperText
                  : context.l10n.settingsPageProxySettingsHelperText2,
              helperStyle: TextStyle(fontSize: 11, color: p.dim),
              isDense: true,
              filled: true,
              fillColor: enabled ? p.surface2 : p.bg2,
              prefixIcon: Icon(
                Icons.lan_outlined,
                size: 18,
                color: enabled ? p.accent : p.dim,
              ),
              suffixIcon: enabled && hasAddress
                  ? IconButton(
                      tooltip: context.l10n.settingsPageProxySettingsTooltip,
                      icon: Icon(Icons.close_rounded, size: 17, color: p.dim),
                      onPressed: () {
                        _proxyCtrl.clear();
                        app.setHttpProxyUrl('');
                      },
                    )
                  : null,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: p.line),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: p.border),
              ),
              disabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: p.line),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: p.accent, width: 1.5),
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 12,
              ),
            ),
            onChanged: app.setHttpProxyUrl,
          ),
        ),
      ],
    );
  }

  /// 切换安卓端下载作品外置存储（默认私有目录，开启时申请权限并写入 Documents/kikoeta）
  Future<void> _setAndroidExternalDownloads(bool enabled) async {
    if (_togglingExternalDownloads) return;
    if (!enabled) {
      app.setAndroidExternalDownloads(false);
      return;
    }
    final l10n = context.l10n;
    _update(() => _togglingExternalDownloads = true);
    try {
      var granted = await AndroidDownloadStorage.instance.hasPermission();
      if (!granted) {
        granted = await AndroidDownloadStorage.instance.requestPermission();
      }
      final writable =
          granted &&
          await AndroidDownloadStorage.instance.resolveExternalVoiceDir() !=
              null;
      if (!mounted) return;
      _update(() => _externalDownloadsPermitted = writable);
      if (!writable) {
        _toast(l10n.androidExternalDownloadsPermissionDenied);
        return;
      }
      app.setAndroidExternalDownloads(true);
    } finally {
      if (mounted) _update(() => _togglingExternalDownloads = false);
    }
  }

  void _selectEngine(String engine) {
    app.setEngine(engine);
    _aiBase.text = app.aiConfig['base']!;
    _aiModel.text = app.activeAiConfig['model']!;
    _aiKey.text = app.aiConfig['key']!;
    _update(() {});
  }

  void _saveAiModel(String model) {
    if (app.engine == 'index') {
      app.setIndexModel(model);
    } else {
      app.setAiConfig(_aiBase.text, model, _aiKey.text);
    }
  }

  Widget _engineDropdown() {
    final labels = {
      'google': 'Google',
      'microsoft': 'Microsoft',
      'deepl': 'DeepL',
      'index': 'Index-Translate',
      'openai': context.l10n.settingsPageLabelsLabels,
    };
    return _translationDropdown(
      label: labels[app.engine]!,
      icon: Icons.translate_outlined,
      tooltip: context.l10n.translationEngine,
      items: [
        _menuHead(context, context.l10n.translationEngine),
        ...labels.entries.map(
          (e) => PopupMenuItem(
            value: e.key,
            height: 42,
            child: MenuItem(label: e.value, selected: app.engine == e.key),
          ),
        ),
      ],
      onSelected: _selectEngine,
    );
  }

  Widget _translationTargetDropdown() {
    final labels = {
      'ui': context.l10n.followInterfaceLanguage,
      'zh-CN': context.l10n.translationTargetSimplifiedChinese,
      'zh-TW': context.l10n.translationTargetTraditionalChinese,
      'en': context.l10n.englishLanguage,
      'ru': context.l10n.translationTargetRussian,
    };
    final target = app.translationTarget;
    final isCustom = !labels.containsKey(target);
    final selectedLabel = switch (target) {
      'ui' => context.l10n.followInterfaceLanguageShort,
      'zh-CN' || 'zh-TW' || 'en' || 'ru' => target.toUpperCase(),
      _ => target,
    };
    return _translationDropdown(
      label: selectedLabel,
      icon: Icons.language_outlined,
      tooltip: context.l10n.translationTargetLanguage,
      items: [
        _menuHead(context, context.l10n.targetLanguage),
        ...labels.entries.map(
          (e) => PopupMenuItem(
            value: e.key,
            height: 42,
            child: MenuItem(label: e.value, selected: target == e.key),
          ),
        ),
        PopupMenuItem(
          value: 'custom',
          height: 42,
          child: MenuItem(
            label: context.l10n.translationTargetCustom,
            selected: isCustom,
          ),
        ),
      ],
      onSelected: (value) {
        if (value == 'custom') {
          _editTranslationTarget(isCustom ? target : '');
        } else {
          app.setTranslationTarget(value);
        }
      },
    );
  }

  Future<void> _editTranslationTarget(String initialValue) async {
    final l10n = context.l10n;
    final colors = p;
    final form = GlobalKey<FormState>();
    String? code;
    final target = await showDialog<String>(
      context: context,
      builder: (ctx) {
        void submit() {
          final state = form.currentState!;
          if (!state.validate()) return;
          state.save();
          Navigator.pop(ctx, code);
        }

        return AlertDialog(
          backgroundColor: colors.surface,
          title: Text(l10n.translationTargetCustom),
          content: Form(
            key: form,
            child: TextFormField(
              initialValue: initialValue,
              autofocus: true,
              autocorrect: false,
              textInputAction: TextInputAction.done,
              style: TextStyle(fontSize: 13, color: colors.text),
              decoration: InputDecoration(
                hintText: l10n.translationTargetCodeHint,
                hintStyle: TextStyle(fontSize: 13, color: colors.dim),
                filled: true,
                fillColor: colors.surface2,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(11),
                ),
              ),
              validator: (value) =>
                  TranslationLanguage.normalizeCode(value) == null
                  ? l10n.translationTargetCodeInvalid
                  : null,
              onSaved: (value) =>
                  code = TranslationLanguage.normalizeCode(value),
              onFieldSubmitted: (_) => submit(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(l10n.cancel),
            ),
            TextButton(onPressed: submit, child: Text(l10n.save)),
          ],
        );
      },
    );
    if (mounted && target != null) app.setTranslationTarget(target);
  }

  String _translationSourceLabel(String code) => switch (code) {
    'ja' => context.l10n.translationSourceJapanese,
    'zh' => context.l10n.translationSourceChinese,
    'en' => context.l10n.translationSourceEnglish,
    _ => context.l10n.translationSourceAuto,
  };

  Widget _translationSourceDropdown() => _translationDropdown(
    label: _translationSourceLabel(app.translationSource),
    icon: Icons.language_outlined,
    tooltip: context.l10n.translationSourceLanguage,
    items: [
      _menuHead(context, context.l10n.translationSourceLanguage),
      for (final code in const ['auto', 'ja', 'zh', 'en'])
        PopupMenuItem(
          value: code,
          height: 42,
          child: MenuItem(
            label: _translationSourceLabel(code),
            selected: app.translationSource == code,
          ),
        ),
    ],
    onSelected: app.setTranslationSource,
  );

  Widget _uiLanguageDropdown() {
    final labels = {
      'system': context.l10n.followSystem,
      'zh-CN': context.l10n.simplifiedChinese,
      'zh-TW': context.l10n.traditionalChinese,
      'ja': '日本語 (beta)',
      'en': 'English (beta)',
      'ru': 'Русский (beta)',
    };
    return _translationDropdown(
      label: labels[app.uiLanguage]!,
      icon: Icons.language_outlined,
      tooltip: context.l10n.interfaceLanguage,
      items: [
        _menuHead(context, context.l10n.interfaceLanguage),
        ...labels.entries.map((entry) {
          final enabled = AppLanguage.selectablePreferences.contains(entry.key);
          return PopupMenuItem<String>(
            value: entry.key,
            enabled: enabled,
            height: 42,
            child: MenuItem(
              label: entry.value,
              selected: app.uiLanguage == entry.key,
              enabled: enabled,
            ),
          );
        }),
      ],
      onSelected: app.setUiLanguage,
    );
  }

  Widget _translationDropdown({
    required String label,
    required IconData icon,
    required String tooltip,
    required List<PopupMenuEntry<String>> items,
    required ValueChanged<String> onSelected,
  }) {
    return AppPopupMenuButton<String>(
      tooltip: tooltip,
      // 悬停高亮跟随 child 的圆角（8），否则从圆角缺口漏出方形灰影
      borderRadius: BorderRadius.circular(8),
      onSelected: onSelected,
      constraints: const BoxConstraints(minWidth: 148),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      color: p.surface,
      itemBuilder: (_) => items,
      childBuilder: (_, isOpen) => Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(
          color: p.surface2,
          border: Border.all(color: p.line),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: p.dim),
            const SizedBox(width: 6),
            Text(label, style: TextStyle(fontSize: 12, color: p.muted)),
            const SizedBox(width: 2),
            DropdownChevron(
              isOpen: isOpen,
              icon: Icons.keyboard_arrow_down,
              size: 16,
              color: p.dim,
            ),
          ],
        ),
      ),
    );
  }

  Widget _input(
    TextEditingController ctrl,
    String label,
    String hint, {
    bool obscure = false,
    ValueChanged<String>? onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: TextField(
        controller: ctrl,
        obscureText: obscure,
        style: TextStyle(fontSize: 13, color: p.text),
        onChanged:
            onChanged ??
            (_) {
              app.setAiConfig(_aiBase.text, _aiModel.text, _aiKey.text);
            },
        decoration: InputDecoration(
          labelText: label,
          labelStyle: TextStyle(fontSize: 11.5, color: p.muted),
          hintText: hint,
          hintStyle: TextStyle(fontSize: 12, color: p.dim),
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
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(11),
            borderSide: BorderSide(color: p.accent),
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 10,
          ),
        ),
      ),
    );
  }

  Widget _aiModelInput() {
    final models = _activeAiModels;
    final hasModels = models.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppComboMenuAnchor(
        options: models,
        selectedValue: _aiModel.text,
        onSelected: (model) {
          _aiModel.text = model;
          _saveAiModel(model);
        },
        builder: (_, toggleMenu, isOpen) => TextField(
          controller: _aiModel,
          style: TextStyle(fontSize: 13, color: p.text),
          onChanged: _saveAiModel,
          decoration: InputDecoration(
            labelText: context.l10n.settingsPageAiModelInputLabelText,
            labelStyle: TextStyle(fontSize: 11.5, color: p.muted),
            hintText: hasModels
                ? context.l10n.settingsPageAiModelInputHintText
                : app.engine == 'index'
                ? AppState.defaultIndexModel
                : context.l10n.settingsPageAiModelInputHintText2,
            hintStyle: TextStyle(fontSize: 12, color: p.dim),
            helperText: hasModels
                ? context.l10n.settingsPageAiModelInputHelperText(
                    models.length.toString(),
                  )
                : null,
            helperStyle: TextStyle(fontSize: 10.5, color: p.dim),
            filled: true,
            fillColor: p.surface2,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: p.line),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: p.line),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: p.accent),
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 10,
            ),
            suffixIcon: IconButton(
              tooltip: hasModels
                  ? context.l10n.settingsPageAiModelInputTooltip
                  : context.l10n.settingsPageAiModelInputTooltip2,
              onPressed: hasModels ? toggleMenu : null,
              icon: DropdownChevron(
                isOpen: isOpen,
                icon: Icons.keyboard_arrow_down,
                size: 20,
                color: hasModels ? p.dim : p.track,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
