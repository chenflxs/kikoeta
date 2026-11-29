import 'package:flutter/widgets.dart';

import 'app_language.dart';
import 'generated/app_localizations.dart';

extension LocalizedBuildContext on BuildContext {
  AppLocalizations get l10n => AppLocalizations.of(this);
}

/// 仅用于没有 BuildContext 的服务或初始化流程。
AppLocalizations get appL10n => AppLanguage.strings;

/// 数据同步与 WebDAV 失败提示；未知错误统一落到通用提示。
String dataErrorText(AppLocalizations l, String? code) => switch (code) {
  'backupInvalid' => l.backupInvalid,
  'backupTooLarge' => l.backupTooLarge,
  'webdavInvalidConfig' => l.webdavInvalidConfig,
  'webdavAuthError' => l.webdavAuthError,
  'webdavPermissionDenied' => l.webdavPermissionDenied,
  'webdavSyncCancelled' => l.webdavSyncCancelled,
  'webdavTestDeleteDenied' => l.webdavTestDeleteDenied,
  'webdavTimeout' => l.webdavTimeout,
  'webdavNetworkError' => l.webdavNetworkError,
  'webdavRateLimited' => l.webdavRateLimited,
  'webdavNoSpace' => l.webdavNoSpace,
  'webdavNoEtag' => l.webdavNoEtag,
  'webdavNoBackup' => l.webdavNoBackup,
  'webdavCleanupFailed' => l.webdavCleanupFailed,
  'webdavBusy' => l.webdavBusy,
  'webdavConflict' => l.webdavConflict,
  'webdavLyricsTooLarge' => l.webdavLyricsTooLarge,
  _ => l.webdavRequestFailed,
};
