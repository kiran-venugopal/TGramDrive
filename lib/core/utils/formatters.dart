import 'dart:math';
import 'package:uuid/uuid.dart';

enum FileCategory {
  folder,
  document,
  image,
  video,
  audio,
  archive,
  code,
  executable,
  other,
}

class Formatters {
  Formatters._();

  static const _uuid = Uuid();
  static final _random = Random.secure();

  static const Set<String> videoExtensions = {
    'mp4',
    'm4v',
    'mkv',
    'avi',
    'webm',
    'mov',
    'flv',
    'f4v',
    'ts',
    'm2ts',
    'mts',
    'wmv',
    'asf',
    'mpg',
    'mpeg',
    'm2v',
    'mpv',
    '3gp',
    '3g2',
    'ogv',
    'divx',
    'vob',
    'rm',
    'rmvb',
    'mxf',
    'wtv',
    'nut',
  };

  static const Set<String> audioExtensions = {
    'mp3',
    'flac',
    'wav',
    'aac',
    'ogg',
    'oga',
    'm4a',
    'opus',
    'wma',
    'alac',
    'aiff',
    'ac3',
    'dts',
    'mka',
  };

  static const Set<String> imageExtensions = {
    'jpg',
    'jpeg',
    'png',
    'webp',
    'gif',
    'heic',
    'heif',
    'bmp',
    'svg',
    'avif',
  };

  static const Set<String> spreadsheetExtensions = {
    'xls',
    'xlsx',
    'csv',
    'ods',
    'tsv',
  };

