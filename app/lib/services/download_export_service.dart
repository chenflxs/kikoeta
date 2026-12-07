import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'download_service.dart';

/// Writes one zip per downloaded work and hands it to the platform.
///
/// Android publishes archives through MediaStore under
/// `Download/kikoeta`; desktop callers choose a directory first.
class DownloadExportService {
  DownloadExportService._();

  static final instance = DownloadExportService._();

  static const channelName = 'kikoeta/download_export';
  static const androidRelativePath = 'Download/kikoeta';

  static const _channel = MethodChannel(channelName);

  Future<DownloadExportOutcome> exportWorks({
    required DownloadManager manager,
    required List<VoiceDownload> works,
    String? targetDirectory,
  }) async {
    final plans = <_ZipPlan>[];
    var skippedWorks = 0;
    var exportedFiles = 0;
    for (final item in works) {
      final entries = <List<String>>[];
      for (final node in manager.treeIndex(item).files) {
        if (!manager.isDownloaded(item, node)) continue;
        final source = File(manager.localPath(item, node));
        if (!await source.exists()) continue;
        entries.add([source.path, _entryName(node.path)]);
      }
      if (entries.isEmpty) {
        skippedWorks++;
        continue;
      }
      final base = _zipBaseName(item.work.rj, item.work.title);
      plans.add(
        _ZipPlan('$base.zip', [
          for (final entry in entries) [entry[0], '$base/${entry[1]}'],
        ]),
      );
      exportedFiles += entries.length;
    }

    if (plans.isEmpty) {
      return DownloadExportOutcome(
        exportedWorks: 0,
        skippedWorks: skippedWorks,
        exportedFiles: 0,
        location:
            targetDirectory ?? (Platform.isAndroid ? androidRelativePath : ''),
      );
    }
    _makeNamesUnique(plans);

    if (Platform.isAndroid) {
      return _exportAndroid(plans, skippedWorks, exportedFiles);
    }
    final directory = targetDirectory;
    if (directory == null || directory.trim().isEmpty) {
      throw ArgumentError('targetDirectory is required');
    }
    for (final plan in plans) {
      final target = '$directory${Platform.pathSeparator}${plan.fileName}';
      await _writeZip(target, plan.entries);
    }
    return DownloadExportOutcome(
      exportedWorks: plans.length,
      skippedWorks: skippedWorks,
      exportedFiles: exportedFiles,
      location: directory,
    );
  }

  Future<DownloadExportOutcome> _exportAndroid(
    List<_ZipPlan> plans,
    int skippedWorks,
    int exportedFiles,
  ) async {
    final parent = await getTemporaryDirectory();
    final directory = Directory(
      '${parent.path}${Platform.pathSeparator}'
      'kikoeta_export_${DateTime.now().microsecondsSinceEpoch}',
    );
    await directory.create(recursive: true);
    try {
      final files = <Map<String, Object>>[];
      for (final plan in plans) {
        final path =
            '${directory.path}${Platform.pathSeparator}${plan.fileName}';
        await _writeZip(path, plan.entries);
        files.add({'path': path, 'name': plan.fileName});
      }
      await _channel.invokeMethod<void>('saveZips', {
        'files': files,
        'relativePath': androidRelativePath,
      });
    } finally {
      try {
        await directory.delete(recursive: true);
      } catch (_) {
        // Cache cleanup is best effort; the system may reclaim it later.
      }
    }
    return DownloadExportOutcome(
      exportedWorks: plans.length,
      skippedWorks: skippedWorks,
      exportedFiles: exportedFiles,
      location: androidRelativePath,
    );
  }
}

class DownloadExportOutcome {
  final int exportedWorks;
  final int skippedWorks;
  final int exportedFiles;
  final String location;

  const DownloadExportOutcome({
    required this.exportedWorks,
    required this.skippedWorks,
    required this.exportedFiles,
    required this.location,
  });
}

class _ZipPlan {
  final String fileName;
  final List<List<String>> entries;

  const _ZipPlan(this.fileName, this.entries);
}

Future<void> _writeZip(String zipPath, List<List<String>> entries) =>
    Isolate.run(() => _writeZipSync(zipPath, entries));

/// Header-only + stored entries keep memory bounded for large audio files.
void _writeZipSync(String zipPath, List<List<String>> entries) {
  final encoder = ZipFileEncoder();
  encoder.create(zipPath);
  var completed = false;
  try {
    for (final entry in entries) {
      final source = entry[0];
      final stat = File(source).statSync();
      final header = ArchiveFile.stream(entry[1], InputFileStream(source))
        ..compression = CompressionType.none
        ..lastModTime = stat.modified.millisecondsSinceEpoch ~/ 1000
        ..mode = stat.mode;
      encoder.addArchiveFile(header);
    }
    completed = true;
  } finally {
    encoder.closeSync();
    if (!completed) {
      try {
        File(zipPath).deleteSync();
      } catch (_) {
        // The caller reports the original failure.
      }
    }
  }
}

String _entryName(String path) => path
    .split('/')
    .where((part) => part.isNotEmpty)
    .map(downloadPathPart)
    .join('/');

String _zipBaseName(String rj, String title) => downloadPathPart('$rj $title');

void _makeNamesUnique(List<_ZipPlan> plans) {
  final used = <String>{};
  for (var i = 0; i < plans.length; i++) {
    final plan = plans[i];
    final base = plan.fileName.toLowerCase().endsWith('.zip')
        ? plan.fileName.substring(0, plan.fileName.length - 4)
        : plan.fileName;
    var name = plan.fileName;
    var suffix = 2;
    while (!used.add(name.toLowerCase())) {
      name = '$base ($suffix).zip';
      suffix++;
    }
    if (name != plan.fileName) {
      plans[i] = _ZipPlan(name, plan.entries);
    }
  }
}
