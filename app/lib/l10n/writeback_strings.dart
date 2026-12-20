import '../services/kikoeru_writeback_access.dart';
import 'generated/app_localizations.dart';

extension WritebackStrings on KikoeruWritebackStatus {
  String label(AppLocalizations l10n) => switch (this) {
    KikoeruWritebackStatus.unknown => l10n.writebackFailed,
    KikoeruWritebackStatus.allowed => l10n.writebackReady,
    KikoeruWritebackStatus.unsupported => l10n.writebackUnsupported,
    KikoeruWritebackStatus.remoteReadonly => l10n.writebackRemoteReadonly,
    KikoeruWritebackStatus.loginRequired => l10n.writebackLoginRequired,
    KikoeruWritebackStatus.roleForbidden => l10n.writebackRoleForbidden,
    KikoeruWritebackStatus.invalidRequest => l10n.writebackInvalidRequest,
    KikoeruWritebackStatus.sourceUnavailable => l10n.writebackSourceUnavailable,
    KikoeruWritebackStatus.localLyricsMissing =>
      l10n.writebackLocalLyricsMissing,
    KikoeruWritebackStatus.conflict => l10n.writebackConflict,
    KikoeruWritebackStatus.insufficientStorage =>
      l10n.writebackInsufficientStorage,
    KikoeruWritebackStatus.networkError => l10n.writebackNetworkError,
    KikoeruWritebackStatus.failed => l10n.writebackFailed,
  };
}