  /// Generates a time-ordered UUIDv7 string matching the PRD schema spec.
  static String newUuidV7() {
    try {
      return _uuid.v7();
    } catch (_) {
      final ms = DateTime.now().millisecondsSinceEpoch;
      final bytes = List<int>.generate(16, (_) => _random.nextInt(256));
      bytes[0] = (ms >> 40) & 0xFF;
      bytes[1] = (ms >> 32) & 0xFF;
      bytes[2] = (ms >> 24) & 0xFF;
      bytes[3] = (ms >> 16) & 0xFF;
      bytes[4] = (ms >> 8) & 0xFF;
      bytes[5] = ms & 0xFF;
      bytes[6] = (bytes[6] & 0x0F) | 0x70;
      bytes[8] = (bytes[8] & 0x3F) | 0x80;
      final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
    }
  }

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var value = bytes.toDouble();
    var unitIdx = 0;
    while (value >= 1024 && unitIdx < units.length - 1) {
      value /= 1024;
      unitIdx++;
    }
    if (unitIdx == 0) return '$bytes B';
    if (value >= 100) return '${value.toStringAsFixed(0)} ${units[unitIdx]}';
    if (value >= 10) return '${value.toStringAsFixed(1)} ${units[unitIdx]}';
    return '${value.toStringAsFixed(2)} ${units[unitIdx]}';
  }

  static String formatSpeed(double bytesPerSec) {
    if (bytesPerSec <= 0) return '0 KB/s';
    return '${formatBytes(bytesPerSec.round())}/s';
  }

  static const List<String> _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  static String formatRelativeDate(int epochMs) {
    if (epochMs <= 0) return '—';
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24 && dt.day == now.day) {
      return 'Today, ${_two(dt.hour)}:${_two(dt.minute)}';
    }
    if (diff.inHours < 48 && now.day - dt.day == 1) {
      return 'Yesterday';
    }
    return '${_months[dt.month - 1]} ${dt.day}, ${_two(dt.hour)}:${_two(dt.minute)}';
  }

  static String formatDateGroupLabel(int epochMs) {
    if (epochMs <= 0) return 'Unknown';
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(dt.year, dt.month, dt.day);
    final dayDiff = today.difference(target).inDays;
    if (dayDiff == 0) return 'Today';
    if (dayDiff == 1) return 'Yesterday';
    if (dt.year == now.year) {
      return '${_months[dt.month - 1]} ${dt.day}';
    }
    return '${_months[dt.month - 1]} ${dt.day}, ${dt.year}';
  }

  static String formatShortDate(int epochMs) {
    if (epochMs <= 0) return '—';
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
    return '${_months[dt.month - 1]} ${dt.day}, ${dt.year}';
  }

  static String formatTimeOnly(int epochMs) {
    if (epochMs <= 0) return '—';
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
    return '${_two(dt.hour)}:${_two(dt.minute)}';
  }

  static String formatDuration(Duration d) {
    if (d <= Duration.zero) return '0:00';
    final hours = d.inHours;
    final mins = d.inMinutes.remainder(60);
    final secs = d.inSeconds.remainder(60);
    if (hours > 0) {
      return '$hours:${_two(mins)}:${_two(secs)}';
    }
    return '$mins:${_two(secs)}';
  }

  static String _two(int v) => v.toString().padLeft(2, '0');

  static String extensionOf(String name) {
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }

  static bool isSpreadsheet(String name) =>
      spreadsheetExtensions.contains(extensionOf(name));

  static FileCategory categorize(
    String name,
    String? mimeType, {
    bool isFolder = false,
  }) {
    if (isFolder) return FileCategory.folder;
    final ext = extensionOf(name);
    final mime = (mimeType ?? '').toLowerCase();

    if (mime.startsWith('image/') || imageExtensions.contains(ext)) {
      return FileCategory.image;
    }
    if (mime.startsWith('video/') ||
        videoExtensions.contains(ext) ||
        mime == 'application/x-matroska' ||
        mime == 'application/vnd.rn-realmedia' ||
        mime == 'application/vnd.rn-realmedia-vbr' ||
        mime == 'application/mxf' ||
        mime == 'application/x-mpegurl') {
      return FileCategory.video;
    }
    if (mime.startsWith('audio/') || audioExtensions.contains(ext)) {
      return FileCategory.audio;
    }
    if (const {'zip', 'rar', '7z', 'tar', 'gz', 'bz2', 'xz'}.contains(ext) ||
        mime.contains('zip') ||
        mime.contains('tar') ||
        mime.contains('compressed')) {
      return FileCategory.archive;
    }
    if (const {
      'md',
      'json',
      'txt',
      'py',
      'js',
      'ts',
      'tsx',
      'jsx',
      'rs',
      'dart',
      'yaml',
      'yml',
      'xml',
      'html',
      'css',
      'sql',
      'sh',
      'toml',
    }.contains(ext)) {
      return FileCategory.code;
    }
    if (const {'iso', 'dmg', 'exe', 'msi', 'apk', 'appimage', 'deb', 'rpm'}
        .contains(ext)) {
      return FileCategory.executable;
    }
    if (mime.contains('pdf') ||
        const {
          'pdf',
          'doc',
          'docx',
          'xls',
          'xlsx',
          'csv',
          'tsv',
          'ods',
          'ppt',
          'pptx',
          'rtf',
          'odt',
        }.contains(ext)) {
      return FileCategory.document;
    }
    return FileCategory.other;
  }

  /// Resolves an accurate container MIME type for media streaming (native & Web).
  /// Telegram frequently sends video documents with `application/octet-stream`.
  static String resolveMediaMimeType(String fileName, String? storedMimeType) {
    final ext = extensionOf(fileName);
    switch (ext) {
      case 'mp4':
      case 'm4v':
        return 'video/mp4';
      case 'webm':
        return 'video/webm';
      case 'mov':
        return 'video/quicktime';
      case 'mkv':
        return 'video/x-matroska';
      case 'avi':
      case 'divx':
        return 'video/x-msvideo';
      case 'flv':
      case 'f4v':
        return 'video/x-flv';
      case 'ts':
      case 'm2ts':
      case 'mts':
        return 'video/mp2t';
      case 'wmv':
      case 'asf':
        return 'video/x-ms-wmv';
      case 'mpg':
      case 'mpeg':
      case 'm2v':
      case 'vob':
        return 'video/mpeg';
      case '3gp':
        return 'video/3gpp';
      case '3g2':
        return 'video/3gpp2';
      case 'ogv':
        return 'video/ogg';
      case 'rm':
      case 'rmvb':
        return 'application/vnd.rn-realmedia-vbr';
      case 'mxf':
        return 'application/mxf';
      case 'mp3':
        return 'audio/mpeg';
      case 'm4a':
      case 'aac':
        return 'audio/mp4';
      case 'ogg':
      case 'oga':
      case 'opus':
        return 'audio/ogg';
      case 'wav':
        return 'audio/wav';
      case 'flac':
        return 'audio/flac';
      case 'wma':
        return 'audio/x-ms-wma';
      case 'mka':
        return 'audio/x-matroska';
      case 'ac3':
        return 'audio/ac3';
    }
    final m = storedMimeType?.trim();
    if (m != null && m.isNotEmpty && m != 'application/octet-stream') {
      return m;
    }
    return 'application/octet-stream';
  }

  static String shortSha(String? sha256) {
    if (sha256 == null || sha256.length < 10) return sha256 ?? '—';
    return '${sha256.substring(0, 4)}...${sha256.substring(sha256.length - 4)}';
  }

  static bool isValidNodeName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return false;
    if (trimmed.contains('/') ||
        trimmed.contains('\\') ||
        RegExp(r'[\x00-\x1F\x7F]').hasMatch(trimmed)) {
      return false;
    }
    if (trimmed == '.' || trimmed == '..') return false;
    return true;
  }

  /// Strips directory components and unsafe filesystem/header characters from [raw].
  static String sanitizeFileName(String raw, {String fallback = 'file'}) {
    final base = raw
        .split(RegExp(r'[/\\]'))
        .last
        .replaceAll(RegExp(r'[\x00-\x1F\x7F:]'), '_')
        .trim();
    if (base.isEmpty || base == '.' || base == '..') {
      return fallback;
    }
    if (base.length > 200) {
      return base.substring(0, 200);
    }
    return base;
  }
}
