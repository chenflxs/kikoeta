part of '../lyrics_library_page.dart';

class _LyricsLibraryImportDialog extends StatefulWidget {
  final LyricsLibraryService service;
  final String initialSection;
  final Future<void> Function(bool switchToRemote) onRemoteChanged;

  const _LyricsLibraryImportDialog({
    required this.service,
    this.initialSection = 'local',
    required this.onRemoteChanged,
  });

  @override
  State<_LyricsLibraryImportDialog> createState() =>
      _LyricsLibraryImportDialogState();
}

class _LyricsLibraryImportDialogState
    extends State<_LyricsLibraryImportDialog> {
  final _url = TextEditingController();
  final _token = TextEditingController();
  late String _section = widget.initialSection;
  String? _error;
  String? _notice;
  Timer? _noticeTimer;
  bool _obscureToken = true;
  bool _connecting = false;
  bool _reordering = false;
  bool _refreshingAll = false;
  String? _refreshingUrl;
  String? _updatingTokenUrl;
  String? _removingUrl;
  List<RemoteLibrarySource> _remoteSources = [];
  Map<String, RemoteLibraryQuota> _remoteQuotas = {};
  int _quotaLoadVersion = 0;

  bool get _busy =>
      _connecting ||
      _reordering ||
      _refreshingAll ||
      _refreshingUrl != null ||
      _updatingTokenUrl != null ||
      _removingUrl != null;

  @override
  void initState() {
    super.initState();
    _loadRemoteSources();
  }

  Future<void> _loadRemoteSources({bool prefillLastUrl = true}) async {
    final sources = await widget.service.remoteLibrarySources();
    final lastUrl = prefillLastUrl ? await widget.service.lastRemoteUrl : '';
    if (!mounted) return;
    setState(() => _remoteSources = sources);
    if (prefillLastUrl && _url.text.isEmpty && sources.isEmpty) {
      _url.text = lastUrl;
    }
    unawaited(_refreshRemoteQuotas(sources));
  }

  Future<void> _refreshRemoteQuotas(List<RemoteLibrarySource> sources) async {
    final version = ++_quotaLoadVersion;
    if (sources.isEmpty) {
      if (mounted && _remoteQuotas.isNotEmpty) {
        setState(() => _remoteQuotas = {});
      }
      return;
    }
    final entries = await Future.wait(
      sources.map((source) async {
        final quota = await widget.service.fetchRemoteLibraryQuota(source.url);
        return MapEntry(source.url, quota);
      }),
    );
    if (!mounted || version != _quotaLoadVersion) return;
    final next = <String, RemoteLibraryQuota>{};
    for (final entry in entries) {
      final quota = entry.value;
      if (quota != null) next[entry.key] = quota;
    }
    setState(() => _remoteQuotas = next);
  }

  @override
  void dispose() {
    _noticeTimer?.cancel();
    _url.dispose();
    _token.dispose();
    super.dispose();
  }

  void _showNotice(String message) {
    _noticeTimer?.cancel();
    setState(() {
      _notice = message;
      _error = null;
    });
    _noticeTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _notice = null);
    });
  }

  Future<void> _connect() async {
    if (_busy) return;
    setState(() {
      _connecting = true;
      _error = null;
      _notice = null;
    });
    try {
      await widget.service.connectRemoteLibrary(_url.text, token: _token.text);
      await widget.onRemoteChanged(true);
      final sources = await widget.service.remoteLibrarySources();
      if (mounted) {
        _url.clear();
        _token.clear();
        setState(() => _remoteSources = sources);
        unawaited(_refreshRemoteQuotas(sources));
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _connecting = false);
    }
  }

  Future<void> _refreshOne(String url) async {
    final l10n = context.l10n;
    if (_busy) return;
    setState(() {
      _refreshingUrl = url;
      _error = null;
      _notice = null;
    });
    try {
      await widget.service.refreshRemoteLibrary(url);
      await widget.onRemoteChanged(false);
      await _loadRemoteSources(prefillLastUrl: false);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = l10n.lyricsLibraryPageRefreshOneSetState(
            url,
            error.toString(),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _refreshingUrl = null);
    }
  }

  Future<void> _refreshAll() async {
    final l10n = context.l10n;
    if (_busy || _remoteSources.isEmpty) return;
    setState(() {
      _refreshingAll = true;
      _error = null;
      _notice = null;
    });
    try {
      await widget.service.refreshRemoteLibraries();
      await widget.onRemoteChanged(false);
      await _loadRemoteSources(prefillLastUrl: false);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = l10n.lyricsLibraryRemoteRefreshAllFailed(
            error.toString(),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _refreshingAll = false);
    }
  }

  Future<void> _editToken(RemoteLibrarySource source) async {
    final l10n = context.l10n;
    if (_busy) return;
    final result = await showDialog<({String token, bool refresh})>(
      context: context,
      builder: (_) => _RemoteTokenEditDialog(
        url: source.url,
        initialToken: source.token,
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      _updatingTokenUrl = source.url;
      _error = null;
      _notice = null;
    });
    try {
      await widget.service.updateRemoteLibraryToken(
        source.url,
        result.token,
        refresh: result.refresh,
      );
      await widget.onRemoteChanged(false);
      await _loadRemoteSources(prefillLastUrl: false);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = l10n.lyricsLibraryRemoteTokenUpdateFailed(
            source.url,
            error.toString(),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _updatingTokenUrl = null);
    }
  }

  Future<void> _copyUrl(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) _showNotice(context.l10n.lyricsLibraryRemoteUrlCopied);
  }

  Future<void> _removeRemoteLibrary(String url) async {
    final l10n = context.l10n;
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.lyricsLibraryPageConfirmedText),
        content: Text(l10n.lyricsLibraryPageConfirmedText2(url)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    setState(() {
      _removingUrl = url;
      _error = null;
      _notice = null;
    });
    try {
      await widget.service.removeRemoteLibrary(url);
      await widget.onRemoteChanged(false);
      await _loadRemoteSources(prefillLastUrl: false);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = l10n.lyricsLibraryPageRemoveRemoteLibrarySetState(
            url,
            error.toString(),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _removingUrl = null);
    }
  }

  Future<void> _reorder(int oldIndex, int newIndex) async {
    final l10n = context.l10n;
    if (_busy) return;
    if (oldIndex == newIndex ||
        oldIndex < 0 ||
        oldIndex >= _remoteSources.length ||
        newIndex < 0 ||
        newIndex >= _remoteSources.length) {
      return;
    }
    final previous = List<RemoteLibrarySource>.of(_remoteSources);
    final reordered = List<RemoteLibrarySource>.of(previous);
    final moved = reordered.removeAt(oldIndex);
    reordered.insert(newIndex, moved);
    setState(() {
      _remoteSources = reordered;
      _reordering = true;
      _error = null;
    });
    try {
      await widget.service.setRemoteLibraryOrder(
        reordered.map((source) => source.url).toList(),
      );
      await widget.onRemoteChanged(false);
    } catch (error) {
      if (mounted) {
        setState(() {
          _remoteSources = previous;
          _error = l10n.lyricsLibraryPageReorderSetState(error.toString());
        });
      }
    } finally {
      if (mounted) setState(() => _reordering = false);
    }
  }

  Widget _navItem(
    Palette p, {
    required String key,
    required String label,
    required IconData icon,
    int? badgeCount,
  }) {
    final selected = _section == key;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: selected ? p.accent.withValues(alpha: .14) : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: () => setState(() {
            _section = key;
            _error = null;
          }),
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
            child: Row(
              children: [
                Icon(icon, size: 18, color: selected ? p.accent : p.muted),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? p.accent : p.text,
                    ),
                  ),
                ),
                if (badgeCount != null && badgeCount > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1.5,
                    ),
                    decoration: BoxDecoration(
                      color: selected
                          ? p.accent.withValues(alpha: .18)
                          : p.surface3,
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      badgeCount.toString(),
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: selected ? p.accent : p.muted,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _narrowTabs(Palette p) {
    Widget tab({
      required String key,
      required String label,
      required IconData icon,
      int? badgeCount,
    }) {
      final selected = _section == key;
      return Expanded(
        child: Material(
          color: selected ? p.accent.withValues(alpha: .14) : p.surface2,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            onTap: () => setState(() {
              _section = key;
              _error = null;
            }),
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              decoration: BoxDecoration(
                border: Border.all(color: selected ? p.accent : p.border),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 16, color: selected ? p.accent : p.muted),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: selected ? p.accent : p.text,
                      ),
                    ),
                  ),
                  if (badgeCount != null && badgeCount > 0) ...[
                    const SizedBox(width: 5),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5.5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: selected
                            ? p.accent.withValues(alpha: .18)
                            : p.surface3,
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        badgeCount.toString(),
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: selected ? p.accent : p.muted,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      child: Row(
        children: [
          tab(
            key: 'local',
            label: context.l10n.lyricsLibraryPageBuildNavItem2,
            icon: Icons.folder_open_outlined,
          ),
          const SizedBox(width: 8),
          tab(
            key: 'remote',
            label: context.l10n.lyricsLibraryPageBuildNavItem,
            icon: Icons.cloud_outlined,
            badgeCount: _remoteSources.length,
          ),
        ],
      ),
    );
  }

  Widget _localActionCard(
    Palette p, {
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Material(
      color: p.surface2,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            border: Border.all(color: p.border),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: p.accent.withValues(alpha: .14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 20, color: p.accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: p.text,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: TextStyle(fontSize: 11.5, color: p.muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(Icons.chevron_right, size: 19, color: p.dim),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLocalSection(Palette p) {
    final l10n = context.l10n;
    return SmoothSingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.lyricsLibraryPageSectionContentText5,
            style: TextStyle(fontSize: 12.5, color: p.muted),
          ),
          const SizedBox(height: 14),
          _localActionCard(
            p,
            icon: Icons.folder_open_outlined,
            title: l10n.lyricsLibraryPageSectionContentText,
            subtitle: l10n.lyricsLibraryImportFolderDesc,
            onTap: () => Navigator.pop(context, 'folder'),
          ),
          const SizedBox(height: 10),
          _localActionCard(
            p,
            icon: Icons.archive_outlined,
            title: l10n.lyricsLibraryPageSectionContentText4,
            subtitle: l10n.lyricsLibraryImportZipDesc,
            onTap: () => Navigator.pop(context, 'zip'),
          ),
        ],
      ),
    );
  }

  InputDecoration _inputDecoration(
    Palette p, {
    required String hintText,
    Widget? suffixIcon,
  }) => InputDecoration(
    hintText: hintText,
    hintStyle: TextStyle(fontSize: 12.5, color: p.dim),
    suffixIcon: suffixIcon,
    filled: true,
    fillColor: p.surface2,
    isDense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(11),
      borderSide: BorderSide(color: p.border),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(11),
      borderSide: BorderSide(color: p.border),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(11),
      borderSide: BorderSide(color: p.accent),
    ),
  );

  Widget _statusBanner(
    Palette p, {
    required Color color,
    required IconData icon,
    required String message,
    VoidCallback? onDismiss,
  }) {
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.fromLTRB(11, 9, 8, 9),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .10),
        border: Border.all(color: color.withValues(alpha: .34)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(icon, size: 15, color: color),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 11.5, color: p.text, height: 1.35),
            ),
          ),
          if (onDismiss != null)
            InkWell(
              onTap: onDismiss,
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: Icon(Icons.close, size: 14, color: p.muted),
              ),
            ),
        ],
      ),
    );
  }

  Widget _remoteQuotaRow(Palette p, RemoteLibraryQuota quota) {
    final l10n = context.l10n;
    final pct = quota.unlimited ? 0 : quota.usagePercent;
    final remainingPct = (100 - pct).clamp(0, 100);
    final fillColor = quota.unlimited
        ? p.accent
        : pct >= 100
        ? p.red
        : pct >= 80
        ? p.orange
        : p.accent;
    final labelText = quota.unlimited
        ? l10n.lyricsLibraryRemoteQuotaUnlimited
        : l10n.lyricsLibraryRemoteQuotaUsedPercent(pct.toString());
    final tooltipText = quota.unlimited
        ? l10n.lyricsLibraryRemoteQuotaUnlimited
        : l10n.lyricsLibraryRemoteQuotaTooltip(
            pct.toString(),
            remainingPct.toString(),
          );
    return Tooltip(
      message: tooltipText,
      waitDuration: const Duration(milliseconds: 400),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 7, 8, 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Divider(height: 1, thickness: 1, color: p.border.withValues(alpha: .55)),
            const SizedBox(height: 7),
            Row(
              children: [
                Text(
                  l10n.lyricsLibraryRemoteDailyQuota,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: p.muted,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: Container(
                      height: 5,
                      color: p.surface3,
                      alignment: Alignment.centerLeft,
                      child: AnimatedFractionallySizedBox(
                        duration: AppMotion.duration(context, AppMotion.tab),
                        curve: AppMotion.standardCurve,
                        widthFactor: quota.unlimited ? 0 : quota.usageRatio,
                        child: Container(
                          height: 5,
                          decoration: BoxDecoration(
                            color: fillColor,
                            borderRadius: BorderRadius.circular(99),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  labelText,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: quota.unlimited
                        ? p.accent
                        : pct >= 100
                        ? p.red
                        : pct >= 80
                        ? p.orange
                        : p.text,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _remoteSourceCard(Palette p, RemoteLibrarySource source, int index) {
    final l10n = context.l10n;
    final url = source.url;
    final quota = _remoteQuotas[url];
    final itemBusy =
        _refreshingAll ||
        _refreshingUrl == url ||
        _updatingTokenUrl == url ||
        _removingUrl == url;
    final compactButtonStyle = IconButton.styleFrom(
      padding: EdgeInsets.zero,
      minimumSize: const Size(30, 30),
      fixedSize: const Size(30, 30),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );

    return Container(
      key: ValueKey(url),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(6, 8, 6, 8),
      decoration: BoxDecoration(
        color: p.surface2,
        border: Border.all(color: p.border),
        borderRadius: BorderRadius.circular(11),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
          ReorderableDragStartListener(
            index: index,
            enabled: !_busy && _remoteSources.length > 1,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: Icon(
                Icons.drag_indicator,
                size: 18,
                color: _remoteSources.length > 1 ? p.dim : p.border,
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
            decoration: BoxDecoration(
              color: index == 0 ? p.accent.withValues(alpha: .16) : p.surface3,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              '#${index + 1}',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: index == 0 ? p.accent : p.muted,
              ),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Tooltip(
                  message: url,
                  waitDuration: const Duration(milliseconds: 500),
                  child: Text(
                    url,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: p.text,
                    ),
                  ),
                ),
                const SizedBox(height: 3),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      l10n.lyricsLibraryRemoteWorkCount(
                        source.workCount.toString(),
                      ),
                      style: TextStyle(fontSize: 11, color: p.muted),
                    ),
                    if (source.hasToken)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5.5,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: p.accent.withValues(alpha: .14),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.key, size: 10.5, color: p.accent),
                            const SizedBox(width: 3),
                            Text(
                              l10n.lyricsLibraryRemoteTokenConfigured,
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: p.accent,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            style: compactButtonStyle,
            tooltip: l10n.lyricsLibraryPageRemoteSourceListTooltip,
            onPressed: _busy ? null : () => _refreshOne(url),
            icon: itemBusy
                ? const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(Icons.refresh, size: 17, color: p.muted),
          ),
          IconButton(
            style: compactButtonStyle,
            tooltip: l10n.lyricsLibraryRemoteTokenEditTitle,
            onPressed: _busy ? null : () => _editToken(source),
            icon: Icon(
              source.hasToken ? Icons.key : Icons.key_outlined,
              size: 17,
              color: source.hasToken ? p.accent : p.muted,
            ),
          ),
          IconButton(
            style: compactButtonStyle,
            tooltip: l10n.lyricsLibraryPageConfirmedText,
            onPressed: _busy ? null : () => _removeRemoteLibrary(url),
            icon: Icon(Icons.delete_outline, size: 17, color: p.red),
          ),
          AppPopupMenuButton<_RemoteSourceMenuAction>(
            enabled: !_busy,
            tooltip: l10n.lyricsLibraryRemoteMoreActions,
            padding: EdgeInsets.zero,
            iconSize: 17,
            constraints: const BoxConstraints(minWidth: 150),
            style: compactButtonStyle,
            icon: Icon(Icons.more_vert, size: 17, color: p.muted),
            onSelected: (action) {
              switch (action) {
                case _RemoteSourceMenuAction.copyUrl:
                  _copyUrl(url);
                case _RemoteSourceMenuAction.moveUp:
                  _reorder(index, index - 1);
                case _RemoteSourceMenuAction.moveDown:
                  _reorder(index, index + 1);
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: _RemoteSourceMenuAction.copyUrl,
                child: Row(
                  children: [
                    Icon(Icons.copy_outlined, size: 16, color: p.muted),
                    const SizedBox(width: 10),
                    Text(l10n.lyricsLibraryRemoteCopyUrl),
                  ],
                ),
              ),
              if (index > 0)
                PopupMenuItem(
                  value: _RemoteSourceMenuAction.moveUp,
                  child: Row(
                    children: [
                      Icon(Icons.arrow_upward, size: 16, color: p.muted),
                      const SizedBox(width: 10),
                      Text(l10n.lyricsLibraryRemoteMoveUp),
                    ],
                  ),
                ),
              if (index < _remoteSources.length - 1)
                PopupMenuItem(
                  value: _RemoteSourceMenuAction.moveDown,
                  child: Row(
                    children: [
                      Icon(Icons.arrow_downward, size: 16, color: p.muted),
                      const SizedBox(width: 10),
                      Text(l10n.lyricsLibraryRemoteMoveDown),
                    ],
                  ),
                ),
            ],
          ),
            ],
          ),
          if (quota != null) _remoteQuotaRow(p, quota),
        ],
      ),
    );
  }

  Widget _remoteSourceList(Palette p) {
    if (_remoteSources.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 22),
        decoration: BoxDecoration(
          color: p.surface2.withValues(alpha: .6),
          border: Border.all(color: p.border),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          children: [
            Icon(Icons.cloud_off_outlined, size: 22, color: p.dim),
            const SizedBox(height: 6),
            Text(
              context.l10n.lyricsLibraryPageRemoteSourceListText,
              style: TextStyle(fontSize: 12.5, color: p.muted),
            ),
          ],
        ),
      );
    }
    return ReorderableListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      padding: EdgeInsets.zero,
      itemCount: _remoteSources.length,
      onReorderItem: _reorder,
      proxyDecorator: (child, _, _) => Material(
        color: Colors.transparent,
        elevation: 6,
        borderRadius: BorderRadius.circular(11),
        child: child,
      ),
      itemBuilder: (context, index) =>
          _remoteSourceCard(p, _remoteSources[index], index),
    );
  }

  Widget _buildRemoteSection(Palette p) {
    final l10n = context.l10n;
    return SmoothSingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.lyricsLibraryPageSectionContentText6,
            style: TextStyle(fontSize: 12.5, color: p.muted),
          ),
          const SizedBox(height: 12),
          Text(
            l10n.lyricsLibraryPageSectionContentLabelText,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: p.muted,
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: _url,
            enabled: !_busy,
            autofocus: _remoteSources.isEmpty,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.next,
            style: TextStyle(fontSize: 13, color: p.text),
            decoration: _inputDecoration(
              p,
              hintText: 'http://192.168.1.20:2377',
            ),
            onSubmitted: (_) => _connect(),
          ),
          const SizedBox(height: 11),
          Text(
            l10n.lyricsLibraryRemoteTokenLabel,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: p.muted,
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: _token,
            enabled: !_busy,
            obscureText: _obscureToken,
            enableSuggestions: false,
            autocorrect: false,
            textInputAction: TextInputAction.done,
            style: TextStyle(fontSize: 13, color: p.text),
            decoration: _inputDecoration(
              p,
              hintText: l10n.lyricsLibraryRemoteTokenHint,
              suffixIcon: IconButton(
                tooltip: _obscureToken
                    ? l10n.lyricsLibraryRemoteShowToken
                    : l10n.lyricsLibraryRemoteHideToken,
                onPressed: () => setState(() => _obscureToken = !_obscureToken),
                icon: Icon(
                  _obscureToken
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 18,
                  color: p.muted,
                ),
              ),
            ),
            onSubmitted: (_) => _connect(),
          ),
          const SizedBox(height: 12),
          ElevatedButton.icon(
            onPressed: _busy ? null : _connect,
            style: ElevatedButton.styleFrom(
              backgroundColor: p.accent,
              foregroundColor: Colors.white,
              disabledBackgroundColor: p.accent.withValues(alpha: .45),
              disabledForegroundColor: Colors.white70,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(11),
              ),
              padding: const EdgeInsets.symmetric(vertical: 11),
              elevation: 0,
            ),
            icon: _connecting
                ? const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.link, size: 18),
            label: Text(
              _connecting
                  ? l10n.lyricsLibraryPageSectionContentText3
                  : l10n.lyricsLibraryPageSectionContentText2,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            l10n.lyricsLibraryPageSectionContentText8,
            style: TextStyle(fontSize: 11.5, color: p.dim),
          ),
          if (_error != null)
            _statusBanner(
              p,
              color: p.red,
              icon: Icons.error_outline,
              message: _error!,
              onDismiss: () => setState(() => _error = null),
            ),
          if (_notice != null)
            _statusBanner(
              p,
              color: p.green,
              icon: Icons.check_circle_outline,
              message: _notice!,
            ),
          Divider(height: 26, color: p.border),
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.lyricsLibraryPageSectionContentText7,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: p.muted,
                  ),
                ),
              ),
              if (_remoteSources.isNotEmpty) ...[
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: _busy ? null : _refreshAll,
                  style: TextButton.styleFrom(
                    foregroundColor: p.accent,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: _refreshingAll
                      ? const SizedBox(
                          width: 13,
                          height: 13,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.sync, size: 15),
                  label: Text(
                    l10n.lyricsLibraryRemoteRefreshAll,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          _remoteSourceList(p),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final l10n = context.l10n;
    final dialogHeight =
        (MediaQuery.sizeOf(context).height -
                MediaQuery.viewInsetsOf(context).bottom -
                64)
            .clamp(300.0, 560.0)
            .toDouble();
    final content = _section == 'local'
        ? _buildLocalSection(p)
        : _buildRemoteSection(p);

    return Dialog(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: p.border),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 620, maxHeight: dialogHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 13, 10, 11),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.lyricsLibraryPageBuildText,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: p.text,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: l10n.close,
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(Icons.close, size: 19, color: p.muted),
                    style: IconButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(34, 34),
                      fixedSize: const Size(34, 34),
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, thickness: 1, color: p.border),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  if (constraints.maxWidth < 500) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _narrowTabs(p),
                        Divider(height: 1, thickness: 1, color: p.border),
                        Expanded(child: content),
                      ],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: 148,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _navItem(
                                p,
                                key: 'local',
                                label: l10n.lyricsLibraryPageBuildNavItem2,
                                icon: Icons.folder_open_outlined,
                              ),
                              _navItem(
                                p,
                                key: 'remote',
                                label: l10n.lyricsLibraryPageBuildNavItem,
                                icon: Icons.cloud_outlined,
                                badgeCount: _remoteSources.length,
                              ),
                            ],
                          ),
                        ),
                      ),
                      VerticalDivider(width: 1, thickness: 1, color: p.border),
                      Expanded(child: content),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImportProgressDialog extends StatelessWidget {
  final ValueListenable<LyricsImportProgress> progress;

  const _ImportProgressDialog({required this.progress});

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(context.l10n.lyricsLibraryPageBuildText2),
      content: SizedBox(
        width: 340,
        child: ValueListenableBuilder<LyricsImportProgress>(
          valueListenable: progress,
          builder: (context, value, _) {
            final percent = value.value == null
                ? ''
                : ' ${(value.value! * 100).round()}%';
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        value.phase,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    Text(
                      '$percent${value.total > 0 ? '  ${value.current}/${value.total}' : ''}',
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                LinearProgressIndicator(value: value.value),
                const SizedBox(height: 10),
                Text(
                  value.currentPath?.split(RegExp(r'[/\\]')).last ??
                      context.l10n.lyricsLibraryPageBuildText3,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
