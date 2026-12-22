part of '../api_service.dart';

/// 媒体树解析、排序与歌词候选匹配（由 [ApiService] 转发）。
abstract final class _ApiMediaParser {
  /// 歌词候选：收集歌词/字幕文件并按中文优先打分
  static List<_LyricCandidate> _findLyricCandidates(
    List<MediaNode> nodes, [
    String folder = '',
  ]) {
    final out = <_LyricCandidate>[];
    for (final n in nodes) {
      final path = folder.isEmpty ? n.title : '$folder/${n.title}';
      if (n.isDir) {
        out.addAll(_findLyricCandidates(n.children, path));
        continue;
      }
      final lower = n.title.toLowerCase();
      if (!const {
        '.lrc',
        '.txt',
        '.vtt',
        '.srt',
        '.ass',
        '.ssa',
      }.any(lower.endsWith)) {
        continue;
      }
      final pathLower = path.toLowerCase();
      var score = 0;
      // 文件夹带歌词/字幕含义
      if (pathLower.contains('lyric') ||
          pathLower.contains('lrc') ||
          path.contains('歌词') ||
          path.contains('字幕') ||
          path.contains('台本') ||
          pathLower.contains('subtitle')) {
        score += 10;
      }
      // 中文优先：简/繁/zh/sc/tc 等字样（文件或文件夹名）
      for (final h in _zhLyricHints) {
        if (_pathHas(pathLower, h)) {
          score += 100;
          break;
        }
      }
      // 非中文（日/英/韩等）降权
      for (final h in _otherLangHints) {
        if (_pathHas(pathLower, h)) {
          score -= 60;
          break;
        }
      }
      out.add(
        _LyricCandidate(title: n.title, path: path, url: n.url, score: score),
      );
    }
    return out;
  }

  static const _zhLyricHints = [
    '简体',
    '繁体',
    '简中',
    '繁中',
    '中文',
    '中字',
    '汉化',
    '汉',
    '简',
    '繁',
    'zh',
    'sc',
    'tc',
  ];
  static const _otherLangHints = [
    '日本語',
    '日语',
    '日文',
    '日',
    'jp',
    'ja',
    '英语',
    '英文',
    'en',
    'eng',
    'english',
    '韓国',
    '韩语',
    '한국어',
    'ko',
    'kr',
  ];

  static const _lyricExtensions = {
    '.lrc',
    '.txt',
    '.vtt',
    '.srt',
    '.ass',
    '.ssa',
  };
  static const _audioExtensions = {
    '.mp3',
    '.flac',
    '.wav',
    '.ogg',
    '.opus',
    '.m4a',
    '.aac',
    '.wma',
    '.webm',
  };

  /// 歌词格式优先级：LRC > SRT > VTT > ASS/SSA > TXT。
  /// TXT 仅供用户手动选择歌词时使用。
  static int lyricFormatPriority(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.lrc')) return 5;
    if (lower.endsWith('.srt')) return 4;
    if (lower.endsWith('.vtt')) return 3;
    if (lower.endsWith('.ass') || lower.endsWith('.ssa')) return 2;
    if (lower.endsWith('.txt')) return 1;
    return 0;
  }

  static bool _isPlainTextLyric(String name) =>
      name.toLowerCase().endsWith('.txt');

  /// 拉丁语种码按整词匹配，避免误伤（如 en 不匹配 special/English 以外的单词）
  static bool _pathHas(String s, String hint) {
    if (RegExp(r'^[a-z][a-z0-9-]*$').hasMatch(hint)) {
      return RegExp(
        '(?<![a-z0-9])${RegExp.escape(hint)}(?![a-z0-9])',
      ).hasMatch(s);
    }
    return s.contains(hint);
  }

  /// 用于音轨和歌词文件名配对的标准化名称。
  ///
  /// 只移除末尾的语言标记，避免把 `track.zh.srt`、`track-zh.srt`
  /// 等中文字幕当成不同曲目，同时不影响文件名中间的普通文字。
  static String lyricMatchKey(String name) {
    var stem = name.trim().toLowerCase();
    for (var i = 0; i < 3; i++) {
      final before = stem;
      stem = _stripKnownExtension(stem, _lyricExtensions);
      stem = _stripLanguageSuffix(stem);
      // 某些字幕会以 `track.mp3.vtt` 或 `track.mp3.zh.vtt` 命名；
      // 去掉字幕扩展名和语言后，还要继续去掉嵌套的音频扩展名。
      stem = _stripKnownExtension(stem, _audioExtensions);
      stem = _stripLanguageSuffix(stem);
      if (stem == before) break;
    }
    return stem.trim();
  }

