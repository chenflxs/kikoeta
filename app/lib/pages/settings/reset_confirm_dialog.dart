part of '../settings_page.dart';

/// 「完全重置」确认弹窗：等待 5 秒倒计时结束后「确定重置」才可点击
class _ResetConfirmDialog extends StatefulWidget {
  const _ResetConfirmDialog();

  @override
  State<_ResetConfirmDialog> createState() => _ResetConfirmDialogState();
}

class _ResetConfirmDialogState extends State<_ResetConfirmDialog> {
  static const _seconds = 5;
  int _count = _seconds;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (_count <= 1) {
        t.cancel();
        setState(() => _count = 0);
      } else {
        setState(() => _count--);
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final canConfirm = _count == 0;
    return AlertDialog(
      title: Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: Colors.deepOrange, size: 22),
          SizedBox(width: 8),
          Text(context.l10n.settingsPageBuildText),
        ],
      ),
      content: Text(
        context.l10n.settingsPageBuildText4,
        style: TextStyle(fontSize: 13.5, height: 1.5),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(context.l10n.cancel),
        ),
        TextButton(
          onPressed: canConfirm ? () => Navigator.pop(context, true) : null,
          style: canConfirm
              ? TextButton.styleFrom(foregroundColor: Colors.red)
              : null,
          child: Text(
            canConfirm
                ? context.l10n.settingsPageBuildText2
                : context.l10n.settingsPageBuildText3((_count).toString()),
          ),
        ),
      ],
    );
  }
}
