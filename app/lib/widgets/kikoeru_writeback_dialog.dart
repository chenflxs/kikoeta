import 'package:flutter/material.dart';

import '../l10n/strings.dart';
import '../l10n/writeback_strings.dart';
import '../services/kikoeru_writeback_access.dart';
import '../services/kikoeru_lyrics_writeback.dart';
import '../ui/interaction/smooth_scroll.dart';
import '../ui/theme/app_theme.dart';

class KikoeruWritebackItem {
  final String trackPath;
  final String defaultDir;
  final String defaultFileName;

  const KikoeruWritebackItem({
    required this.trackPath,
    required this.defaultDir,
    required this.defaultFileName,
  });
}

class KikoeruWritebackFileTarget {
  final String trackPath;
  final String targetDir;
  final String fileName;

  const KikoeruWritebackFileTarget({
    required this.trackPath,
    required this.targetDir,
    required this.fileName,
  });
}

class KikoeruWritebackPlan {
  final KikoeruWritebackConflictStrategy onConflict;
  final List<KikoeruWritebackFileTarget> targets;
  final Set<String> existingDirs;

  const KikoeruWritebackPlan({
    required this.onConflict,
    required this.targets,
    required this.existingDirs,
  });
}

Future<KikoeruWritebackPlan?> showKikoeruWritebackDialog(
  BuildContext context, {
  required String workLabel,
  required String workTitle,
  required int workId,
  required KikoeruLyricsWriteback writer,
  required List<KikoeruWritebackItem> items,
  KikoeruWritebackConflictStrategy initialConflict =
      KikoeruWritebackConflictStrategy.rename,
  bool allowSkip = false,
}) => showDialog<KikoeruWritebackPlan>(
  context: context,
  builder: (_) => KikoeruWritebackDialog(
    workLabel: workLabel,
    workTitle: workTitle,
    workId: workId,
    writer: writer,
    items: items,
    initialConflict: initialConflict,
    allowSkip: allowSkip,
  ),
);

class KikoeruWritebackDialog extends StatefulWidget {
  final String workLabel;
  final String workTitle;
  final int workId;
  final KikoeruLyricsWriteback writer;
  final List<KikoeruWritebackItem> items;
  final KikoeruWritebackConflictStrategy initialConflict;
  final bool allowSkip;

  const KikoeruWritebackDialog({
    super.key,
    required this.workLabel,
    required this.workTitle,
    required this.workId,
    required this.writer,
    required this.items,
    this.initialConflict = KikoeruWritebackConflictStrategy.rename,
    this.allowSkip = false,
  });

  @override
  State<KikoeruWritebackDialog> createState() =>
      _KikoeruWritebackDialogState();
}

class _KikoeruWritebackDialogState extends State<KikoeruWritebackDialog> {
  bool _loading = true;
  KikoeruWritebackStatus _status = KikoeruWritebackStatus.unknown;
  String? _errorDetail;
  KikoeruWorkFilesTree? _tree;
  bool _useUnifiedDir = false;
  late final TextEditingController _dirController;
  late final List<TextEditingController> _fileControllers;
  late KikoeruWritebackConflictStrategy _onConflict;

  bool get _hasMultipleDirs {
    if (widget.items.length <= 1) return false;
    final first = widget.items.first.defaultDir;
    return widget.items.any((item) => item.defaultDir != first);
  }

  Palette get _p => Theme.of(context).brightness == Brightness.dark
      ? AppColors.dark
      : AppColors.light;

  @override
  void initState() {
    super.initState();
    final initialDir = widget.items.isNotEmpty
        ? widget.items.first.defaultDir
        : '';
    _dirController = TextEditingController(text: initialDir)
      ..addListener(_onFormChanged);
    _fileControllers = [
      for (final item in widget.items)
        TextEditingController(text: item.defaultFileName)
          ..addListener(_onFormChanged),
    ];
    _useUnifiedDir = !_hasMultipleDirs;
    _onConflict = widget.initialConflict;
    _load();
  }