  /// 返回两个媒体/歌词文件名的标题匹配分数。
  ///
  /// 先保留完整标准化名称的精确匹配；不相等时，再从分隔符外的连续片段
  /// 中寻找双方共有的标题。这样 `01-标题-NOSE`、`标题-SE_HIGH` 和
  /// `标题(seなし)` 可以归到同一标题，而不会把某一侧各自最长的附加标记
  /// 当作曲名。纯数字片段仍由 [lyricTrackOrdinal] 单独兜底。
  static int lyricMatchScore(String trackName, String lyricName) {
    final trackKey = lyricMatchKey(trackName);
    final lyricKey = lyricMatchKey(lyricName);
    if (trackKey.isEmpty || lyricKey.isEmpty) return 0;
    // 足够大的固定值，保证完整名精确匹配永远优于片段匹配。
    if (trackKey == lyricKey) return 100000;

    final trackSpans = _lyricTitleSpans(trackKey);
    final lyricSpans = _lyricTitleSpans(lyricKey);
    var best = 0;
    for (final entry in trackSpans.entries) {
      final other = lyricSpans[entry.key];
      if (other == null) continue;
      // 相同片段的权重通常相等；取较小值使将来调整标准化规则时仍保守。
      final score = entry.value < other ? entry.value : other;
      if (score > best) best = score;
    }
    // 片段命中也要先于格式、语言等候选排序；权重仅用于同级标题比较。
    return best == 0 ? 0 : 1000 + best;
  }

  /// 文件名按常见分隔符拆开后生成所有连续标题片段。
  ///
  /// 括号内通常是 `seなし`、语言、版本等注释，因此不参与主标题匹配；只有
  /// 文件名没有任何括号外内容时才退回使用其中的文字，避免完全无法匹配。
  static Map<String, int> _lyricTitleSpans(String name) {
    final primary = _splitLyricTitleParts(name, includeAnnotations: false);
    final parts = primary.isNotEmpty
        ? primary
        : _splitLyricTitleParts(name, includeAnnotations: true);
    final spans = <String, int>{};
    for (var start = 0; start < parts.length; start++) {
      var joined = '';
      for (var end = start; end < parts.length; end++) {
        joined += parts[end];
        if (!_hasNonNumericTitleContent(joined)) continue;
        final weight = _lyricTitleWeight(joined);
        final previous = spans[joined];
        if (previous == null || weight > previous) spans[joined] = weight;
      }
    }
    return spans;
  }

  static List<String> _splitLyricTitleParts(
    String name, {
    required bool includeAnnotations,
  }) {
    const openBrackets = '([{（［【';
    const closeBrackets = ')]}）］】';
    const separators = '-_./\\·・,，、:：;；|｜~～—–−';
    final parts = <String>[];
    final current = StringBuffer();
    var bracketDepth = 0;

    void flush() {
      final part = current.toString().trim();
      current.clear();
      if (part.isNotEmpty) parts.add(part);
    }

    for (final rune in name.runes) {
      final char = String.fromCharCode(rune);
      if (openBrackets.contains(char)) {
        if (bracketDepth == 0) flush();
        bracketDepth++;
        continue;
      }
      if (closeBrackets.contains(char)) {
        if (bracketDepth > 0) bracketDepth--;
        if (bracketDepth == 0) flush();
        continue;
      }
      if (bracketDepth > 0 && !includeAnnotations) continue;
      if (char.trim().isEmpty || separators.contains(char)) {
        flush();
      } else {
        current.write(char);
      }
    }
    flush();
    return parts;
  }

  static bool _hasNonNumericTitleContent(String value) => value.runes.any(
    (rune) =>
        !(rune >= 0x30 && rune <= 0x39) && !(rune >= 0xff10 && rune <= 0xff19),
  );

  static int _lyricTitleWeight(String value) {
    var weight = 0;
    for (final rune in value.runes) {
      weight += _isHanOrKana(rune) ? 2 : 1;
    }
    return weight;
  }

