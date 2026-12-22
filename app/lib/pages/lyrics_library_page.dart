import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/lyrics_folder_import.dart';
import '../services/lyrics_library_remote_client.dart';
import '../services/lyrics_library_service.dart';
import '../ui/interaction/smooth_scroll.dart';
import '../ui/interaction/subpage_swipe.dart';
import '../ui/motion/app_motion.dart';
import '../ui/theme/app_theme.dart';
import '../ui/primitives/app_bar_backdrop.dart';
import '../ui/primitives/pill.dart';
import '../ui/primitives/dropdown_menu.dart';
import '../ui/primitives/top_fade_overlay.dart';
import '../l10n/strings.dart';

part 'lyrics_library/import_dialog.dart';
part 'lyrics_library/remote_token_dialog.dart';

typedef _LyricsCard = ({String workId, bool isTranslated});

class LyricsLibraryPage extends StatefulWidget {
  const LyricsLibraryPage({super.key, this.service});

  final LyricsLibraryService? service;

  @override
  State<LyricsLibraryPage> createState() => _LyricsLibraryPageState();
}

class _LyricsLibraryPageState extends State<LyricsLibraryPage> {
  static const _batchSize = 50;
  late final _service = widget.service ?? LyricsLibraryService.instance;
  List<_LyricsCard> _cards = [];
  List<_LyricsCard> _filteredCards = [];
  Timer? _searchTimer;
  Map<_LyricsCard, int> _directoryCounts = {};
  Set<String> _aiWorkIds = {};
  Set<String> _onlineWorkIds = {};
  Map<String, List<LyricsLibraryFile>> _files = {};
  String _source = 'local';
  bool _aiOnly = false;
  bool _tlOnly = false;
  bool _loading = false;
  bool _importing = false;
  bool _deleting = false;
  bool _selecting = false;
  final Set<String> _selected = {};
  bool _searching = false;
  final TextEditingController _search = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final Map<_LyricsCard, int> _fileCounts = {};
  final Set<String> _countFailures = {};
  int _countLoadToken = 0;
  int _fileListRequest = 0;
  int _visibleCount = _batchSize;
  bool _loadingMore = false;
  int _refreshGeneration = 0;

  @override
  void initState() {
    super.initState();
    _loadInitialRecords();
  }

  @override
  void dispose() {
    ++_refreshGeneration;
    ++_countLoadToken;
    _searchTimer?.cancel();
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _toggleSelection(String workId) {
    setState(() {
      if (!_selected.add(workId)) _selected.remove(workId);
    });
  }

  void _toggleSelecting() {
    setState(() {
      _selecting = !_selecting;
      if (!_selecting) _selected.clear();
    });
  }

  void _selectAll(Set<String> ids) {
    setState(() {
      if (_selected.length == ids.length && ids.every(_selected.contains)) {
        _selected.clear();
      } else {
        _selected
          ..clear()
          ..addAll(ids);
      }
    });
  }

  Future<void> _deleteSelected() async {
    final l10n = context.l10n;
    if (_selected.isEmpty || _deleting) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          _source == 'remote'
              ? l10n.lyricsLibraryPageOkText3
              : l10n.lyricsLibraryPageOkText4,
        ),
        content: Text(
          _source == 'remote'
              ? l10n.lyricsLibraryPageOkText9((_selected.length).toString())
              : l10n.lyricsLibraryPageOkText8((_selected.length).toString()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(_source == 'remote' ? l10n.remove : l10n.delete),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (ok != true) return;
    setState(() => _deleting = true);
    try {
      if (_source == 'remote') {
        await _service.removeOnlineWorks(Set.of(_selected));
      } else {
        await _service.deleteWorks(Set.of(_selected));
      }
      if (!mounted) return;
      setState(() {
        _selected.clear();
        _selecting = false;
      });
      if (_source == 'remote') {
        await _reloadRecords();
      } else {
        await _refresh();
      }
    } finally {
      if (mounted) {
        setState(() => _deleting = false);
      }
    }
  }

  /// 索引会在导入、删除和刷新后保存。优先用它绘制首屏，避免每次进入
  /// 页面都等待整个歌词目录的递归扫描完成。
  Future<void> _loadInitialRecords() async {
    final records = await _service.records();
    if (!mounted) return;
    _applyRecords(records);

    if (records.isEmpty) {
      // 首次使用时没有索引，只能立即扫描以发现已有的歌词目录。
      if (_source == 'local') await _refresh();
      return;
    }

    // 确保缓存内容至少完成一帧绘制后才扫描磁盘；扫描期间仍保留已显示的
    // 条目，外部新增或删除的文件夹会在后台同步回来。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _source == 'local') _refresh();
    });
  }

