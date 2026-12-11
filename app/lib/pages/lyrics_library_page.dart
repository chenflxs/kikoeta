import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/lyrics_folder_import.dart';
import '../services/lyrics_library_remote_client.dart';
import '../services/lyrics_library_service.dart';
import '../smooth_scroll.dart';
import '../subpage_swipe.dart';
import '../theme.dart';
import '../widgets.dart';
import '../widgets/dropdown_menu.dart';
import '../l10n/strings.dart';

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
      body: SubpageSwipe(
        index: _source == 'local' ? 0 : 1,
        count: 2,
        onChanged: (index) => _changeSource(index == 0 ? 'local' : 'remote'),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: OverflowBar(
                alignment: MainAxisAlignment.spaceBetween,
                overflowAlignment: OverflowBarAlignment.end,
                children: [
                  Wrap(
                    spacing: 8,
                    children: [
                      Pill(
                        label: context.l10n.local,
                        selected: _source == 'local',
                        onTap: () => _changeSource('local'),
                      ),
                      Pill(
                        label: context.l10n.online,
                        selected: _source == 'remote',
                        onTap: () => _changeSource('remote'),
                      ),
                    ],
                  ),
                  Wrap(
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
                ],
              ),
            ),
            if (_searching)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: _searchField(p),
              ),
            Expanded(
              child: cards.isEmpty
                  ? Center(
                      child: _loading
                          ? const CircularProgressIndicator()
                          : Text(
                              _hasTypeFilter || _search.text.trim().isNotEmpty
                                  ? context.l10n.homePageEmptyHintText4
                                  : _source == 'remote'
                                  ? context.l10n.lyricsLibraryPageBuildText9
                                  : context.l10n.lyricsLibraryPageBuildText6,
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
                                notification.metrics.maxScrollExtent - 240) {
                              _loadNextBatch(cards);
                            }
                            return false;
                          },
                          child: SmoothGridView.builder(
                            padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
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
                                  !isTranslated && _aiWorkIds.contains(id);
                              final isOnline = _onlineWorkIds.contains(id);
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
                                    borderRadius: BorderRadius.circular(8),
                                    child: Container(
                                      padding: const EdgeInsets.fromLTRB(
                                        12,
                                        10,
                                        10,
                                        10,
                                      ),
                                      decoration: BoxDecoration(
                                        color: p.surface2,
                                        border: Border.all(color: p.border),
                                        borderRadius: BorderRadius.circular(8),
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
                                                  BorderRadius.circular(8),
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
                                                  MainAxisAlignment.center,
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  id,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    color: p.text,
                                                    fontSize: 15,
                                                    fontWeight: FontWeight.w700,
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
                                                                  .contains(id)
                                                            ? context
                                                                  .l10n
                                                                  .lyricsLibraryPageBuildText5
                                                            : context
                                                                  .l10n
                                                                  .lyricsLibraryPageBuildText4)
                                                      : context.l10n.lyricsLibraryPageBuildText10(
                                                          (fileCount)
                                                              .toString(),
                                                          (isOnline
                                                                  ? context
                                                                        .l10n
                                                                        .remote
                                                                  : context.l10n.lyricsLibraryPageBuildText7(
                                                                      (directoryCount)
                                                                          .toString(),
                                                                    ))
                                                              .toString(),
                                                        ),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    color: p.muted,
                                                    fontSize: 11,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          if (isAi || isOnline || isTranslated)
                                            Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                if (isTranslated)
                                                  _sourceBadge('TL', p.accent)
                                                else if (isAi)
                                                  _sourceBadge('AI', p.accent),
                                                if (isOnline &&
                                                    !isTranslated) ...[
                                                  if (isAi)
                                                    const SizedBox(height: 3),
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
                                        onChanged: (_) => _toggleSelection(id),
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
      duration: const Duration(milliseconds: 180),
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

enum _RemoteSourceMenuAction { copyUrl, moveUp, moveDown }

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
                        duration: const Duration(milliseconds: 240),
                        curve: Curves.easeOut,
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

class _RemoteTokenEditDialog extends StatefulWidget {
  final String url;
  final String initialToken;

  const _RemoteTokenEditDialog({required this.url, required this.initialToken});

  @override
  State<_RemoteTokenEditDialog> createState() => _RemoteTokenEditDialogState();
}

class _RemoteTokenEditDialogState extends State<_RemoteTokenEditDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialToken,
  );
  bool _obscure = true;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit({required bool refresh}) =>
      Navigator.pop(context, (token: _controller.text, refresh: refresh));

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final l10n = context.l10n;
    return Dialog(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: p.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.lyricsLibraryRemoteTokenEditTitle,
                style: TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                  color: p.text,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                widget.url,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: p.muted),
              ),
              const SizedBox(height: 14),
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
                controller: _controller,
                autofocus: true,
                obscureText: _obscure,
                enableSuggestions: false,
                autocorrect: false,
                textInputAction: TextInputAction.done,
                style: TextStyle(fontSize: 13, color: p.text),
                decoration: InputDecoration(
                  hintText: l10n.lyricsLibraryRemoteTokenEditHint,
                  hintStyle: TextStyle(fontSize: 12.5, color: p.dim),
                  filled: true,
                  fillColor: p.surface2,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 11,
                  ),
                  suffixIcon: IconButton(
                    tooltip: _obscure
                        ? l10n.lyricsLibraryRemoteShowToken
                        : l10n.lyricsLibraryRemoteHideToken,
                    onPressed: () => setState(() => _obscure = !_obscure),
                    icon: Icon(
                      _obscure
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 18,
                      color: p.muted,
                    ),
                  ),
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
                ),
                onSubmitted: (_) => _submit(refresh: true),
              ),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(l10n.cancel),
                  ),
                  OutlinedButton(
                    onPressed: () => _submit(refresh: false),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: p.text,
                      side: BorderSide(color: p.border),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: Text(l10n.save),
                  ),
                  ElevatedButton(
                    onPressed: () => _submit(refresh: true),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: p.accent,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: Text(l10n.lyricsLibraryRemoteTokenSaveAndRefresh),
                  ),
                ],
              ),
            ],
          ),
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