  static bool _isHanOrKana(int rune) =>
      (rune >= 0x3400 && rune <= 0x4dbf) || // CJK Unified Ideographs Ext. A
      (rune >= 0x4e00 && rune <= 0x9fff) || // CJK Unified Ideographs
      (rune >= 0xf900 && rune <= 0xfaff) || // CJK Compatibility Ideographs
      (rune >= 0x20000 && rune <= 0x2fa1f) || // supplementary Han blocks
      (rune >= 0x3040 && rune <= 0x309f) || // Hiragana
      (rune >= 0x30a0 && rune <= 0x30ff) || // Katakana
      (rune >= 0x31f0 && rune <= 0x31ff) || // Katakana Phonetic Extensions
      (rune >= 0xff66 && rune <= 0xff9d); // Half-width Katakana

  static String _stripKnownExtension(String value, Set<String> extensions) {
    final dot = value.lastIndexOf('.');
    if (dot <= 0 || !extensions.contains(value.substring(dot))) return value;
    return value.substring(0, dot).trim();
  }

  static final _languageSuffix = RegExp(
    r'(?:[.\-_\s]+|[\[(（【])'
    r'(zh(?:[-_](?:hans(?:[-_]cn)?|hant(?:[-_](?:tw|hk|mo))?|cn|sg|tw|hk|mo))?'
    r'|zho|chi|chs|cht|sc|tc|简体|繁体|简中|繁中|中文|中字|汉化'
    r'|en(?:[-_](?:us|gb|au|ca|nz))?|eng|english|英文|英语'
    r'|ja(?:[-_]jp)?|jp|jpn|日本語|日语|日文'
    r'|ru(?:[-_]ru)?|ko(?:[-_]kr)?|kr|fr|de|es|it|pt|tl)'
    r'[\])）】]?$',
  );
  static final _workFolderPrefix = RegExp(r'^(?:rj|vj|bj)\d+[-_]');

  static String _stripLanguageSuffix(String value) =>
      value.replaceFirst(_languageSuffix, '').trim();

  static String? _lyricLanguage(String stem) {
    final tag = _languageSuffix
        .firstMatch(stem)
        ?.group(1)
        ?.replaceAll('_', '-');
    return switch (tag) {
      'zh' || 'zho' || 'chi' || '中文' || '中字' || '汉化' => 'zh',
      'zh-cn' ||
      'zh-sg' ||
      'zh-hans' ||
      'zh-hans-cn' ||
      'chs' ||
      'sc' ||
      '简体' ||
      '简中' => 'zh-cn',
      'zh-tw' ||
      'zh-hk' ||
      'zh-mo' ||
      'zh-hant' ||
      'zh-hant-tw' ||
      'zh-hant-hk' ||
      'zh-hant-mo' ||
      'cht' ||
      'tc' ||
      '繁体' ||
      '繁中' => 'zh-tw',
      'eng' || 'english' || '英文' || '英语' => 'en',
      'jp' || 'jpn' || '日本語' || '日语' || '日文' => 'ja',
      'kr' => 'ko',
      'tl' => 'und',
      _ => tag?.split('-').first,
    };
  }

  static int lyricLanguagePriority(
    String name, {
    required String language,
    String? directoryLanguage,
  }) {
    final target = language.toLowerCase();
    final stem = _stripKnownExtension(
      name.trim().toLowerCase(),
      _lyricExtensions,
    );
    final directoryTag = directoryLanguage?.toLowerCase();
    final tag =
        _lyricLanguage(stem) ??
        _lyricLanguage(_stripKnownExtension(stem, _audioExtensions)) ??
        (directoryTag != null && directoryTag.startsWith('zh-')
            ? _lyricLanguage('work-$directoryTag') ?? directoryTag
            : directoryTag);
    if (tag == target && tag != 'und') return 3;
    if (tag == 'zh' && target.startsWith('zh-')) return 2;
    if (!target.contains('-') && tag?.startsWith('$target-') == true) return 2;
    return tag == null ? 1 : 0;
  }

  static int _onlineLyricLanguagePriority(
    _LyricCandidate candidate,
    String language,
  ) {
    final folders = candidate.path.toLowerCase().split('/')..removeLast();
    String? directoryLanguage;
    for (final folder in folders.reversed) {
      if (!_workFolderPrefix.hasMatch(folder)) continue;
      directoryLanguage = _lyricLanguage(folder);
      if (directoryLanguage != null) break;
    }
    return lyricLanguagePriority(
      candidate.title,
      language: language,
      directoryLanguage: directoryLanguage,
    );
  }

