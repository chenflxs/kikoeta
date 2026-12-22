part of '../lyrics_library_service.dart';

class _ArchiveBudget {
  // 大型前置包会包含一万多个子 ZIP，每个子包又有多条歌词/目录记录。
  // 例如 16347 部的实包共 142400 条目，原来的 10 万上限会静默截断。
  // 内容展开量仍受 2 GiB 限制，避免提高条目数后放宽压缩炸弹防护。
  static const maxEntries = 250000;
  static const maxExpandedBytes = 2 * 1024 * 1024 * 1024;
  int entries = 0;
  int expandedBytes = 0;

  bool accept(ArchiveFile entry) {
    entries++;
    expandedBytes += entry.size;
    return entries <= maxEntries && expandedBytes <= maxExpandedBytes;
  }
}

/// ZIP 中央目录里保存的原始文件名。ZIP 规范只有在 bit 11 置位时才保证
/// 文件名为 UTF-8；不少旧的日系/中文资源包会直接写入 GBK 或 Shift_JIS。
class _ZipEntryName {
  final List<int> bytes;
  final bool isUtf8;

  const _ZipEntryName(this.bytes, this.isUtf8);
}

class _ZipCentralDirectory {
  final int offset;
  final int size;

  const _ZipCentralDirectory(this.offset, this.size);
}

extension _LyricsLibraryArchive on LyricsLibraryService {
  /// archive 包目前会把未标记为 UTF-8 的 ZIP 文件名按单字节字符直接
  /// 转成 String。这里从中央目录取回原始字节，交给已有的编码探测器
  /// 解码，再将修复后的名称写回条目。文件内容仍完全由 archive 包解压。
  Future<void> _repairZipEntryNamesFromFile(
    Archive archive,
    String source,
  ) async {
    final names = await LyricsLibraryService._readZipEntryNamesFromFile(source);
    await _repairZipEntryNames(archive, names);
  }

  Future<Archive> _decodeZipBytes(List<int> bytes) async {
    final archive = ZipDecoder().decodeBytes(bytes);
    await _repairZipEntryNames(archive, LyricsLibraryService._readZipEntryNames(bytes));
    return archive;
  }

  Future<void> _repairZipEntryNames(
    Archive archive,
    List<_ZipEntryName> rawNames,
  ) async {
    if (rawNames.isEmpty ||
        archive.isEmpty ||
        !rawNames.any(
          (raw) => !raw.isUtf8 && raw.bytes.any((byte) => byte >= 0x80),
        )) {
      return;
    }
    final decoded = await (_zipNameDecoder ?? LyricsLibraryService._decodeZipNames)(rawNames);
    final pending = <String, Queue<String?>>{};
    for (var index = 0; index < rawNames.length; index++) {
      (pending[LyricsLibraryService._archivePackageName(rawNames[index].bytes)] ??= Queue()).add(
        decoded[index],
      );
    }
    for (final entry in archive) {
      final candidates = pending[entry.name];
      if (candidates == null || candidates.isEmpty) continue;
      final name = candidates.removeFirst();
      if (name != null && name.isNotEmpty && !name.contains('\u0000')) {
        entry.name = name;
      }
    }
  }
}
