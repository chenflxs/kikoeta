part of '../lyrics_library_service.dart';

class LyricsLibraryRecord {
  final String workId;
  final String relativePath;
  final bool isAi;
  final bool isTranslated;
  final bool online;
  final String remoteUrl;
  final int fileCount;
  const LyricsLibraryRecord({
    required this.workId,
    required this.relativePath,
    this.isAi = false,
    this.isTranslated = false,
    this.online = false,
    this.remoteUrl = '',
    this.fileCount = 0,
  });

  Map<String, dynamic> toJson() => {
    'workId': workId,
    'relativePath': relativePath,
    'isAi': isAi,
    if (isTranslated) 'isTranslated': true,
    'online': online,
    if (remoteUrl.isNotEmpty) 'remoteUrl': remoteUrl,
    if (online) 'fileCount': fileCount,
  };

  factory LyricsLibraryRecord.fromJson(Map<String, dynamic> json) {
    final storedId = (json['workId'] as String? ?? '').toUpperCase();
    final relativePath = _normalizeRelative(
      json['relativePath'] as String? ?? '',
    );
    // Older ZIP imports could use the full translated folder as the index key.
    final baseId = storedId.contains('-')
        ? LyricsLibraryService._workIdFromName(storedId)
        : null;
    final workId =
        baseId != null &&
            LyricsLibraryService.translatedDirectoryName(baseId, storedId) !=
                null
        ? baseId
        : storedId;
    return LyricsLibraryRecord(
      workId: workId,
      relativePath: relativePath,
      isAi: json['isAi'] == true,
      isTranslated:
          json['isTranslated'] == true ||
          LyricsLibraryService.translatedDirectoryName(
                workId,
                relativePath.split('/').last,
              ) !=
              null,
      online: json['online'] == true || json['isOnline'] == true,
      remoteUrl: json['remoteUrl'] as String? ?? '',
      fileCount: json['fileCount'] is num
          ? (json['fileCount'] as num).toInt()
          : 0,
    );
  }
}

class LyricsLibraryFile {
  final String workId;
  final String relativePath;
  final String name;
  final String extension;
  final String absolutePath;
  final bool isTranslated;
  final int score;
  const LyricsLibraryFile({
    required this.workId,
    required this.relativePath,
    required this.name,
    required this.extension,
    required this.absolutePath,
    this.isTranslated = false,
    this.score = 0,
  });
}

/// Compatibility name used by translation and player integrations.
typedef LyricsLibraryEntry = LyricsLibraryFile;

class LyricsTranslationInput {
  final String workId;
  final String relativePath;
  final String extension;
  final String sourceText;
  final List<LyricLine> lines;
  const LyricsTranslationInput({
    required this.workId,
    required this.relativePath,
    required this.extension,
    required this.sourceText,
    required this.lines,
  });
}

enum LyricsImportConflict { skip, overwrite, cancel }

enum LyricsLibraryStatus { none, local, online, ai, translated }

class RemoteLibrarySource {
  final String url;
  final String token;
  final int workCount;

  bool get hasToken => token.isNotEmpty;

  const RemoteLibrarySource({
    required this.url,
    this.token = '',
    this.workCount = 0,
  });
}

class LyricsImportProgress {
  final String phase;
  final int current;
  final int total;
  final String? currentPath;

  const LyricsImportProgress({
    required this.phase,
    required this.current,
    required this.total,
    this.currentPath,
  });

  double? get value => total > 0 ? (current / total).clamp(0.0, 1.0) : null;
}

class _LyricsImportResult {
  final Set<String> roots;
  final List<String> conflicts;
  final bool cancelled;
  const _LyricsImportResult(
    this.roots, {
    this.conflicts = const [],
    this.cancelled = false,
  });
}

class _LyricsImportCancelled implements Exception {
  const _LyricsImportCancelled();
}