  static List<_LyricCandidate> _trackMatchedLyrics(
    List<_LyricCandidate> candidates, {
    required String? trackTitle,
    required String? trackPath,
    String? language,
  }) {
    if (lyricMatchKey(trackTitle ?? '').isEmpty) return const [];
    final trackFolder = _parentPath(trackPath ?? '');
    final nameScores = <_LyricCandidate, int>{
      for (final candidate in candidates)
        candidate: lyricMatchScore(trackTitle ?? '', candidate.title),
    };
    var sameName = candidates
        .where((candidate) => (nameScores[candidate] ?? 0) > 0)
        .toList();
    // 部分作品的字幕仅保留曲目编号，或附加了额外标题/语言标签，无法与
    // 完整音频名相等。仅在没有完整匹配时，以同目录前置编号兜底。
    if (sameName.isEmpty) {
      final ordinal = lyricTrackOrdinal(trackTitle ?? '');
      if (ordinal != null) {
        sameName = candidates
            .where((candidate) => lyricTrackOrdinal(candidate.title) == ordinal)
            .toList();
      }
    }
    if (language == null) return sameName;
    final languageScores = {
      for (final candidate in sameName)
        candidate: _onlineLyricLanguagePriority(candidate, language),
    };
    sameName.sort((a, b) {
      final nameScore = (nameScores[b] ?? 0).compareTo(nameScores[a] ?? 0);
      if (nameScore != 0) return nameScore;
      final languageScore = languageScores[b]!.compareTo(languageScores[a]!);
      if (languageScore != 0) return languageScore;
      final aInTrackFolder = _parentPath(a.path) == trackFolder;
      final bInTrackFolder = _parentPath(b.path) == trackFolder;
      if (aInTrackFolder != bInTrackFolder) return aInTrackFolder ? -1 : 1;
      return _compareLyricCandidates(a, b);
    });
    return sameName;
  }

  static String? lyricTrackOrdinal(String name) {
    var stem = lyricMatchKey(name);
    // 删除开头的语言/字幕标签，例如 [CHS]、(字幕)。
    stem = stem.replaceFirst(RegExp(r'^\s*(?:\[[^\]]*\]|\([^)]*\))\s*'), '');
    final match = RegExp(
      r'^(?:track|tr|第)?\s*0*(\d{1,4})(?!\d)',
      caseSensitive: false,
    ).firstMatch(stem);
    final value = int.tryParse(match?.group(1) ?? '');
    return value?.toString();
  }

  static int _compareLyricCandidates(_LyricCandidate a, _LyricCandidate b) {
    final format = lyricFormatPriority(
      b.title,
    ).compareTo(lyricFormatPriority(a.title));
    if (format != 0) return format;
    final score = b.score.compareTo(a.score);
    if (score != 0) return score;
    return a.path.toLowerCase().compareTo(b.path.toLowerCase());
  }

  static String _parentPath(String path) {
    final i = path.lastIndexOf('/');
    return i < 0 ? '' : path.substring(0, i).toLowerCase();
  }

  /// 精确匹配当前媒体文件名及目录的歌词必须排在其它候选之前。
  static void _sortLyricCandidates(
    List<_LyricCandidate> candidates, {
    required String? trackTitle,
    required String? trackPath,
    required String language,
  }) {
    final matched = _trackMatchedLyrics(
      candidates,
      trackTitle: trackTitle,
      trackPath: trackPath,
      language: language,
    );
    final matchOrder = <_LyricCandidate, int>{
      for (var i = 0; i < matched.length; i++) matched[i]: i,
    };
    candidates.sort((a, b) {
      final aOrder = matchOrder[a] ?? candidates.length;
      final bOrder = matchOrder[b] ?? candidates.length;
      if (aOrder != bOrder) return aOrder.compareTo(bOrder);
      return _compareLyricCandidates(a, b);
    });
  }

  /// Parses LRC and common subtitle formats into timestamped lyric lines.
  static List<LyricLine> parseLyrics(String text) {
    final normalized = text.replaceFirst('\uFEFF', '').replaceAll('\r\n', '\n');
    final trimmed = normalized.trimLeft();
    if (trimmed.startsWith('WEBVTT')) return _parseTimedSubtitles(normalized);
    if (RegExp(r'^\s*\[Events\]', multiLine: true).hasMatch(normalized) ||
        RegExp(r'^\s*Dialogue\s*:', multiLine: true).hasMatch(normalized)) {
      return _parseAss(normalized);
    }
    if (RegExp(
      r'^\s*(?:\d+\s*\n)?\d{1,2}:\d{2}:\d{2}[,.]\d{1,3}\s*-->',
      multiLine: true,
    ).hasMatch(normalized)) {
      return _parseTimedSubtitles(normalized);
    }
    return parseLrc(normalized);
  }

