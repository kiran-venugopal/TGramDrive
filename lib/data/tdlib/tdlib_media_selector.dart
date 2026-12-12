import 'dart:math';

enum TdlibMediaVariant {
  /// Small thumbnail for file rows/cards (160–400px, minithumbnail fallback).
  thumbnail,

  /// Medium-clarity preview for full-screen preview (600–1400px photo size
  /// or >= 240px server thumbnail; never falls back to blurry minithumbnail).
  preview,
}

/// Selects the best TDLib `file_id` (and optional `minithumbnail` base64)
/// from a TDLib `message` map for either small grid/list thumbnails or
/// medium-resolution previews.
({int? fileId, String? minithumbnailBase64}) selectTdlibMediaPreview(
  Map<String, dynamic> message, {
  required TdlibMediaVariant variant,
}) {
  final content = message['content'] as Map<String, dynamic>? ?? const {};
  final cType = content['@type'] as String?;

  if (cType == 'messagePhoto') {
    final photo = content['photo'] as Map<String, dynamic>? ?? const {};
    final miniMap = photo['minithumbnail'] as Map<String, dynamic>?;
    String? miniB64;
    if (variant == TdlibMediaVariant.thumbnail) {
      miniB64 = miniMap?['data'] as String?;
    }
    final sizes = (photo['sizes'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    if (sizes.isEmpty) {
      return (fileId: null, minithumbnailBase64: miniB64);
    }

    if (variant == TdlibMediaVariant.thumbnail) {
      Map<String, dynamic> chosen = sizes.first;
      for (final s in sizes) {
        final w = (s['width'] as num?)?.toInt() ?? 0;
        if (w >= 160 && w <= 400) {
          chosen = s;
          break;
        }
      }
      return (
        fileId: (chosen['photo']?['id'] as num?)?.toInt(),
        minithumbnailBase64: miniB64,
      );
    }

    // Medium-clarity preview: prefer largest size within 600..1400px (e.g. 'y' 1280px or 'x' 800px),
    // otherwise smallest > 1400px, otherwise largest >= 320px.
    Map<String, dynamic>? bestMedium;
    int bestMediumDim = -1;
    Map<String, dynamic>? smallestLarge;
    int smallestLargeDim = 1 << 30;
    Map<String, dynamic>? bestFallback;
    int bestFallbackDim = -1;

    for (final s in sizes) {
      final w = (s['width'] as num?)?.toInt() ?? 0;
      final h = (s['height'] as num?)?.toInt() ?? 0;
      final dim = max(w, h);
      final id = (s['photo']?['id'] as num?)?.toInt();
      if (id == null) continue;

      if (dim >= 600 && dim <= 1400 && dim > bestMediumDim) {
        bestMedium = s;
        bestMediumDim = dim;
      } else if (dim > 1400 && dim < smallestLargeDim) {
        smallestLarge = s;
        smallestLargeDim = dim;
      } else if (dim >= 320 && dim > bestFallbackDim) {
        bestFallback = s;
        bestFallbackDim = dim;
      }
    }

    final chosen = bestMedium ?? bestFallback ?? smallestLarge;
    return (
      fileId: (chosen?['photo']?['id'] as num?)?.toInt(),
      minithumbnailBase64: null,
    );
  }

  if (cType == 'messageVideo' ||
      cType == 'messageDocument' ||
      cType == 'messageAnimation') {
    final key = cType == 'messageVideo'
        ? 'video'
        : (cType == 'messageAnimation' ? 'animation' : 'document');
    final media = content[key] as Map<String, dynamic>? ?? const {};
    final thumb = media['thumbnail'] as Map<String, dynamic>?;
    final thumbFileId = (thumb?['file']?['id'] as num?)?.toInt();

    if (variant == TdlibMediaVariant.thumbnail) {
      return (
        fileId: thumbFileId,
        minithumbnailBase64: media['minithumbnail']?['data'] as String?,
      );
    }

    final tw = (thumb?['width'] as num?)?.toInt() ?? 0;
    final th = (thumb?['height'] as num?)?.toInt() ?? 0;
    final dim = max(tw, th);
    // Use server-generated thumbnail only when it is not a tiny icon (< 240px).
    final usable = thumbFileId != null && ((tw == 0 && th == 0) || dim >= 240);
    return (
      fileId: usable ? thumbFileId : null,
      minithumbnailBase64: null,
    );
  }

  return (fileId: null, minithumbnailBase64: null);
}
