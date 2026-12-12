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
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${months[dt.month - 1]} ${dt.day}, ${_two(dt.hour)}:${_two(dt.minute)}';
  }

  static String _two(int v) => v.toString().padLeft(2, '0');

  static String extensionOf(String name) {
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }

  static FileCategory categorize(String name, String? mimeType, {bool isFolder = false}) {
    if (isFolder) return FileCategory.folder;
    final ext = extensionOf(name);
    final mime = (mimeType ?? '').toLowerCase();

    if (mime.startsWith('image/') ||
        const {'jpg', 'jpeg', 'png', 'webp', 'gif', 'heic', 'bmp', 'svg'}.contains(ext)) {
      return FileCategory.image;
    }
    if (mime.startsWith('video/') ||
        const {'mp4', 'mov', 'mkv', 'webm', 'avi', 'm4v'}.contains(ext)) {
      return FileCategory.video;
    }
    if (mime.startsWith('audio/') ||
        const {'mp3', 'flac', 'wav', 'aac', 'ogg', 'm4a', 'opus'}.contains(ext)) {
      return FileCategory.audio;
    }
    if (const {'zip', 'rar', '7z', 'tar', 'gz', 'bz2', 'xz'}.contains(ext) ||
        mime.contains('zip') ||
        mime.contains('tar') ||
        mime.contains('compressed')) {
      return FileCategory.archive;
    }
    if (const {
      'md', 'json', 'txt', 'csv', 'py', 'js', 'ts', 'tsx', 'jsx',
      'rs', 'dart', 'yaml', 'yml', 'xml', 'html', 'css', 'sql', 'sh', 'toml'
    }.contains(ext)) {
      return FileCategory.code;
    }
    if (const {'iso', 'dmg', 'exe', 'msi', 'apk', 'appimage', 'deb', 'rpm'}.contains(ext)) {
      return FileCategory.executable;
    }
    if (mime.contains('pdf') ||
        const {'pdf', 'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx', 'rtf', 'odt'}.contains(ext)) {
      return FileCategory.document;
    }
    return FileCategory.other;
  }

  static String shortSha(String? sha256) {
    if (sha256 == null || sha256.length < 10) return sha256 ?? '—';
    return '${sha256.substring(0, 4)}...${sha256.substring(sha256.length - 4)}';
  }

  static bool isValidNodeName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return false;
    if (trimmed.contains('/') || trimmed.contains('\u0000')) return false;
    if (trimmed == '.' || trimmed == '..') return false;
    return true;
  }
}