  static List<LyricLine> parseLrc(String text) {
    final lines = <LyricLine>[];
    final re = RegExp(r'\[(\d+):(\d{1,2})(?:[.:](\d{1,3}))?\]');
    for (final raw in text.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final matches = re.allMatches(line).toList();
      if (matches.isEmpty) continue;
      final content = line.substring(matches.last.end).trim();
      for (final m in matches) {
        final mm = int.parse(m.group(1)!);
        final ss = int.parse(m.group(2)!);
        final timeMs = (mm * 60 + ss) * 1000 + _fractionMs(m.group(3));
        lines.add(LyricLine(timeMs, content, content));
      }
    }
    return _sortedLyrics(lines);
  }

  static List<LyricLine> _parseTimedSubtitles(String text) {
    final lines = <LyricLine>[];
    final blocks = text.replaceAll('\r\n', '\n').split(RegExp(r'\n\s*\n'));
    final timing = RegExp(
      r'^\s*(\d{1,2}:\d{2}:\d{2}[,.]\d{1,3}|\d{1,2}:\d{2}[,.]\d{1,3})\s*-->.*$',
    );
    for (final block in blocks) {
      final blockLines = block.split('\n');
      var timingIndex = -1;
      RegExpMatch? match;
      for (var i = 0; i < blockLines.length; i++) {
        final candidate = timing.firstMatch(blockLines[i]);
        if (candidate != null) {
          timingIndex = i;
          match = candidate;
          break;
        }
      }
      if (match == null) continue;
      final content = _cleanSubtitleText(
        blockLines.skip(timingIndex + 1).join('\n'),
      );
      if (content.isEmpty) continue;
      final timeMs = _parseSubtitleTimeMs(match.group(1)!);
      if (timeMs != null) lines.add(LyricLine(timeMs, content, content));
    }
    return _sortedLyrics(lines);
  }

  static List<LyricLine> _parseAss(String text) {
    final lines = <LyricLine>[];
    for (final raw in text.replaceAll('\r\n', '\n').split('\n')) {
      final line = raw.trim();
      if (!line.toLowerCase().startsWith('dialogue:')) continue;
      final fields = line.substring(line.indexOf(':') + 1).split(',');
      if (fields.length < 10) continue;
      final timeMs = _parseSubtitleTimeMs(fields[1].trim());
      if (timeMs == null) continue;
      final content = _cleanSubtitleText(fields.sublist(9).join(','));
      if (content.isNotEmpty) lines.add(LyricLine(timeMs, content, content));
    }
    return _sortedLyrics(lines);
  }

  static List<LyricLine> _sortedLyrics(List<LyricLine> lines) {
    lines.sort((a, b) => a.timeMs.compareTo(b.timeMs));
    return lines;
  }

  static final _subtitleTimestamp = RegExp(
    r'^(?:(\d+):)?(\d+):(\d+)(?:[,.](\d+))?$',
  );

  static int? _parseSubtitleTimeMs(String value) {
    final match = _subtitleTimestamp.firstMatch(value);
    if (match == null) return null;
    final hours = int.tryParse(match.group(1) ?? '0');
    final minutes = int.tryParse(match.group(2)!);
    final seconds = int.tryParse(match.group(3)!);
    if (hours == null || minutes == null || seconds == null) return null;
    return (hours * 3600 + minutes * 60 + seconds) * 1000 +
        _fractionMs(match.group(4));
  }

  static int _fractionMs(String? digits) =>
      int.parse((digits ?? '').padRight(3, '0').substring(0, 3));

  static String _cleanSubtitleText(String value) {
    return value
        .replaceAll(r'\N', '\n')
        .replaceAll(r'\n', '\n')
        .replaceAll(RegExp(r'\{[^}]*\}'), '')
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .join('\n');
  }

