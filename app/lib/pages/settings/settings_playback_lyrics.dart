part of '../settings_page.dart';

extension _SettingsPlaybackLyrics on _SettingsPageState {
  Widget _mediaCacheLimitRow({bool showDivider = true}) {
    final limit = app.mediaCacheLimitMb;
    final label = limit < 1024
        ? '$limit MB'
        : '${(limit / 1024).toStringAsFixed(limit % 1024 == 0 ? 0 : 1)} GB';

    return Container(
      padding: const EdgeInsets.fromLTRB(14, 13, 14, 10),
      decoration: showDivider
          ? BoxDecoration(
              border: Border(bottom: BorderSide(color: p.line)),
            )
          : null,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: p.surface2,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(Icons.memory_outlined, size: 17, color: p.accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        context.l10n.settingsPageMediaCacheLimitRowText,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: p.accent,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  context.l10n.settingsPageMediaCacheLimitRowText2,
                  style: TextStyle(fontSize: 11, color: p.dim),
                ),
                const SizedBox(height: 2),
                Row(
                  children: [
                    Text(
                      '512 MB',
                      style: TextStyle(fontSize: 10, color: p.dim),
                    ),
                    Expanded(
                      child: Slider(
                        value: limit.toDouble(),
                        min: 512,
                        max: 10240,
                        divisions: 19,
                        label: label,
                        activeColor: p.accent,
                        semanticFormatterCallback: (_) => label,
                        onChanged: (value) {
                          final next = value.round();
                          app.setMediaCacheLimitMb(next);
                          unawaited(
                            AppPlayer.instance.setMediaCacheLimitMb(next),
                          );
                        },
                      ),
                    ),
                    Text('10 GB', style: TextStyle(fontSize: 10, color: p.dim)),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 音频类型偏好：拖拽排序弹窗（可恢复默认）
  void _editAudioTypePreference() {
    final order = List<String>.from(app.audioTypePreference);
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: p.surface,
          title: Text(
            context.l10n.settingsPageSectionsTitle8,
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          content: SizedBox(
            width: 280,
            height: 260,
            child: ReorderableListView(
              onReorderItem: (oldI, newI) {
                setDlg(() {
                  final x = order.removeAt(oldI);
                  order.insert(newI, x);
                });
              },
              buildDefaultDragHandles: false,
              children: order
                  .map(
                    (t) => ListTile(
                      key: ValueKey(t),
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: ReorderableDragStartListener(
                        index: order.indexOf(t),
                        child: Icon(Icons.drag_handle, size: 20, color: p.dim),
                      ),
                      title: Text(t, style: const TextStyle(fontSize: 13.5)),
                    ),
                  )
                  .toList(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => setDlg(() {
                order
                  ..clear()
                  ..addAll(['mp3', 'flac', 'wav', 'opus', 'm4a', 'aac']);
              }),
              child: Text(context.l10n.settingsPageEditAudioTypePreferenceText),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(context.l10n.cancel),
            ),
            TextButton(
              onPressed: () {
                app.setAudioTypePreference(List.of(order));
                Navigator.pop(ctx);
              },
              child: Text(context.l10n.save),
            ),
          ],
        ),
      ),
    );
  }

  /// 请求关闭省电优化（安卓）：拉起系统「忽略电池优化」授权页
  Future<void> _requestBatteryIgnore() async {
    final l10n = context.l10n;
    if (!Platform.isAndroid) return;
    final v = await AndroidBattery.instance.requestIgnore();
    if (mounted) _update(() => _batteryIgnoring = v);
    if (v != true && mounted) {
      _toast(l10n.settingsPageRequestBatteryIgnoreToast);
    }
  }

  Widget _convDropdown() {
    final labels = {
      'orig': context.l10n.close,
      'tw': context.l10n.simplifiedToTraditional,
      'zh': context.l10n.traditionalToSimplified,
    };
    return _selectPill(
      labels[app.conv]!,
      (ctx) => [
        _menuHead(ctx, context.l10n.chineseConversion),
        ...labels.entries.map(
          (e) => PopupMenuItem(
            value: e.key,
            height: 44,
            child: MenuItem(label: e.value, selected: app.conv == e.key),
          ),
        ),
      ],
      (v) {
        app.setConv(v);
      },
    );
  }

  Widget _lyricsSliderRow({
    required IconData icon,
    required String label,
    required String displayValue,
    required double value,
    required double min,
    required double max,
    required ValueChanged<double> onChanged,
    int? divisions,
    EdgeInsets padding = const EdgeInsets.fromLTRB(14, 0, 14, 12),
  }) {
    return Padding(
      padding: padding,
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          children: [
            Icon(icon, size: 17, color: p.accent),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Text(displayValue, style: TextStyle(fontSize: 12, color: p.dim)),
            SizedBox(
              width: (constraints.maxWidth * 0.44).clamp(0.0, 460.0),
              child: Slider(
                value: value,
                min: min,
                max: max,
                divisions: divisions,
                activeColor: p.accent,
                onChanged: onChanged,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _lockRow(
    String label,
    bool locked,
    VoidCallback onUnlock, {
    bool showDivider = true,
  }) {
    return _row(
      icon: locked ? Icons.lock_outline : Icons.lock_open_outlined,
      title: context.l10n.settingsPageLockRowTitle((label).toString()),
      sub: locked
          ? context.l10n.settingsPageLockRowSub2
          : context.l10n.settingsPageLockRowSub,
      showDivider: showDivider,
      trailing: locked
          ? GestureDetector(
              onTap: onUnlock,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: p.surface2,
                  border: Border.all(color: p.line),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  context.l10n.settingsPageLockRowText,
                  style: TextStyle(fontSize: 11.5, color: p.accent),
                ),
              ),
            )
          : null,
    );
  }
}