  void _applyRecords(List<LyricsLibraryRecord> records) {
    final directoryCounts = <_LyricsCard, int>{};
    final remoteFileCounts = <_LyricsCard, int>{};
    final aiWorkIds = <String>{};
    final onlineWorkIds = <String>{};
    for (final record in records) {
      if (record.online != (_source == 'remote')) continue;
      final id = record.workId;
      final card = (workId: id, isTranslated: record.isTranslated);
      if (record.online) {
        // The remote file list comes from the highest-priority source.
        if (!onlineWorkIds.add(id)) continue;
        directoryCounts[card] = 1;
        if (record.isTranslated && record.isAi) {
          directoryCounts[(workId: id, isTranslated: false)] = 1;
        } else {
          remoteFileCounts[card] = record.fileCount;
        }
      } else {
        directoryCounts.update(card, (count) => count + 1, ifAbsent: () => 1);
      }
      if (record.isAi && (!record.isTranslated || record.online)) {
        aiWorkIds.add(id);
      }
    }
    final cards = directoryCounts.keys.toList()
      ..sort((a, b) {
        final id = a.workId.compareTo(b.workId);
        if (id != 0) return id;
        return (a.isTranslated ? 1 : 0).compareTo(b.isTranslated ? 1 : 0);
      });
    _searchTimer?.cancel();
    final filtered = _filterCards(cards, aiWorkIds);
    ++_countLoadToken;
    setState(() {
      _cards = cards;
      _filteredCards = filtered;
      _directoryCounts = directoryCounts;
      _aiWorkIds = aiWorkIds;
      _onlineWorkIds = onlineWorkIds;
      _files = {};
      _fileCounts
        ..clear()
        ..addAll(remoteFileCounts);
      _countFailures.clear();
      _visibleCount = _batchSize;
      _loadingMore = false;
    });
    _loadCounts(filtered.take(_batchSize).toList());
  }

  bool get _hasTypeFilter => _aiOnly || _tlOnly;

  List<_LyricsCard> _filterCards(
    List<_LyricsCard> cards,
    Set<String> aiWorkIds,
  ) {
    final query = _search.text.trim().toUpperCase();
    if (query.isEmpty && !_hasTypeFilter) return cards;
    return cards
        .where(
          (card) =>
              card.workId.contains(query) &&
              (!_hasTypeFilter ||
                  (card.isTranslated
                      ? _tlOnly
                      : _aiOnly && aiWorkIds.contains(card.workId))),
        )
        .toList();
  }

  void _setTypeFilter({required bool translated, required bool value}) {
    if (translated) {
      _tlOnly = value;
    } else {
      _aiOnly = value;
    }
    _searchTimer?.cancel();
    _updateSearchResults(pruneSelection: true);
  }

  void _onSearchChanged() {
    _searchTimer?.cancel();
    if (_search.text.trim().isEmpty) {
      _updateSearchResults();
    } else {
      // Keep typing responsive without filtering the full index every keypress.
      setState(() {});
      _searchTimer = Timer(
        const Duration(milliseconds: 180),
        _updateSearchResults,
      );
    }
  }