  /// 将 asmr.one 与 kikoeru-express 的曲目树统一为客户端模型。
  /// 自建站返回的 mediaStreamUrl 通常是相对地址，必须按该站点的 base
  /// 解析；否则播放器会把它当成本地路径，无法打开媒体或歌词文件。
  static List<MediaNode> parseMediaNodes(
    dynamic list, {
    required String base,
  }) => _parseNodes(list, '', base);

  static List<MediaNode> _parseNodes(
    dynamic list,
    String parentPath,
    String base,
  ) {
    if (list is! List) return const [];
    final stack = [_ParseMediaFrame(list, parentPath)];
    while (stack.isNotEmpty) {
      final frame = stack.last;
      if (frame.cursor == frame.raw.length) {
        _sortMediaLevel(frame.nodes);
        stack.removeLast();
        if (stack.isEmpty) return frame.nodes;
        final parent = frame.parent!;
        stack.last.nodes.add(
          MediaNode(
            title: parent.title,
            type: parent.type,
            path: parent.path,
            url: parent.url,
            downloadUrl: parent.downloadUrl,
            duration: parent.duration,
            children: frame.nodes,
          ),
        );
        continue;
      }
      final m = frame.raw[frame.cursor++] as Map<String, dynamic>;
      final title = m['title'] as String? ?? '';
      final type = m['type'] as String? ?? 'folder';
      final path = frame.parentPath.isEmpty
          ? title
          : '${frame.parentPath}/$title';
      final raw = m['children'];
      final hash = m['hash']?.toString();
      final rawDownloadUrl =
          m['mediaDownloadUrl'] as String? ??
          m['downloadUrl'] as String? ??
          m['mediaUrl'] as String? ??
          m['mediaStreamUrl'] as String? ??
          m['streamUrl'] as String? ??
          m['url'] as String? ??
          (hash != null ? '/api/media/stream/$hash' : null);
      final rawStreamUrl =
          m['mediaStreamUrl'] as String? ??
          m['streamUrl'] as String? ??
          m['mediaUrl'] as String? ??
          m['url'] as String? ??
          rawDownloadUrl;
      final url = rawStreamUrl == null
          ? null
          : _resolveMediaUrl(base, rawStreamUrl);
      final downloadUrl = rawDownloadUrl == null
          ? null
          : _resolveMediaUrl(base, rawDownloadUrl);
      final node = MediaNode(
        title: title,
        type: type,
        path: path,
        url: url,
        downloadUrl: downloadUrl,
        duration: (m['duration'] as num?)?.toInt() ?? 0,
      );
      if (raw is List) {
        stack.add(_ParseMediaFrame(raw, path, parent: node));
      } else {
        frame.nodes.add(node);
      }
    }
    return const [];
  }

  /// 为已保存的媒体树补上与在线曲目相同的同级排序，不修改下载记录。
  static List<MediaNode> sortedMediaNodes(List<MediaNode> nodes) {
    final stack = [_SortMediaFrame(nodes)];
    while (stack.isNotEmpty) {
      final frame = stack.last;
      if (frame.cursor == frame.original.length) {
        _sortMediaLevel(frame.sorted);
        stack.removeLast();
        if (stack.isEmpty) return frame.sorted;
        final parent = frame.parent!;
        stack.last.sorted.add(
          MediaNode(
            title: parent.title,
            type: parent.type,
            path: parent.path,
            url: parent.url,
            downloadUrl: parent.downloadUrl,
            duration: parent.duration,
            children: frame.sorted,
          ),
        );
        continue;
      }
      final node = frame.original[frame.cursor++];
      stack.add(_SortMediaFrame(node.children, parent: node));
    }
    return const [];
  }

  static void _sortMediaLevel(List<MediaNode> nodes) {
    if (nodes.length < 2) return;
    final keys = {
      for (final (index, node) in nodes.indexed)
        node: (index: index, parts: MediaTitleOrder.parts(node.title)),
    };
    nodes.sort((a, b) {
      final aKey = keys[a]!;
      final bKey = keys[b]!;
      final byTitle = MediaTitleOrder.compare(aKey.parts, bKey.parts);
      if (byTitle != 0) return byTitle;
      if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
      return aKey.index.compareTo(bKey.index);
    });
  }

  static String _resolveMediaUrl(String base, String value) {
    final parsed = Uri.tryParse(value);
    if (parsed != null && parsed.hasScheme) return parsed.toString();
    return Uri.parse(
      '${base.replaceFirst(RegExp(r'/+$'), '')}/',
    ).resolve(value).toString();
  }
}
