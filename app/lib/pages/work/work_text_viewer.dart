part of '../work_page.dart';

/// 文本查看器弹窗：与 [TextViewerTranslationCache] 联动，关闭重开保留译文、
/// 展示偏好、所选编码，并支持后台续译与按需重新翻译。
class _TextViewerDialog extends StatefulWidget {
  const _TextViewerDialog({
    required this.app,
    required this.fileKey,
    required this.title,
    required this.bytes,
    required this.initialText,
    required this.initialEncoding,
    required this.onToast,
    this.translatorBuilder,
    this.decoder,
  });

  final AppState app;
  final String fileKey;
  final String title;
  final Uint8List bytes;
  final String initialText;
  final String initialEncoding;
  final void Function(String message, {Duration duration}) onToast;
  final TranslationService Function(
    AppState app,
    void Function(TranslationFallback) onFallback,
  )?
  translatorBuilder;
  final ({String text, String encoding}) Function(
    Uint8List bytes,
    String encoding,
  )?
  decoder;

  @override
  State<_TextViewerDialog> createState() => _TextViewerDialogState();
}

class _TextViewerDialogState extends State<_TextViewerDialog> {
  late String _text;
  late String _encoding;

  @override
  void initState() {
    super.initState();
    _text = widget.initialText;
    _encoding = widget.initialEncoding;
    widget.app.textViewerCache.addListener(_onCacheChanged);
  }

  @override
  void dispose() {
    widget.app.textViewerCache.removeListener(_onCacheChanged);
    super.dispose();
  }

  void _onCacheChanged() {
    if (mounted) setState(() {});
  }

  void _applyEncoding(String enc) {
    final l10n = context.l10n;
    try {
      final decoded = widget.decoder != null
          ? widget.decoder!(widget.bytes, enc)
          : () {
              final r = apiDecodeText(bytes: widget.bytes, encoding: enc);
              return (text: r.text, encoding: r.encoding);
            }();
      widget.app.textViewerCache.setPreferredEncoding(
        widget.fileKey,
        decoded.encoding,
      );
      setState(() {
        _encoding = decoded.encoding;
        _text = decoded.text;
      });
    } catch (e) {
      widget.onToast(l10n.workPageApplyEncodingToast(e.toString()));
    }
  }

  Future<void> _startTranslation({required bool force}) async {
    final l10n = context.l10n;
    void onFallback(TranslationFallback fallback) {
      if (mounted) {
        widget.onToast(
          fallback.message(l10n),
          duration: const Duration(seconds: 4),
        );
      }
    }

    final translator =
        widget.translatorBuilder?.call(widget.app, onFallback) ??
        TranslationService.fromApp(widget.app, onFallback: onFallback);
    if (translator.configurationError(l10n) case final error?) {
      widget.onToast(error);
      return;
    }

    final source = _text;
    final encoding = _encoding;
    try {
      await widget.app.textViewerCache.translate(
        fileKey: widget.fileKey,
        encoding: encoding,
        targetLanguage: translator.targetLanguage,
        force: force,
        run: (isCurrent) =>
            translator.translateLines(source, isCurrent: isCurrent),
      );
    } catch (e, stack) {
      if (mounted) {
        widget.onToast(l10n.workPageTranslateTitlesToast3(e.toString()));
      } else {
        AppLog.recordError('Text viewer background translation', e, stack);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final p = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final cache = widget.app.textViewerCache;
    final targetLanguage = widget.app.resolvedTranslationTarget;
    final cached = cache.translationFor(
      widget.fileKey,
      encoding: _encoding,
      targetLanguage: targetLanguage,
    );
    final translating = cache.isTranslating(
      widget.fileKey,
      encoding: _encoding,
      targetLanguage: targetLanguage,
    );
    final showingTranslation =
        cached != null && cache.isShowingTranslation(widget.fileKey);

    return Dialog(
      backgroundColor: p.surface,
      insetPadding: const EdgeInsets.all(14),
      child: SizedBox(
        width: 600,
        height: 500,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (cached != null && !translating)
                    IconButton(
                      tooltip: l10n.batchTranslationRetranslate,
                      onPressed: () => _startTranslation(force: true),
                      icon: Icon(
                        Icons.refresh_rounded,
                        size: 19,
                        color: p.dim,
                      ),
                    ),
                  IconButton(
                    tooltip: showingTranslation
                        ? l10n.workPageTextViewerShowOriginal
                        : l10n.translate,
                    onPressed: translating
                        ? null
                        : () {
                            if (cached != null) {
                              cache.setShowingTranslation(
                                widget.fileKey,
                                !showingTranslation,
                              );
                            } else {
                              _startTranslation(force: false);
                            }
                          },
                    icon: translating
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            Icons.translate,
                            size: 19,
                            color: showingTranslation ? p.accent : p.dim,
                          ),
                  ),
                  AppPopupMenuButton<String>(
                    initialValue: _encoding,
                    tooltip: l10n.workPageShowTextViewerTooltip,
                    borderRadius: BorderRadius.circular(14),
                    onSelected: _applyEncoding,
                    itemBuilder: (_) => _WorkPageState._textEncodings.map((e) {
                      final active = e == _encoding;
                      return PopupMenuItem(
                        value: e,
                        child: Row(
                          children: [
                            Icon(
                              active ? Icons.check : Icons.text_fields,
                              size: 15,
                              color: active ? p.accent : p.dim,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              e,
                              style: TextStyle(fontSize: 13, color: p.text),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                    childBuilder: (_, isOpen) => Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: p.surface2,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: p.line),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.text_fields, size: 14, color: p.accent),
                          const SizedBox(width: 5),
                          Text(
                            _encoding,
                            style: TextStyle(fontSize: 12, color: p.text),
                          ),
                          DropdownChevron(
                            isOpen: isOpen,
                            icon: Icons.arrow_drop_down,
                            size: 16,
                            color: p.dim,
                          ),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: SmoothSingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: SelectableText(
                  showingTranslation ? cached : _text,
                  style: const TextStyle(fontSize: 13, height: 1.6),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

@visibleForTesting
Widget buildTextViewerDialogForTest({
  required AppState app,
  required String fileKey,
  required String title,
  required Uint8List bytes,
  required String initialText,
  required String initialEncoding,
  required void Function(String message, {Duration duration}) onToast,
  TranslationService Function(
    AppState app,
    void Function(TranslationFallback) onFallback,
  )?
  translatorBuilder,
  ({String text, String encoding}) Function(Uint8List bytes, String encoding)?
  decoder,
}) {
  return _TextViewerDialog(
    app: app,
    fileKey: fileKey,
    title: title,
    bytes: bytes,
    initialText: initialText,
    initialEncoding: initialEncoding,
    onToast: onToast,
    translatorBuilder: translatorBuilder,
    decoder: decoder,
  );
}