  void _updateSearchResults({bool pruneSelection = false}) {
    if (!mounted) return;
    final filtered = _filterCards(_cards, _aiWorkIds);
    ++_countLoadToken;
    setState(() {
      _filteredCards = filtered;
      if (pruneSelection && _selected.isNotEmpty) {
        _selected.retainAll(filtered.map((card) => card.workId).toSet());
      }
      _visibleCount = _batchSize;
      _loadingMore = false;
    });
    _loadCounts(
      filtered
          .take(_batchSize)
          .where((card) => !_fileCounts.containsKey(card))
          .toList(),
    );
  }

  Future<void> _changeSource(String source) async {
    if (!mounted || source == _source) return;
    ++_refreshGeneration;
    ++_countLoadToken;
    setState(() {
      _source = source;
      _loading = false;
      _loadingMore = false;
      _selected.clear();
      _selecting = false;
    });
    final records = await _service.records();
    if (!mounted || _source != source) return;
    _applyRecords(records);
  }

  Future<void> _reloadRecords() async {
    final records = await _service.records();
    if (mounted) _applyRecords(records);
  }

  Future<void> _onRemoteLibraryChanged(bool switchToRemote) async {
    if (switchToRemote && _source != 'remote') {
      await _changeSource('remote');
    } else {
      await _reloadRecords();
    }
  }

