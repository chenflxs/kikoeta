part of '../lyrics_library_page.dart';

enum _RemoteSourceMenuAction { copyUrl, moveUp, moveDown }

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
