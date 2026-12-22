import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data.dart';
import '../l10n/strings.dart';
import '../pages/advanced_filter_page.dart';
import '../ui/interaction/smooth_scroll.dart';
import '../ui/motion/app_motion.dart';
import '../ui/primitives/dropdown_menu.dart';
import '../ui/primitives/pill.dart';
import '../ui/theme/app_theme.dart';

/// one 站高级搜索参数。
///
/// 参数名和说明来自 one 站搜索框的高级搜索提示；这里只把文档中的内容
/// 作为联想数据使用，不执行其中任何 HTML 或脚本。
class AdvancedSearchParameter {
  final String token;
  final String description;
  const AdvancedSearchParameter(this.token, this.description);
}

List<AdvancedSearchParameter> get advancedSearchParameters =>
    <AdvancedSearchParameter>[
      AdvancedSearchParameter(
        r'$tag:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter8,
      ),
      AdvancedSearchParameter(
        r'$tagw:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter11,
      ),
      AdvancedSearchParameter(
        r'$circle:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter2,
      ),
      AdvancedSearchParameter(
        r'$va:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter3,
      ),
      AdvancedSearchParameter(
        r'$duration:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter17,
      ),
      AdvancedSearchParameter(
        r'$rate:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter13,
      ),
      AdvancedSearchParameter(
        r'$price:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter15,
      ),
      AdvancedSearchParameter(
        r'$sell:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter14,
      ),
      AdvancedSearchParameter(
        r'$age:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter9,
      ),
      AdvancedSearchParameter(
        r'$lang:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter4,
      ),
      AdvancedSearchParameter(
        r'$-tag:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter5,
      ),
      AdvancedSearchParameter(
        r'$-tagw:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter12,
      ),
      AdvancedSearchParameter(
        r'$-duration:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter16,
      ),
      AdvancedSearchParameter(
        r'$-circle:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter6,
      ),
      AdvancedSearchParameter(
        r'$-va:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter7,
      ),
      AdvancedSearchParameter(
        r'$-age:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter10,
      ),
      AdvancedSearchParameter(
        r'$-lang:',
        appL10n.widgetsAdvancedSearchParametersAdvancedSearchParameter,
      ),
    ];

bool _isSearchTokenSeparator(String value, int index) {
  final code = value.codeUnitAt(index);
  return code == 0x20 || code == 0x09 || code == 0x0A || code == 0x0D;
}

List<AdvancedSearchParameter> advancedSearchParameterSuggestions(
  String value, {
  int? cursor,
}) {
  final end = (cursor ?? value.length).clamp(0, value.length).toInt();
  var start = end - 1;
  while (start >= 0 && !_isSearchTokenSeparator(value, start)) {
    start--;
  }
  final token = value.substring(start + 1, end).toLowerCase();
  if (!token.startsWith(r'$')) return const [];
  return advancedSearchParameters
      .where((item) => item.token.startsWith(token))
      .toList(growable: false);
}

/// 保留内联面板，沿用 RawAutocomplete 的快捷键与高亮通知机制。
class AdvancedSearchAutocomplete extends StatefulWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final bool enabled;
  final ValueChanged<String>? onChanged;
  final Widget Function(
    BuildContext context,
    List<AdvancedSearchParameter> suggestions,
    ValueChanged<AdvancedSearchParameter> onSelected,
  )
  builder;

  const AdvancedSearchAutocomplete({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.builder,
    this.enabled = true,
    this.onChanged,
  });

  @override
  State<AdvancedSearchAutocomplete> createState() =>
      _AdvancedSearchAutocompleteState();
}