  Future<void> _refresh({bool deep = false}) async {
    final l10n = context.l10n;
    if (_loading && !deep) return;
    final source = _source;
    final generation = ++_refreshGeneration;
    setState(() => _loading = true);
    try {
      bool shouldCancel() => !mounted || generation != _refreshGeneration;
      final records = source == 'remote'
          ? await _service.refreshRemoteLibraries(shouldCancel: shouldCancel)
          : await _service.refresh(
              deep: deep,
              shouldCancel: deep ? null : shouldCancel,
            );
      if (mounted && generation == _refreshGeneration) {
        _applyRecords(records);
      }
    } catch (error) {
      if (mounted && generation == _refreshGeneration) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              l10n.lyricsLibraryPageRefreshText((error).toString()),
            ),
          ),
        );
      }
    } finally {
      if (mounted && generation == _refreshGeneration) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _loadCounts(List<_LyricsCard> cards) async {
    final ids = {
      for (final card in cards)
        if (!_onlineWorkIds.contains(card.workId)) card.workId,
    };
    if (ids.isEmpty) return;
    final token = _countLoadToken;
    try {
      final result = await _service.countFilesByTranslationForWorks(ids);
      if (!mounted || token != _countLoadToken) return;
      setState(() {
        for (final entry in result.entries) {
          final id = entry.key;
          final count = entry.value;
          _fileCounts[(workId: id, isTranslated: false)] =
              count.total - count.translated;
          _fileCounts[(workId: id, isTranslated: true)] = count.translated;
        }
        _countFailures.removeAll(result.keys);
      });
    } catch (_) {
      if (!mounted || token != _countLoadToken) return;
      setState(() {
        _countFailures.addAll(ids);
      });
    }
  }

  Future<void> _loadNextBatch(List<_LyricsCard> cards) async {
    if (_loadingMore || _visibleCount >= cards.length) return;
    final token = _countLoadToken;
    final start = _visibleCount;
    final end = (start + _batchSize).clamp(0, cards.length);
    setState(() {
      _loadingMore = true;
      _visibleCount = end;
    });
    try {
      await _loadCounts(cards.sublist(start, end));
    } finally {
      if (mounted && token == _countLoadToken) {
        setState(() => _loadingMore = false);
      }
    }
  }

  Future<void> _import() async {
    final l10n = context.l10n;
    if (_importing) return;
    setState(() => _importing = true);
    // Android 上文件夹会被镜像到应用缓存目录，导入结束后需要清理。
    String? mirroredDirectory;
    try {
      final kind = await showDialog<String>(
        context: context,
        builder: (_) => _LyricsLibraryImportDialog(
          service: _service,
          initialSection: _source == 'remote' ? 'remote' : 'local',
          onRemoteChanged: _onRemoteLibraryChanged,
        ),
      );
      if (kind == null) return;
      final paths = <String>[];
      final sourceNames = <String, String>{};
      if (kind == 'zip') {
        final result = await FilePicker.pickFiles(
          allowMultiple: true,
          type: FileType.custom,
          allowedExtensions: ['zip'],
          dialogTitle: l10n.lyricsLibraryPageResultDialogTitle,
        );
        for (final file in result?.files ?? const <PlatformFile>[]) {
          final path = file.path;
          if (path == null) continue;
          paths.add(path);
          sourceNames[path] = file.name;
        }
      } else {
        final selection = await LyricsFolderImport.pickDirectory(
          dialogTitle: l10n.lyricsLibraryPageSelectionDialogTitle,
        );
        if (!mounted) return;
        final dir = selection.path;
        if (dir == null) return;
        // 只有 Android 走缓存镜像；桌面端选中的是用户自己的目录，不能删。
        if (LyricsFolderImport.usesSaf) mirroredDirectory = dir;
        if (selection.fileCount == 0) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(l10n.lyricsLibraryPageImportText6)),
          );
          return;
        }
        paths.add(dir);
      }
      if (paths.isEmpty) return;
      final largeImport = await _service.isLargeImport(paths);
      if (!mounted) return;
      if (largeImport) {
        final proceed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(l10n.lyricsLibraryPageProceedText2),
            content: Text(l10n.lyricsLibraryPageProceedText3),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(l10n.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(l10n.lyricsLibraryPageProceedText),
              ),
            ],
          ),
        );
        if (!mounted) return;
        if (proceed != true) return;
      }
      final scanProgress = ValueNotifier<LyricsImportProgress>(
        LyricsImportProgress(
          phase: l10n.lyricsLibraryPageScanProgressPhase,
          current: 0,
          total: 0,
        ),
      );
      final scanNavigator = Navigator.of(context, rootNavigator: true);
      final scanDialog = showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _ImportProgressDialog(progress: scanProgress),
      );
      List<String> conflicts;
      try {
        conflicts = await _service.findConflicts(
          paths,
          sourceNames: sourceNames,
          onProgress: (value) => scanProgress.value = value,
        );
      } finally {
        if (scanNavigator.mounted) scanNavigator.pop();
        scanProgress.dispose();
      }
      await scanDialog;
      if (!mounted) return;
      var conflict = LyricsImportConflict.skip;
      if (conflicts.isNotEmpty) {
        conflict =
            await showDialog<LyricsImportConflict>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: Text(l10n.lyricsLibraryPageImportText4),
                content: Text(
                  l10n.lyricsLibraryPageImportText7(
                    (conflicts.length).toString(),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () =>
                        Navigator.pop(ctx, LyricsImportConflict.cancel),
                    child: Text(l10n.lyricsLibraryPageImportText),
                  ),
                  TextButton(
                    onPressed: () =>
                        Navigator.pop(ctx, LyricsImportConflict.skip),
                    child: Text(l10n.lyricsLibraryPageImportText2),
                  ),
                  FilledButton(
                    onPressed: () =>
                        Navigator.pop(ctx, LyricsImportConflict.overwrite),
                    child: Text(l10n.lyricsLibraryPageImportText3),
                  ),
                ],
              ),
            ) ??
            LyricsImportConflict.cancel;
      }
      if (!mounted) return;
      if (conflict == LyricsImportConflict.cancel) return;
      final progress = ValueNotifier<LyricsImportProgress>(
        LyricsImportProgress(
          phase: l10n.lyricsLibraryPageProgressPhase,
          current: 0,
          total: 0,
        ),
      );
      final progressNavigator = Navigator.of(context, rootNavigator: true);
      final progressDialog = showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _ImportProgressDialog(progress: progress),
      );
      try {
        await _service.importPaths(
          paths,
          sourceNames: sourceNames,
          conflict: conflict,
          onProgress: (value) => progress.value = value,
        );
      } finally {
        if (progressNavigator.mounted) progressNavigator.pop();
        progress.dispose();
      }
      await progressDialog;
      if (_source != 'local') {
        await _changeSource('local');
      } else {
        await _reloadRecords();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l10n.lyricsLibraryPageImportText5((e).toString())),
          ),
        );
      }
    } finally {
      await LyricsFolderImport.releaseDirectory(mirroredDirectory);
      if (mounted) {
        setState(() => _importing = false);
      }
    }
  }

  Future<void> _deepRefresh() async {
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.lyricsLibraryPageOkText),
        content: Text(l10n.lyricsLibraryPageOkText7),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.continueAction),
          ),
        ],
      ),
    );
    if (ok == true) await _refresh(deep: true);
  }

  Future<void> _showFiles(_LyricsCard card) async {
    final workId = card.workId;
    final l10n = context.l10n;
    final token = _countLoadToken;
    final request = ++_fileListRequest;
    bool isCurrent() => token == _countLoadToken && request == _fileListRequest;
    try {
      final cached = _files[workId];
      final files =
          cached ??
          (_onlineWorkIds.contains(workId)
              ? (await _service.remoteFilesForWork(workId))
                    .map(
                      (file) => LyricsLibraryFile(
                        workId: workId,
                        relativePath: file.relativePath,
                        name: file.name,
                        extension: file.extension,
                        absolutePath: '',
                        isTranslated: file.isTranslated,
                      ),
                    )
                    .toList()
              : await _service.listFiles(workId: workId));
      if (!mounted || !isCurrent()) return;
      final translatedCount = files.where((file) => file.isTranslated).length;
      final cardFiles = files
          .where((file) => file.isTranslated == card.isTranslated)
          .toList();
      setState(() {
        _files[workId] = files;
        _fileCounts[(workId: workId, isTranslated: false)] =
            files.length - translatedCount;
        _fileCounts[(workId: workId, isTranslated: true)] = translatedCount;
        _countFailures.remove(workId);
      });
      await showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: SizedBox(
            height: 420,
            child: cardFiles.isEmpty
                ? Center(child: Text(l10n.lyricsLibraryPageShowFilesText))
                : SmoothListView.builder(
                    itemCount: cardFiles.length,
                    itemBuilder: (_, i) => ListTile(
                      leading: const Icon(Icons.lyrics_outlined),
                      title: Text(cardFiles[i].name),
                      subtitle: Text(cardFiles[i].relativePath),
                    ),
                  ),
          ),
        ),
      );
    } catch (_) {
      if (!mounted || !isCurrent()) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.lyricsLibraryPageShowFilesText2)),
      );
    }
  }

  Future<void> _confirmDeleteWork(String workId) async {
    final l10n = context.l10n;
    if (_deleting) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          _source == 'remote'
              ? l10n.lyricsLibraryPageOkText3
              : l10n.lyricsLibraryPageOkText2,
        ),
        content: Text(
          _source == 'remote'
              ? l10n.lyricsLibraryPageOkText5((workId).toString())
              : l10n.lyricsLibraryPageOkText6((workId).toString()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(_source == 'remote' ? l10n.remove : l10n.delete),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (ok != true) return;
    setState(() => _deleting = true);
    try {
      if (_source == 'remote') {
        await _service.removeOnlineWorks({workId});
      } else {
        await _service.deleteWorks({workId});
      }
      if (mounted) {
        if (_source == 'remote') {
          await _reloadRecords();
        } else {
          await _refresh();
        }
      }
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final cards = _filteredCards;
    final visibleCount = _visibleCount.clamp(0, cards.length);
    final itemCount = _hasTypeFilter ? cards.length : _cards.length;
    final deepRefresh =
        _source == 'remote' || _loading || _importing || _deleting
        ? null
        : _deepRefresh;
    final selectableIds = _selecting
        ? cards.map((card) => card.workId).toSet()
        : const <String>{};
    final allSelected =
        selectableIds.length == _selected.length &&
        selectableIds.every(_selected.contains);
    return Scaffold(
      appBar: AppBar(
        flexibleSpace: const AppBarScrollBackdrop(),
        leadingWidth: 112,
        leading: _selecting
            ? Row(
                children: [
                  IconButton(
                    tooltip: context.l10n.exitSelection,
                    icon: const Icon(Icons.arrow_back),
                    onPressed: _toggleSelecting,
                  ),
                  Text(
                    context.l10n.lyricsLibraryPageBuildText8(
                      itemCount.toString(),
                    ),
                    style: TextStyle(fontSize: 12, color: p.dim),
                  ),
                ],
              )
            : Row(
                children: [
                  const BackButton(),
                  Text(
                    context.l10n.lyricsLibraryPageBuildText8(
                      itemCount.toString(),
                    ),
                    style: TextStyle(fontSize: 12, color: p.dim),
                  ),
                ],
              ),
        title: Text(context.l10n.lyricsLibrary),
        actions: [
          if (_searching)
            IconButton(
              tooltip: context.l10n.downloadsPageBuildTooltip,
              icon: const Icon(Icons.close),
              onPressed: () {
                setState(() => _searching = false);
                _search.clear();
                _onSearchChanged();
              },
            )
          else
            IconButton(
              tooltip: context.l10n.lyricsLibraryPageBuildTooltip,
              icon: const Icon(Icons.search),
              onPressed: () {
                setState(() {
                  _searching = true;
                  _visibleCount = _batchSize;
                });
                _searchFocus.requestFocus();
              },
            ),
          if (_selecting) ...[
            IconButton(
              tooltip: context.l10n.downloadsPageBuildTooltip2,
              icon: _deleting
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.delete_outline),
              onPressed: _selected.isEmpty || _deleting
                  ? null
                  : _deleteSelected,
            ),
            IconButton(
              tooltip: allSelected
                  ? context.l10n.deselectAll
                  : context.l10n.selectAll,
              icon: Icon(allSelected ? Icons.deselect : Icons.select_all),
              onPressed: () => _selectAll(selectableIds),
            ),
          ],
          IconButton(
            tooltip: _selecting
                ? context.l10n.exitSelection
                : context.l10n.selectMultiple,
            icon: Icon(_selecting ? Icons.close : Icons.checklist_outlined),
            onPressed: _toggleSelecting,
          ),
          Semantics(
            button: true,
            label: _source == 'remote'
                ? context.l10n.lyricsLibraryPageBuildLabel2
                : context.l10n.lyricsLibraryPageBuildLabel,
            hint: _source == 'remote'
                ? context.l10n.lyricsLibraryPageBuildHint2
                : context.l10n.lyricsLibraryPageBuildHint,
            child: InkResponse(
              onTap: _loading || _importing || _deleting ? null : _refresh,
              onLongPress: deepRefresh,
              onSecondaryTap: deepRefresh,
              radius: 24,
              child: SizedBox(
                width: 48,
                height: 48,
                child: Center(
                  child: _loading
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh),
                ),
              ),
            ),
          ),
          IconButton(
            onPressed: _importing || _loading || _deleting ? null : _import,
            icon: _importing
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.drive_folder_upload_outlined),
            tooltip: context.l10n.importAction,
          ),
        ],
      ),
      body: Column(
        children: [
          if (_searching)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
              child: _searchField(p),
            ),
          Expanded(
            child: Stack(
              children: [
                Positioned(
                  top: 4,
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: SubpageSwipe(
                    index: _source == 'local' ? 0 : 1,
                    count: 2,
                    onChanged: (index) =>
                        _changeSource(index == 0 ? 'local' : 'remote'),
                    child: cards.isEmpty
                        ? Center(
                            child: _loading
                                ? const CircularProgressIndicator()
                                : Text(
                                    _hasTypeFilter ||
                                            _search.text.trim().isNotEmpty
                                        ? context.l10n.homePageEmptyHintText4
                                        : _source == 'remote'
                                        ? context
                                              .l10n
                                              .lyricsLibraryPageBuildText9
                                        : context
                                              .l10n
                                              .lyricsLibraryPageBuildText6,
                                  ),
                          )
                        : LayoutBuilder(
                            builder: (context, constraints) {
                              final count = (constraints.maxWidth / 210)
                                  .floor()
                                  .clamp(2, 8);
                              return NotificationListener<ScrollNotification>(
                                onNotification: (notification) {
                                  if (notification.metrics.pixels >=
                                      notification.metrics.maxScrollExtent -
                                          240) {
                                    _loadNextBatch(cards);
                                  }
                                  return false;
                                },
                                child: SmoothGridView.builder(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    58,
                                    16,
                                    32,
                                  ),
                                  gridDelegate:
                                      SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount: count,
                                        crossAxisSpacing: 13,
                                        mainAxisSpacing: 13,
                                        mainAxisExtent: 72,
                                      ),
                                  itemCount: visibleCount,
                                  itemBuilder: (_, i) {
                                    final card = cards[i];
                                    final id = card.workId;
                                    final fileCount = _fileCounts[card];
                                    final directoryCount =
                                        _directoryCounts[card] ?? 0;
                                    final isTranslated = card.isTranslated;
                                    final isAi =
                                        !isTranslated &&
                                        _aiWorkIds.contains(id);
                                    final isOnline = _onlineWorkIds.contains(
                                      id,
                                    );
                                    final confirmDelete = _selecting
                                        ? null
                                        : () => _confirmDeleteWork(id);
                                    return Stack(
                                      key: ValueKey(card),
                                      fit: StackFit.expand,
                                      children: [
                                        InkWell(
                                          onTap: () => _selecting
                                              ? _toggleSelection(id)
                                              : _showFiles(card),
                                          onLongPress: confirmDelete,
                                          onSecondaryTap: confirmDelete,
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                          child: Container(
                                            padding: const EdgeInsets.fromLTRB(
                                              12,
                                              10,
                                              10,
                                              10,
                                            ),
                                            decoration: BoxDecoration(
                                              color: p.surface2,
                                              border: Border.all(
                                                color: p.border,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            child: Row(
                                              children: [
                                                Container(
                                                  width: 34,
                                                  height: 34,
                                                  decoration: BoxDecoration(
                                                    color: p.accent.withValues(
                                                      alpha: .14,
                                                    ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          8,
                                                        ),
                                                  ),
                                                  child: Icon(
                                                    Icons.lyrics_outlined,
                                                    size: 19,
                                                    color: p.accent,
                                                  ),
                                                ),
                                                const SizedBox(width: 10),
                                                Expanded(
                                                  child: Column(
                                                    mainAxisAlignment:
                                                        MainAxisAlignment
                                                            .center,
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      Text(
                                                        id,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: TextStyle(
                                                          color: p.text,
                                                          fontSize: 15,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                        ),
                                                      ),
                                                      const SizedBox(height: 3),
                                                      Text(
                                                        fileCount == null
                                                            ? (isOnline
                                                                  ? context
                                                                        .l10n
                                                                        .remote
                                                                  : _countFailures
                                                                        .contains(
                                                                          id,
                                                                        )
                                                                  ? context
                                                                        .l10n
                                                                        .lyricsLibraryPageBuildText5
                                                                  : context
                                                                        .l10n
                                                                        .lyricsLibraryPageBuildText4)
                                                            : context
                                                                  .l10n
                                                                  .lyricsLibraryPageBuildText10(
                                                                    (fileCount)
                                                                        .toString(),
                                                                    (isOnline
                                                                            ? context
                                                                                  .l10n
                                                                                  .remote
                                                                            : context.l10n.lyricsLibraryPageBuildText7(
                                                                                (directoryCount).toString(),
                                                                              ))
                                                                        .toString(),
                                                                  ),
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: TextStyle(
                                                          color: p.muted,
                                                          fontSize: 11,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                if (isAi ||
                                                    isOnline ||
                                                    isTranslated)
                                                  Column(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      if (isTranslated)
                                                        _sourceBadge(
                                                          'TL',
                                                          p.accent,
                                                        )
                                                      else if (isAi)
                                                        _sourceBadge(
                                                          'AI',
                                                          p.accent,
                                                        ),
                                                      if (isOnline &&
                                                          !isTranslated) ...[
                                                        if (isAi)
                                                          const SizedBox(
                                                            height: 3,
                                                          ),
                                                        _sourceBadge(
                                                          context.l10n.online,
                                                          p.orange,
                                                        ),
                                                      ],
                                                    ],
                                                  ),
                                              ],
                                            ),
                                          ),
                                        ),
                                        if (_selecting)
                                          Positioned(
                                            top: 6,
                                            right: 6,
                                            child: Checkbox(
                                              value: _selected.contains(id),
                                              onChanged: (_) =>
                                                  _toggleSelection(id),
                                            ),
                                          ),
                                      ],
                                    );
                                  },
                                ),
                              );
                            },
                          ),
                  ),
                  ),
                  const Positioned(
                    top: 4,
                    left: 0,
                    right: 0,
                    child: TopFadeOverlay(height: 16),
                  ),
                  Positioned(
                    top: 4,
                    left: 0,
                    right: 0,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
                      child: OverflowBar(
                        alignment: MainAxisAlignment.spaceBetween,
                        overflowAlignment: OverflowBarAlignment.end,
                        spacing: 8,
                        overflowSpacing: 8,
                        children: [
                          Wrap(
                            spacing: 8,
                            children: [
                              Pill(
                                label: context.l10n.local,
                                selected: _source == 'local',
                                floating: true,
                                onTap: () => _changeSource('local'),
                              ),
                              Pill(
                                label: context.l10n.online,
                                selected: _source == 'remote',
                                floating: true,
                                onTap: () => _changeSource('remote'),
                              ),
                            ],
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1,
                            ),
                            decoration: floatingControlDecoration(
                              p,
                              Theme.of(context).brightness,
                            ),
                            child: Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                _typeCheckbox(
                                  p,
                                  label: context.l10n.lyricsLibraryTlLyrics,
                                  translated: true,
                                  value: _tlOnly,
                                ),
                                _typeCheckbox(
                                  p,
                                  label: context.l10n.widgetsBuildBuilder,
                                  translated: false,
                                  value: _aiOnly,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (_loadingMore)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
          ],
        ),
    );
  }

  Widget _typeCheckbox(
    Palette p, {
    required String label,
    required bool translated,
    required bool value,
  }) {
    void update(bool next) =>
        _setTypeFilter(translated: translated, value: next);
    return MergeSemantics(
      child: InkWell(
        onTap: () => update(!value),
        borderRadius: BorderRadius.circular(8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Checkbox(
              value: value,
              onChanged: (_) => update(!value),
              activeColor: p.accent,
              visualDensity: VisualDensity.compact,
            ),
            Text(label, style: TextStyle(fontSize: 12.5, color: p.muted)),
          ],
        ),
      ),
    );
  }

  Widget _sourceBadge(String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .14),
      borderRadius: BorderRadius.circular(5),
    ),
    child: Text(
      label,
      style: TextStyle(color: color, fontSize: 10, fontWeight: FontWeight.w800),
    ),
  );

  Widget _searchField(Palette p) {
    return AnimatedContainer(
      duration: AppMotion.duration(context, AppMotion.short),
      height: 46,
      padding: const EdgeInsets.only(left: 13, right: 8),
      decoration: BoxDecoration(
        color: p.surface,
        border: Border.all(color: p.accent),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .24),
            blurRadius: 32,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      child: Row(
        children: [
          Icon(Icons.search, size: 19, color: p.dim),
          const SizedBox(width: 9),
          Expanded(
            child: TextField(
              controller: _search,
              focusNode: _searchFocus,
              autofocus: true,
              style: TextStyle(fontSize: 14, color: p.text),
              decoration: InputDecoration(
                hintText: context.l10n.lyricsLibraryPageSearchFieldHintText,
                hintStyle: TextStyle(fontSize: 14, color: p.dim),
                border: InputBorder.none,
                isDense: true,
              ),
              onChanged: (_) => _onSearchChanged(),
            ),
          ),
          if (_search.text.isNotEmpty)
            GestureDetector(
              onTap: () {
                _search.clear();
                _onSearchChanged();
              },
              child: Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  color: p.surface3,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.close, size: 13, color: Colors.white70),
              ),
            ),
        ],
      ),
    );
  }
}