  @override
  void dispose() {
    _dirController.removeListener(_onFormChanged);
    _dirController.dispose();
    for (final ctrl in _fileControllers) {
      ctrl.removeListener(_onFormChanged);
      ctrl.dispose();
    }
    super.dispose();
  }

  void _onFormChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _errorDetail = null;
      _tree = null;
      _status = KikoeruWritebackStatus.unknown;
    });
    final capStatus = await widget.writer.checkCapability(forceRefresh: true);
    if (!mounted) return;
    if (capStatus != KikoeruWritebackStatus.allowed) {
      setState(() {
        _loading = false;
        _status = capStatus;
        _errorDetail = widget.writer.lastErrorMessage;
      });
      return;
    }
    final tree = await widget.writer.fetchTree(widget.workId);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _tree = tree;
      _status = widget.writer.status;
      _errorDetail = widget.writer.lastErrorMessage;
    });
  }

  String _effectiveDirFor(int index) {
    if (!_hasMultipleDirs || _useUnifiedDir) {
      return _dirController.text;
    }
    return widget.items[index].defaultDir;
  }

  bool get _hasNewDir {
    final tree = _tree;
    if (tree == null) return false;
    final existing = tree.existingDirectories;
    if (!_hasMultipleDirs || _useUnifiedDir) {
      final dir = normalizeRelativeDir(_dirController.text);
      return dir != null && dir.isNotEmpty && !existing.contains(dir);
    }
    for (final item in widget.items) {
      final dir = normalizeRelativeDir(item.defaultDir);
      if (dir != null && dir.isNotEmpty && !existing.contains(dir)) {
        return true;
      }
    }
    return false;
  }

  String? _validationError(BuildContext context) {
    final l10n = context.l10n;
    if (!_hasMultipleDirs || _useUnifiedDir) {
      if (normalizeRelativeDir(_dirController.text) == null) {
        return l10n.writebackInvalidPath;
      }
    } else {
      for (final item in widget.items) {
        if (normalizeRelativeDir(item.defaultDir) == null) {
          return l10n.writebackInvalidPath;
        }
      }
    }
    for (final ctrl in _fileControllers) {
      if (validateFileName(ctrl.text) == null) {
        return l10n.writebackInvalidFileName;
      }
    }
    return null;
  }

  bool get _canSubmit {
    final tree = _tree;
    if (_loading || tree == null || !tree.writable) return false;
    if (widget.items.isEmpty) return false;
    return _validationError(context) == null;
  }

  void _submit() {
    final tree = _tree;
    if (!_canSubmit || tree == null) return;
    final targets = <KikoeruWritebackFileTarget>[];
    for (var i = 0; i < widget.items.length; i++) {
      final dir = normalizeRelativeDir(_effectiveDirFor(i))!;
      final fileName = validateFileName(_fileControllers[i].text)!;
      targets.add(
        KikoeruWritebackFileTarget(
          trackPath: widget.items[i].trackPath,
          targetDir: dir,
          fileName: fileName,
        ),
      );
    }
    Navigator.pop(
      context,
      KikoeruWritebackPlan(
        onConflict: _onConflict,
        targets: targets,
        existingDirs: tree.existingDirectories,
      ),
    );
  }

  InputDecoration _inputDecoration({String? hintText}) => InputDecoration(
    hintText: hintText,
    isDense: true,
    hintStyle: TextStyle(fontFamily: kAppFontFamily, fontSize: 12.5, color: _p.dim),
    filled: true,
    fillColor: _p.surface2,
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: _p.line),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: _p.line),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: _p.accent),
    ),
    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
  );

  Widget _buildBanner({
    required IconData icon,
    required Color color,
    required String title,
    String? detail,
    Widget? action,
  }) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: color.withValues(alpha: 0.3)),
    ),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontFamily: kAppFontFamily,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: _p.text,
                ),
              ),
              if (detail != null && detail.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  detail,
                  style: TextStyle(
                    fontFamily: kAppFontFamily,
                    fontSize: 12,
                    color: _p.muted,
                  ),
                ),
              ],
              if (action != null) ...[
                const SizedBox(height: 8),
                action,
              ],
            ],
          ),
        ),
      ],
    ),
  );

  Widget _buildDirPicker(KikoeruWorkFilesTree tree) {
    final l10n = context.l10n;
    final dirs = tree.directoryPaths;
    final currentDir = normalizeRelativeDir(_dirController.text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.writebackTargetDirLabel,
          style: TextStyle(
            fontFamily: kAppFontFamily,
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: _p.muted,
          ),
        ),
        const SizedBox(height: 6),
        if (_hasMultipleDirs) ...[
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ChoiceChip(
                label: Text(
                  l10n.writebackDirModeTrack,
                  style: const TextStyle(fontFamily: kAppFontFamily, fontSize: 12),
                ),
                selected: !_useUnifiedDir,
                onSelected: (_) => setState(() => _useUnifiedDir = false),
              ),
              ChoiceChip(
                label: Text(
                  l10n.writebackDirModeCustom,
                  style: const TextStyle(fontFamily: kAppFontFamily, fontSize: 12),
                ),
                selected: _useUnifiedDir,
                onSelected: (_) => setState(() => _useUnifiedDir = true),
              ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        if (!_hasMultipleDirs || _useUnifiedDir) ...[
          TextField(
            key: const Key('writeback_dir_input'),
            controller: _dirController,
            style: TextStyle(
              fontFamily: kAppFontFamily,
              fontSize: 13,
              color: _p.text,
            ),
            decoration: _inputDecoration(hintText: l10n.writebackTargetDirHint),
          ),
          const SizedBox(height: 6),
          Container(
            constraints: const BoxConstraints(maxHeight: 150),
            decoration: BoxDecoration(
              color: _p.surface2,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: _p.line),
            ),
            child: SmoothSingleChildScrollView(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final dir in dirs)
                    _buildDirRow(dir, selected: currentDir == dir),
                ],
              ),
            ),
          ),
        ],
        if (_hasNewDir) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              Icon(Icons.create_new_folder_outlined, size: 15, color: _p.accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  l10n.writebackWillCreateDir,
                  style: TextStyle(
                    fontFamily: kAppFontFamily,
                    fontSize: 11.5,
                    color: _p.accent,
                  ),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildDirRow(String dir, {required bool selected}) {
    final l10n = context.l10n;
    final depth = dir.isEmpty ? 0 : dir.split('/').length.clamp(0, 6);
    final label = dir.isEmpty ? l10n.writebackRootDir : dir.split('/').last;
    return InkWell(
      onTap: () {
        _dirController.text = dir;
        _dirController.selection = TextSelection.collapsed(offset: dir.length);
      },
      child: Container(
        padding: EdgeInsets.fromLTRB(10.0 + depth * 12.0, 6, 10, 6),
        color: selected ? _p.accent.withValues(alpha: 0.12) : null,
        child: Row(
          children: [
            Icon(
              selected ? Icons.folder_open : Icons.folder_outlined,
              size: 16,
              color: selected ? _p.accent : _p.muted,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: kAppFontFamily,
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: selected ? _p.accent : _p.text,
                ),
              ),
            ),
            if (dir.isNotEmpty) ...[
              const SizedBox(width: 12),
              Flexible(
                child: Text(
                  dir,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: TextStyle(
                    fontFamily: kAppFontFamily,
                    fontSize: 11,
                    color: _p.dim,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildFileNames() {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.writebackFileNameLabel,
          style: TextStyle(
            fontFamily: kAppFontFamily,
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: _p.muted,
          ),
        ),
        const SizedBox(height: 6),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 200),
          child: SmoothSingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < widget.items.length; i++) ...[
                  if (i > 0) const SizedBox(height: 10),
                  if (widget.items.length > 1)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        widget.items[i].trackPath,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: kAppFontFamily,
                          fontSize: 11,
                          color: _p.dim,
                        ),
                      ),
                    ),
                  TextField(
                    key: Key('writeback_file_input_$i'),
                    controller: _fileControllers[i],
                    style: TextStyle(
                      fontFamily: kAppFontFamily,
                      fontSize: 13,
                      color: _p.text,
                    ),
                    decoration: _inputDecoration(hintText: 'track.lrc'),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(
                      _previewPath(i),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: kAppFontFamily,
                        fontSize: 11,
                        color: _p.muted,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  String _previewPath(int index) {
    final dir = normalizeRelativeDir(_effectiveDirFor(index));
    final fileName = validateFileName(_fileControllers[index].text);
    if (dir == null || fileName == null) return '';
    return joinWorkRelativePath(dir, fileName);
  }

  Widget _buildConflictStrategy() {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l10n.writebackConflictStrategyLabel,
          style: TextStyle(
            fontFamily: kAppFontFamily,
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: _p.muted,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            ChoiceChip(
              key: const Key('writeback_conflict_rename'),
              label: Text(
                l10n.writebackConflictRename,
                style: const TextStyle(fontFamily: kAppFontFamily, fontSize: 12),
              ),
              selected: _onConflict == KikoeruWritebackConflictStrategy.rename,
              onSelected: (_) => setState(
                () => _onConflict = KikoeruWritebackConflictStrategy.rename,
              ),
            ),
            ChoiceChip(
              key: const Key('writeback_conflict_overwrite'),
              label: Text(
                l10n.writebackConflictOverwrite,
                style: const TextStyle(fontFamily: kAppFontFamily, fontSize: 12),
              ),
              selected:
                  _onConflict == KikoeruWritebackConflictStrategy.overwrite,
              onSelected: (_) => setState(
                () => _onConflict = KikoeruWritebackConflictStrategy.overwrite,
              ),
            ),
            ChoiceChip(
              key: const Key('writeback_conflict_error'),
              label: Text(
                l10n.writebackConflictError,
                style: const TextStyle(fontFamily: kAppFontFamily, fontSize: 12),
              ),
              selected: _onConflict == KikoeruWritebackConflictStrategy.error,
              onSelected: (_) => setState(
                () => _onConflict = KikoeruWritebackConflictStrategy.error,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildBody(BuildContext context) {
    final l10n = context.l10n;
    if (_loading) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox.square(
              dimension: 24,
              child: CircularProgressIndicator(strokeWidth: 2.2),
            ),
            const SizedBox(height: 12),
            Text(
              l10n.writebackLoadingTree,
              style: TextStyle(
                fontFamily: kAppFontFamily,
                fontSize: 12.5,
                color: _p.muted,
              ),
            ),
          ],
        ),
      );
    }

    final tree = _tree;
    if (tree == null) {
      return _buildBanner(
        icon: Icons.error_outline,
        color: _status == KikoeruWritebackStatus.unsupported
            ? _p.muted
            : _p.red,
        title: _status.label(l10n),
        detail: _errorDetail,
        action: _status == KikoeruWritebackStatus.unsupported
            ? null
            : OutlinedButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh, size: 16),
                label: Text(
                  l10n.retry,
                  style: const TextStyle(
                    fontFamily: kAppFontFamily,
                    fontSize: 12,
                  ),
                ),
              ),
      );
    }

    if (!tree.writable) {
      return _buildBanner(
        icon: Icons.cloud_off_outlined,
        color: _p.orange,
        title: l10n.writebackRemoteReadonly,
        detail: l10n.writebackRemoteReadonlyHint,
      );
    }

    final validationError = _validationError(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildDirPicker(tree),
        const SizedBox(height: 14),
        _buildFileNames(),
        const SizedBox(height: 14),
        _buildConflictStrategy(),
        if (validationError != null) ...[
          const SizedBox(height: 10),
          Text(
            validationError,
            style: TextStyle(
              fontFamily: kAppFontFamily,
              fontSize: 12,
              color: _p.red,
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      backgroundColor: _p.surface,
      constraints: const BoxConstraints(minWidth: 320, maxWidth: 540),
      scrollable: true,
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            l10n.writebackDialogTitle,
            style: TextStyle(
              fontFamily: kAppFontFamily,
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: _p.text,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            widget.workTitle.isEmpty
                ? widget.workLabel
                : '${widget.workLabel} · ${widget.workTitle}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: kAppFontFamily,
              fontSize: 12,
              fontWeight: FontWeight.w400,
              color: _p.muted,
            ),
          ),
        ],
      ),
      content: _buildBody(context),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(
            widget.allowSkip ? l10n.cacheWritebackLocalOnly : l10n.cancel,
            style: const TextStyle(fontFamily: kAppFontFamily),
          ),
        ),
        FilledButton(
          key: const Key('writeback_confirm_button'),
          style: FilledButton.styleFrom(
            backgroundColor: _p.accent,
            foregroundColor: Colors.white,
            textStyle: const TextStyle(
              fontFamily: kAppFontFamily,
              fontWeight: FontWeight.w600,
            ),
          ),
          onPressed: _canSubmit ? _submit : null,
          child: Text(l10n.writebackConfirm),
        ),
      ],
    );
  }
}

Future<WritebackDefaultLocation?> showWritebackLocationDialog(
  BuildContext context, {
  required WritebackDefaultLocation initial,
}) => showDialog<WritebackDefaultLocation>(
  context: context,
  builder: (_) => WritebackLocationDialog(initial: initial),
);

class WritebackLocationDialog extends StatefulWidget {
  final WritebackDefaultLocation initial;

  const WritebackLocationDialog({super.key, required this.initial});

  @override
  State<WritebackLocationDialog> createState() =>
      _WritebackLocationDialogState();
}

class _WritebackLocationDialogState extends State<WritebackLocationDialog> {
  late WritebackLocationMode _mode;
  late WritebackCustomPathBase _customBase;
  late final TextEditingController _folderController;

  Palette get _p => Theme.of(context).brightness == Brightness.dark
      ? AppColors.dark
      : AppColors.light;

  @override
  void initState() {
    super.initState();
    _mode = widget.initial.mode;
    _customBase = widget.initial.customBase;
    _folderController = TextEditingController(text: widget.initial.customFolder)
      ..addListener(_onChanged);
  }

  @override
  void dispose() {
    _folderController.removeListener(_onChanged);
    _folderController.dispose();
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  String? _validationError(BuildContext context) {
    if (_mode != WritebackLocationMode.custom) return null;
    final raw = _folderController.text.trim();
    if (raw.isEmpty) return context.l10n.writebackCustomFolderEmpty;
    if (normalizeRelativeDir(raw) == null) {
      return context.l10n.writebackInvalidPath;
    }
    return null;
  }

  String? _previewText(BuildContext context) {
    if (_mode != WritebackLocationMode.custom) return null;
    final normalized = normalizeRelativeDir(_folderController.text.trim());
    if (normalized == null || normalized.isEmpty) return null;
    final l10n = context.l10n;
    return _customBase == WritebackCustomPathBase.workRoot
        ? l10n.writebackLocationPreviewWorkRoot(normalized)
        : l10n.writebackLocationPreviewMediaDir(normalized);
  }

  void _submit() {
    if (_validationError(context) != null) return;
    final folder = _mode == WritebackLocationMode.custom
        ? (normalizeRelativeDir(_folderController.text.trim()) ?? '')
        : widget.initial.customFolder;
    Navigator.pop(
      context,
      WritebackDefaultLocation(
        mode: _mode,
        customBase: _customBase,
        customFolder: folder,
      ),
    );
  }

  Widget _optionCard({
    required Key key,
    required WritebackLocationMode mode,
    required IconData icon,
    required String title,
    required String subtitle,
    Widget? extra,
  }) {
    final selected = _mode == mode;
    return Material(
      color: selected ? _p.accent.withValues(alpha: 0.08) : _p.surface2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: selected ? _p.accent : _p.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: key,
        onTap: () => setState(() => _mode = mode),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    selected
                        ? Icons.radio_button_checked
                        : Icons.radio_button_off,
                    size: 18,
                    color: selected ? _p.accent : _p.muted,
                  ),
                  const SizedBox(width: 10),
                  Icon(
                    icon,
                    size: 18,
                    color: selected ? _p.accent : _p.muted,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontFamily: kAppFontFamily,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: _p.text,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: TextStyle(
                            fontFamily: kAppFontFamily,
                            fontSize: 11.5,
                            height: 1.35,
                            color: _p.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (extra != null) ...[
                const SizedBox(height: 10),
                extra,
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCustomEditor(BuildContext context) {
    final l10n = context.l10n;
    final error = _validationError(context);
    final preview = _previewText(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            ChoiceChip(
              key: const Key('writeback_custom_base_root'),
              label: Text(
                l10n.writebackCustomPathAbsolute,
                style: const TextStyle(fontFamily: kAppFontFamily, fontSize: 12),
              ),
              selected: _customBase == WritebackCustomPathBase.workRoot,
              onSelected: (_) => setState(
                () => _customBase = WritebackCustomPathBase.workRoot,
              ),
            ),
            ChoiceChip(
              key: const Key('writeback_custom_base_media'),
              label: Text(
                l10n.writebackCustomPathRelative,
                style: const TextStyle(fontFamily: kAppFontFamily, fontSize: 12),
              ),
              selected: _customBase == WritebackCustomPathBase.mediaDir,
              onSelected: (_) => setState(
                () => _customBase = WritebackCustomPathBase.mediaDir,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          l10n.writebackCustomFolderLabel,
          style: TextStyle(
            fontFamily: kAppFontFamily,
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: _p.muted,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          key: const Key('writeback_custom_folder_input'),
          controller: _folderController,
          style: TextStyle(
            fontFamily: kAppFontFamily,
            fontSize: 13,
            color: _p.text,
          ),
          decoration: InputDecoration(
            hintText: l10n.writebackCustomFolderHint,
            isDense: true,
            hintStyle: TextStyle(
              fontFamily: kAppFontFamily,
              fontSize: 12.5,
              color: _p.dim,
            ),
            filled: true,
            fillColor: _p.surface,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: _p.line),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: _p.line),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: _p.accent),
            ),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 9,
            ),
          ),
        ),
        if (error != null) ...[
          const SizedBox(height: 6),
          Text(
            error,
            style: TextStyle(
              fontFamily: kAppFontFamily,
              fontSize: 11.5,
              color: _p.red,
            ),
          ),
        ] else if (preview != null) ...[
          const SizedBox(height: 6),
          Text(
            preview,
            style: TextStyle(
              fontFamily: kAppFontFamily,
              fontSize: 11.5,
              color: _p.accent,
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final canConfirm = _validationError(context) == null;
    return AlertDialog(
      backgroundColor: _p.surface,
      constraints: const BoxConstraints(minWidth: 320, maxWidth: 460),
      scrollable: true,
      title: Text(
        l10n.writebackLocationDialogTitle,
        style: TextStyle(
          fontFamily: kAppFontFamily,
          fontSize: 16,
          fontWeight: FontWeight.w700,
          color: _p.text,
        ),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _optionCard(
            key: const Key('writeback_loc_kikoeta'),
            mode: WritebackLocationMode.kikoetaLrc,
            icon: Icons.folder_special_outlined,
            title: l10n.writebackLocationKikoetaLrc,
            subtitle: l10n.writebackLocationKikoetaLrcHint,
          ),
          const SizedBox(height: 8),
          _optionCard(
            key: const Key('writeback_loc_media'),
            mode: WritebackLocationMode.mediaDir,
            icon: Icons.audio_file_outlined,
            title: l10n.writebackLocationMediaDir,
            subtitle: l10n.writebackLocationMediaDirHint,
          ),
          const SizedBox(height: 8),
          _optionCard(
            key: const Key('writeback_loc_custom'),
            mode: WritebackLocationMode.custom,
            icon: Icons.drive_file_move_outlined,
            title: l10n.writebackLocationCustom,
            subtitle: l10n.writebackLocationCustomHint,
            extra: _mode == WritebackLocationMode.custom
                ? _buildCustomEditor(context)
                : null,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(
            l10n.cancel,
            style: const TextStyle(fontFamily: kAppFontFamily),
          ),
        ),
        FilledButton(
          key: const Key('writeback_loc_confirm'),
          style: FilledButton.styleFrom(
            backgroundColor: _p.accent,
            foregroundColor: Colors.white,
            textStyle: const TextStyle(
              fontFamily: kAppFontFamily,
              fontWeight: FontWeight.w600,
            ),
          ),
          onPressed: canConfirm ? _submit : null,
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

Future<KikoeruWritebackConflictStrategy?> showWritebackConflictDialog(
  BuildContext context, {
  required KikoeruWritebackConflictStrategy initial,
}) => showDialog<KikoeruWritebackConflictStrategy>(
  context: context,
  builder: (_) => WritebackConflictDialog(initial: initial),
);

class WritebackConflictDialog extends StatefulWidget {
  final KikoeruWritebackConflictStrategy initial;

  const WritebackConflictDialog({super.key, required this.initial});

  @override
  State<WritebackConflictDialog> createState() =>
      _WritebackConflictDialogState();
}

class _WritebackConflictDialogState extends State<WritebackConflictDialog> {
  late KikoeruWritebackConflictStrategy _strategy;

  Palette get _p => Theme.of(context).brightness == Brightness.dark
      ? AppColors.dark
      : AppColors.light;

  @override
  void initState() {
    super.initState();
    _strategy = widget.initial;
  }

  Widget _optionCard({
    required Key key,
    required KikoeruWritebackConflictStrategy strategy,
    required IconData icon,
    required String title,
  }) {
    final selected = _strategy == strategy;
    return Material(
      color: selected ? _p.accent.withValues(alpha: 0.08) : _p.surface2,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: selected ? _p.accent : _p.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: key,
        onTap: () => setState(() => _strategy = strategy),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked
                    : Icons.radio_button_off,
                size: 18,
                color: selected ? _p.accent : _p.muted,
              ),
              const SizedBox(width: 10),
              Icon(icon, size: 18, color: selected ? _p.accent : _p.muted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontFamily: kAppFontFamily,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: _p.text,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      backgroundColor: _p.surface,
      constraints: const BoxConstraints(minWidth: 320, maxWidth: 420),
      scrollable: true,
      title: Text(
        l10n.writebackConflictStrategyLabel,
        style: TextStyle(
          fontFamily: kAppFontFamily,
          fontSize: 16,
          fontWeight: FontWeight.w700,
          color: _p.text,
        ),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _optionCard(
            key: const Key('writeback_conflict_opt_rename'),
            strategy: KikoeruWritebackConflictStrategy.rename,
            icon: Icons.drive_file_rename_outline,
            title: l10n.writebackConflictRename,
          ),
          const SizedBox(height: 8),
          _optionCard(
            key: const Key('writeback_conflict_opt_overwrite'),
            strategy: KikoeruWritebackConflictStrategy.overwrite,
            icon: Icons.find_replace_outlined,
            title: l10n.writebackConflictOverwrite,
          ),
          const SizedBox(height: 8),
          _optionCard(
            key: const Key('writeback_conflict_opt_error'),
            strategy: KikoeruWritebackConflictStrategy.error,
            icon: Icons.error_outline,
            title: l10n.writebackConflictError,
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(
            l10n.cancel,
            style: const TextStyle(fontFamily: kAppFontFamily),
          ),
        ),
        FilledButton(
          key: const Key('writeback_conflict_confirm'),
          style: FilledButton.styleFrom(
            backgroundColor: _p.accent,
            foregroundColor: Colors.white,
            textStyle: const TextStyle(
              fontFamily: kAppFontFamily,
              fontWeight: FontWeight.w600,
            ),
          ),
          onPressed: () => Navigator.pop(context, _strategy),
          child: Text(l10n.save),
        ),
      ],
    );
  }
}