class _AdvancedSearchAutocompleteState
    extends State<AdvancedSearchAutocomplete> {
  final _highlightedIndex = ValueNotifier<int>(0);
  bool _dismissed = false;

  List<AdvancedSearchParameter> get _suggestions {
    final value = widget.controller.value;
    if (!widget.enabled ||
        !widget.focusNode.hasFocus ||
        _dismissed ||
        (value.selection.isValid && !value.selection.isCollapsed) ||
        (value.composing.isValid && !value.composing.isCollapsed)) {
      return const [];
    }
    return advancedSearchParameterSuggestions(
      value.text,
      cursor: value.selection.isValid ? value.selection.baseOffset : null,
    );
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_reset);
    widget.focusNode.addListener(_reset);
  }

  @override
  void didUpdateWidget(AdvancedSearchAutocomplete oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_reset);
      widget.controller.addListener(_reset);
      _reset();
    }
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_reset);
      widget.focusNode.addListener(_reset);
      _reset();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_reset);
    widget.focusNode.removeListener(_reset);
    _highlightedIndex.dispose();
    super.dispose();
  }

  void _reset() {
    setState(() => _dismissed = false);
    _highlightedIndex.value = 0;
  }

  void _move(int delta) {
    final suggestions = _suggestions;
    if (suggestions.isEmpty) return;
    _highlightedIndex.value = (_highlightedIndex.value + delta).clamp(
      0,
      suggestions.length - 1,
    );
  }

  void _accept() {
    final suggestions = _suggestions;
    if (suggestions.isNotEmpty) {
      _insert(suggestions[_highlightedIndex.value]);
    }
  }

  void _insert(AdvancedSearchParameter item) {
    final controller = widget.controller;
    final value = controller.value;
    final text = value.text;
    final rawCursor = value.selection.isValid
        ? value.selection.baseOffset
        : text.length;
    final cursor = rawCursor.clamp(0, text.length).toInt();
    var start = cursor - 1;
    while (start >= 0 && !_isSearchTokenSeparator(text, start)) {
      start--;
    }
    final nextText = text.replaceRange(start + 1, cursor, item.token);
    final nextCursor = start + 1 + item.token.length;
    controller.value = value.copyWith(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextCursor),
      composing: TextRange.empty,
    );
    setState(() => _dismissed = true);
    widget.focusNode.requestFocus();
    widget.onChanged?.call(nextText);
  }

  @override
  Widget build(BuildContext context) {
    final suggestions = _suggestions;
    return TextFieldTapRegion(
      child: CallbackShortcuts(
        bindings: suggestions.isEmpty
            ? const {}
            : {
                const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                    _move(-1),
                const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                    _move(1),
                const SingleActivator(LogicalKeyboardKey.enter): _accept,
                const SingleActivator(LogicalKeyboardKey.numpadEnter): _accept,
                const SingleActivator(LogicalKeyboardKey.escape): () =>
                    setState(() => _dismissed = true),
              },
        child: AutocompleteHighlightedOption(
          highlightIndexNotifier: _highlightedIndex,
          child: Builder(
            builder: (context) => widget.builder(context, suggestions, _insert),
          ),
        ),
      ),
    );
  }
}

/// 搜索框中的高级参数联想列表：首页和下载页共用。
class AdvancedSearchSuggestions extends StatefulWidget {
  final List<AdvancedSearchParameter> suggestions;
  final ValueChanged<AdvancedSearchParameter> onSelected;

  const AdvancedSearchSuggestions({
    super.key,
    required this.suggestions,
    required this.onSelected,
  });

  @override
  State<AdvancedSearchSuggestions> createState() =>
      _AdvancedSearchSuggestionsState();
}

