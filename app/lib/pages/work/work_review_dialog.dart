part of '../work_page.dart';

/// 评价与标记对话框的返回值：保存后的进度/评论，或已删除。
class _ReviewResult {
  final String? progress;
  final String reviewText;
  final bool deleted;

  const _ReviewResult.saved({required this.progress, required this.reviewText})
    : deleted = false;

  const _ReviewResult.deleted()
    : progress = null,
      reviewText = '',
      deleted = true;
}

/// 评价与标记：顶部居中播放状态，下方评论输入框，左下删除、右下确定。
class _ReviewDialog extends StatefulWidget {
  final AppState app;
  final Work work;
  final double? userRating;
  final String? progress;
  final String? reviewText;

  const _ReviewDialog({
    required this.app,
    required this.work,
    this.userRating,
    this.progress,
    this.reviewText,
  });

  @override
  State<_ReviewDialog> createState() => _ReviewDialogState();
}

class _ReviewDialogState extends State<_ReviewDialog> {
  late final TextEditingController _text;
  String? _progress;
  bool _saving = false;

  Palette get p => Theme.of(context).brightness == Brightness.dark
      ? AppColors.dark
      : AppColors.light;

  @override
  void initState() {
    super.initState();
    _text = TextEditingController(text: widget.reviewText ?? '');
    _progress = widget.progress;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final l10n = context.l10n;
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await ApiService.submitReview(
        widget.app,
        widget.work,
        rating: widget.userRating,
        reviewText: _text.text.trim(),
        progress: _progress,
      );
      if (!mounted) return;
      Navigator.of(context).pop(
        _ReviewResult.saved(progress: _progress, reviewText: _text.text.trim()),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _notify(l10n.workPageSubmitNotify((e).toString()));
    }
  }

  Future<void> _delete() async {
    final l10n = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.workPageConfirmedText),
        content: Text(l10n.workPageConfirmedText3),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.confirm),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _saving = true);
    try {
      await ApiService.deleteReview(widget.app, widget.work);
      if (!mounted) return;
      Navigator.of(context).pop(const _ReviewResult.deleted());
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _notify(l10n.workPageDeleteNotify((e).toString()));
    }
  }

  void _notify(String message) {
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      title: Text(
        context.l10n.workPageBuildText4,
        style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: p.surface2,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: p.line),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final entry in workProgressLabels.entries)
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => setState(() => _progress = entry.key),
                        child: AnimatedContainer(
                          duration: AppMotion.duration(context, AppMotion.micro),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: _progress == entry.key
                                ? p.accent
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            entry.value,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: _progress == entry.key
                                  ? Colors.white
                                  : p.muted,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _text,
              minLines: 4,
              maxLines: 6,
              style: TextStyle(fontSize: 13, color: p.text),
              decoration: InputDecoration(
                hintText: context.l10n.workPageBuildHintText,
                hintStyle: TextStyle(fontSize: 13, color: p.dim),
                filled: true,
                fillColor: p.surface2,
                contentPadding: const EdgeInsets.all(12),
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
              ),
            ),
          ],
        ),
      ),
      actionsAlignment: MainAxisAlignment.spaceBetween,
      actions: [
        TextButton(
          onPressed: _saving ? null : _delete,
          child: Text(
            context.l10n.workPageConfirmedText,
            style: TextStyle(color: p.red),
          ),
        ),
        TextButton(
          onPressed: _saving ? null : _submit,
          child: Text(
            context.l10n.confirm,
            style: TextStyle(color: p.accent, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}