class _AdvancedSearchSuggestionsState extends State<AdvancedSearchSuggestions> {
  final _scrollController = ScrollController();
  final _itemKeys = <String, GlobalKey>{};
  int? _lastHighlightedIndex;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _ensureVisible(int index) {
    final token = widget.suggestions[index].token;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_scrollController.hasClients ||
          index != _lastHighlightedIndex ||
          index >= widget.suggestions.length ||
          widget.suggestions[index].token != token) {
        return;
      }
      final itemContext = _itemKeys[token]?.currentContext;
      if (itemContext != null) {
        Scrollable.ensureVisible(itemContext, alignment: 0.5);
      } else {
        // 与 Material Autocomplete 一致：未构建的边界项先滚到列表端点。
        _scrollController.jumpTo(
          index == 0 ? 0 : _scrollController.position.maxScrollExtent,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final suggestions = widget.suggestions;
    if (suggestions.isEmpty) return const SizedBox.shrink();
    final highlightedIndex = AutocompleteHighlightedOption.of(context);
    if (_lastHighlightedIndex != highlightedIndex) {
      _lastHighlightedIndex = highlightedIndex;
      _ensureVisible(highlightedIndex);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
          child: Text(
            context.l10n.widgetsBuildText,
            style: TextStyle(
              fontSize: 11,
              color: p.dim,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 320),
          child: SmoothListView.separated(
            controller: _scrollController,
            shrinkWrap: true,
            itemCount: suggestions.length,
            separatorBuilder: (_, _) => Divider(height: 1, color: p.line),
            itemBuilder: (_, index) {
              final item = suggestions[index];
              return Semantics(
                selected: index == highlightedIndex,
                // 将背景和水波纹画在条目内，避免被搜索栏的不透明背景遮住。
                child: Material(
                  color: index == highlightedIndex
                      ? p.accent.withValues(alpha: .16)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(9),
                  animationDuration: Duration.zero,
                  child: InkWell(
                    key: _itemKeys.putIfAbsent(item.token, () => GlobalKey()),
                    canRequestFocus: false,
                    onTap: () => widget.onSelected(item),
                    borderRadius: BorderRadius.circular(9),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 7,
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 108,
                            child: Text(
                              item.token,
                              style: TextStyle(
                                fontSize: 13,
                                color: p.accent,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              item.description,
                              style: TextStyle(fontSize: 12, color: p.muted),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// 首页搜索栏（输入 + 历史面板 + 筛选按钮）。
/// 由 Shell 渲染在整页遮罩之上，保证展开时仍可交互。
class HomeSearchBar extends StatefulWidget {
  final AppState app;
  const HomeSearchBar({super.key, required this.app});

  @override
  State<HomeSearchBar> createState() => _HomeSearchBarState();
}

class _HomeSearchBarState extends State<HomeSearchBar> {
  final TextEditingController _ctrl = TextEditingController();
  final FocusNode _focus = FocusNode();
  late String _historySig;
  late String _lastSearchQuery;

  AppState get app => widget.app;
  Palette get p => Theme.of(context).brightness == Brightness.dark
      ? AppColors.dark
      : AppColors.light;

  @override
  void initState() {
    super.initState();
    _ctrl.text = app.searchQuery.isNotEmpty
        ? app.searchQuery
        : (app.peekPendingSearch() ?? '');
    _historySig = _currentHistorySig;
    _lastSearchQuery = app.searchQuery;
    // 搜索框获得焦点即自动展开
    _focus.addListener(_onFocusChanged);
    app.addListener(_onAppChanged);
  }

  @override
  void dispose() {
    app.removeListener(_onAppChanged);
    _focus.removeListener(_onFocusChanged);
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onAppChanged() {
    final queryChanged = _lastSearchQuery != app.searchQuery;
    _lastSearchQuery = app.searchQuery;
    final pending = app.takePendingSearch();
    if (pending != null) {
      _ctrl.text = pending;
      _focus.unfocus();
      app.setSearchExpanded(false);
      return;
    }
    if (queryChanged) {
      _ctrl.text = app.searchQuery;
      if (mounted) setState(() {});
    }
    if (!app.searchExpanded && _focus.hasFocus) {
      _focus.unfocus();
    }
    final historySig = _currentHistorySig;
    if (historySig != _historySig) {
      _historySig = historySig;
      if (mounted) setState(() {});
    }
  }

  String get _currentHistorySig => app.history.join('\u0000');

  void _onFocusChanged() {
    if (_focus.hasFocus && !app.searchExpanded) {
      app.setSearchExpanded(true);
    }
    if (mounted) setState(() {});
  }

  void _submit(String q) {
    final s = q.trim();
    app.requestSearch(s);
    _focus.unfocus();
    app.setSearchExpanded(false);
  }

  void _insertAdvancedSearchGuide() {
    final value = _ctrl.value;
    final text = value.text;
    final rawCursor = value.selection.isValid
        ? value.selection.baseOffset
        : text.length;
    final cursor = rawCursor.clamp(0, text.length).toInt();
    final nextText = text.replaceRange(cursor, cursor, r'$');
    _ctrl.value = value.copyWith(
      text: nextText,
      selection: TextSelection.collapsed(offset: cursor + 1),
      composing: TextRange.empty,
    );
    _focus.requestFocus();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final panelMax = (MediaQuery.sizeOf(context).height * 0.72).clamp(
      180.0,
      560.0,
    );
    return Row(
      children: [
        Expanded(child: _searchBar(panelMax)),
        const SizedBox(width: 8),
        _filterButton(),
      ],
    );
  }

  Widget _searchBar(double panelMax) {
    final expanded = app.searchExpanded;
    return AdvancedSearchAutocomplete(
      controller: _ctrl,
      focusNode: _focus,
      enabled: expanded,
      onChanged: (_) => setState(() {}),
      builder: (context, suggestions, onSelected) => AnimatedSize(
        duration: AppMotion.duration(context, AppMotion.medium),
        curve: AppMotion.standardCurve,
        alignment: Alignment.topCenter,
        child: AnimatedContainer(
          duration: AppMotion.duration(context, AppMotion.short),
          curve: AppMotion.standardCurve,
          decoration: BoxDecoration(
            color: p.surface,
            border: Border.all(color: expanded ? p.accent : p.line),
            borderRadius: BorderRadius.circular(expanded ? 16 : 15),
            boxShadow: expanded
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: .24),
                      blurRadius: 32,
                      offset: const Offset(0, 14),
                    ),
                  ]
                : null,
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _inputRow(),
              if (expanded)
                AnimatedOpacity(
                  duration: AppMotion.duration(context, AppMotion.micro),
                  curve: AppMotion.standardCurve,
                  opacity: 1,
                  child: _historyPanel(panelMax, suggestions, onSelected),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _inputRow() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _focus.requestFocus(),
      child: SizedBox(
        height: 46,
        child: Row(
          children: [
            const SizedBox(width: 13),
            Icon(Icons.search, size: 19, color: p.dim),
            const SizedBox(width: 9),
            Expanded(
              child: TextField(
                controller: _ctrl,
                focusNode: _focus,
                style: TextStyle(fontSize: 14, color: p.text),
                decoration: InputDecoration(
                  hintText: context.l10n.widgetsInputRowHintText,
                  hintStyle: TextStyle(fontSize: 14, color: p.dim),
                  border: InputBorder.none,
                  isDense: true,
                ),
                onChanged: (_) => setState(() {}),
                onSubmitted: _submit,
              ),
            ),
            if (_focus.hasFocus)
              Padding(
                padding: EdgeInsets.only(
                  left: 6,
                  right: _ctrl.text.isNotEmpty ? 7 : 0,
                ),
                child: TextFieldTapRegion(
                  child: Tooltip(
                    message: context.l10n.widgetsInputRowMessage,
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        key: const ValueKey('advanced-search-guide'),
                        onTap: _insertAdvancedSearchGuide,
                        borderRadius: BorderRadius.circular(8),
                        child: Ink(
                          width: 30,
                          height: 26,
                          decoration: BoxDecoration(
                            color: p.accent.withValues(alpha: .08),
                            border: Border.all(
                              color: p.accent.withValues(alpha: .36),
                            ),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Center(
                            child: Text(
                              r'$',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: p.accent,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            if (_ctrl.text.isNotEmpty)
              GestureDetector(
                onTap: () {
                  _ctrl.clear();
                  // TextEditingController 的程序化更新不会触发 onChanged；
                  // 这里需要刷新条件渲染的清除按钮。
                  setState(() {});
                  app.requestSearchClear();
                  app.setSearchExpanded(false);
                },
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: p.surface3,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.close,
                    size: 13,
                    color: Colors.white70,
                  ),
                ),
              ),
            const SizedBox(width: 10),
          ],
        ),
      ),
    );
  }

  Widget _historyPanel(
    double maxH,
    List<AdvancedSearchParameter> suggestions,
    ValueChanged<AdvancedSearchParameter> onSelected,
  ) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxH),
      child: SmoothSingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(13, 10, 13, 14),
        child: suggestions.isNotEmpty
            ? AdvancedSearchSuggestions(
                suggestions: suggestions,
                onSelected: onSelected,
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          context.l10n.widgetsHistoryPanelText,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: p.muted,
                          ),
                        ),
                      ),
                      if (app.history.isNotEmpty)
                        GestureDetector(
                          onTap: () => app.clearHistory(),
                          child: Text(
                            context.l10n.clear,
                            style: TextStyle(
                              fontSize: 12,
                              color: p.accent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (app.history.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 26),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.search,
                              size: 36,
                              color: p.dim.withValues(alpha: .6),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              context.l10n.widgetsHistoryPanelText2,
                              style: TextStyle(fontSize: 13, color: p.dim),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    Wrap(
                      spacing: 9,
                      runSpacing: 9,
                      children: app.history.map((value) {
                        void removeHistory() {
                          app.removeHistory(value);
                          ScaffoldMessenger.of(context)
                            ..clearSnackBars()
                            ..showSnackBar(
                              SnackBar(
                                content: Text(
                                  context.l10n.widgetsHistoryPanelText3(
                                    (value).toString(),
                                  ),
                                ),
                                duration: const Duration(milliseconds: 1600),
                              ),
                            );
                        }

                        return GestureDetector(
                          onTap: () {
                            _ctrl.text = value;
                            _submit(value);
                          },
                          onLongPress: removeHistory,
                          onSecondaryTap: removeHistory,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 13,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: p.surface,
                              border: Border.all(color: p.line),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              value,
                              style: TextStyle(fontSize: 12, color: p.muted),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                ],
              ),
      ),
    );
  }

  Widget _filterButton() {
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final active = app.hasAgeFilter || app.subOnly;
        return AppPopupMenuButton<int>(
          tooltip: context.l10n.widgetsFilterButtonTooltip,
          // PopupMenuButton 内部自己包了 InkWell，不给 borderRadius 时悬停高亮是直角，
          // 会从按钮圆角缺口漏出一块方形灰影；与 child 的圆角保持一致
          borderRadius: BorderRadius.circular(15),
          onSelected: (v) {
            if (v == 20) {
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => AdvancedFilterPage(app: app)),
              );
              return;
            }
            if (v == 10) {
              app.cycleSubtitleFilter();
            } else {
              // SFW 模式下不允许切到 R15/R18，也不能取消唯一的全年龄限制。
              if (app.sfwMode) return;
              app.toggleAgeFilter(v);
            }
          },
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          color: p.surface,
          itemBuilder: (ctx) => [
            _menuHead(context.l10n.ageRating),
            _FilterMenuEntry<int>(
              value: 2,
              label: 'R18',
              selected: app.ageFilters.contains(2),
              checkbox: true,
              enabled: !app.sfwMode,
            ),
            _FilterMenuEntry<int>(
              value: 1,
              label: 'R15',
              selected: app.ageFilters.contains(1),
              checkbox: true,
              enabled: !app.sfwMode,
            ),
            _FilterMenuEntry<int>(
              value: 0,
              label: context.l10n.allAges,
              selected: app.ageFilters.contains(0),
              checkbox: true,
            ),
            const _FilterMenuDivider<int>(),
            _FilterMenuEntry<int>(
              value: 10,
              label: context.l10n.widgetsFilterButtonLabel,
              selected: app.subtitleFilter == SubtitleFilter.all,
              indeterminate: app.subtitleFilter == SubtitleFilter.online,
              checkbox: true,
            ),
            const _FilterMenuDivider<int>(),
            _FilterMenuEntry<int>(
              value: 20,
              label: context.l10n.advancedFilterPageBuildText,
            ),
          ],
          child: Container(
            width: 46,
            height: 46,
            decoration: floatingControlDecoration(
              p,
              Theme.of(context).brightness,
              active: active,
              radius: 15,
            ),
            child: Stack(
              children: [
                Center(
                  child: Icon(
                    Icons.filter_alt_outlined,
                    size: 20,
                    color: active ? p.accent : p.muted,
                  ),
                ),
                if (active)
                  Positioned(
                    top: 9,
                    right: 9,
                    child: Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: p.accent,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  PopupMenuItem<T> _menuHead<T>(String title) {
    return PopupMenuItem<T>(
      enabled: false,
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 16),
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
}

/// 首页筛选菜单项：采用内缩圆角胶囊悬停与选中态，避免贴边直角高亮与分割线紧贴。
class _FilterMenuEntry<T> extends PopupMenuEntry<T> {
  const _FilterMenuEntry({
    required this.value,
    required this.label,
    this.selected = false,
    this.indeterminate = false,
    this.checkbox = false,
    this.enabled = true,
  });

  final T value;
  final String label;
  final bool selected;
  final bool indeterminate;
  final bool checkbox;
  final bool enabled;

  @override
  double get height => 42;

  @override
  bool represents(T? value) => value == this.value;

  @override
  State<_FilterMenuEntry<T>> createState() => _FilterMenuEntryState<T>();
}

class _FilterMenuEntryState<T> extends State<_FilterMenuEntry<T>> {
  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final highlighted = widget.selected || widget.indeterminate;
    return Opacity(
      opacity: widget.enabled ? 1 : 0.38,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: widget.enabled
                ? () => Navigator.pop<T>(context, widget.value)
                : null,
            borderRadius: BorderRadius.circular(10),
            hoverColor: p.accent.withValues(alpha: .08),
            focusColor: p.accent.withValues(alpha: .12),
            highlightColor: p.accent.withValues(alpha: .12),
            child: Container(
              constraints: BoxConstraints(minHeight: widget.height - 2),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: highlighted
                    ? p.accent.withValues(alpha: .10)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.label,
                      style: TextStyle(
                        fontSize: 13,
                        color: highlighted ? p.accent : p.muted,
                        fontWeight: highlighted
                            ? FontWeight.w600
                            : FontWeight.normal,
                      ),
                    ),
                  ),
                  if (widget.checkbox) ...[
                    const SizedBox(width: 12),
                    AnimatedContainer(
                      duration: AppMotion.duration(context, AppMotion.micro),
                      curve: AppMotion.standardCurve,
                      width: 19,
                      height: 19,
                      decoration: BoxDecoration(
                        color: highlighted ? p.accent : Colors.transparent,
                        border: Border.all(
                          color: highlighted ? p.accent : p.dim,
                          width: 1.5,
                        ),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: widget.selected
                          ? const Icon(
                              Icons.check,
                              size: 13,
                              color: Colors.white,
                            )
                          : widget.indeterminate
                          ? Center(
                              child: Container(
                                width: 9,
                                height: 2,
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            )
                          : null,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FilterMenuDivider<T> extends PopupMenuEntry<T> {
  const _FilterMenuDivider();

  @override
  double get height => 9;

  @override
  bool represents(T? value) => false;

  @override
  State<_FilterMenuDivider<T>> createState() => _FilterMenuDividerState<T>();
}

class _FilterMenuDividerState<T> extends State<_FilterMenuDivider<T>> {
  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Divider(height: 1, thickness: 1, color: p.line),
    );
  }
}
