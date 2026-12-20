import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/router/app_providers.dart';
import '../../app/theme/tgram_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/fs_node.dart';

class FileIconTile extends StatelessWidget {
  const FileIconTile({
    super.key,
    required this.node,
    this.size = 40,
    this.highlighted = false,
    this.borderRadius = 8,
  });

  final FsNode node;
  final double size;
  final bool highlighted;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final ext = Formatters.extensionOf(node.name);
    final icon = _iconFor(node, ext);
    final fg = _colorFor(context, node, ext);

    final bg = highlighted
        ? p.primaryContainer.withValues(alpha: 0.18)
        : (node.isFolder
            ? p.primaryContainer.withValues(alpha: 0.14)
            : p.surfaceContainer);

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      child: Icon(icon, size: size * 0.52, color: fg),
    );
  }

  static Color _colorFor(BuildContext context, FsNode node, String ext) {
    final p = context.palette;
    final cs = Theme.of(context).colorScheme;
    if (node.isFolder) return p.primary;
    if (ext == 'pdf' || ext == 'svg') return p.primary;
    if (const {'ppt', 'pptx'}.contains(ext)) return p.tertiary;
    if (Formatters.isSpreadsheet(node.name) ||
        node.category == FileCategory.code) {
      return cs.secondary;
    }
    return switch (node.category) {
      FileCategory.image => p.primary,
      FileCategory.video => p.primary,
      FileCategory.audio => p.primary,
      FileCategory.document => p.primary,
      FileCategory.executable => p.tertiary,
      _ => p.onSurfaceVariant,
    };
  }

  static IconData _iconFor(FsNode node, String ext) {
    if (node.isFolder) return Icons.folder_rounded;
    if (ext == 'pdf') return Icons.picture_as_pdf_rounded;
    if (ext == 'svg') return Icons.draw_rounded;
    if (const {'doc', 'docx', 'rtf', 'odt'}.contains(ext)) {
      return Icons.description_rounded;
    }
    if (const {'xls', 'xlsx', 'ods'}.contains(ext)) {
      return Icons.table_chart_rounded;
    }
    if (const {'csv', 'tsv'}.contains(ext)) {
      return Icons.analytics_rounded;
    }
    if (const {'ppt', 'pptx'}.contains(ext)) {
      return Icons.slideshow_rounded;
    }
    if (const {'md', 'txt'}.contains(ext)) return Icons.code_rounded;
    return switch (node.category) {
      FileCategory.image => Icons.image_rounded,
      FileCategory.video => Icons.play_circle_filled_rounded,
      FileCategory.audio => Icons.graphic_eq_rounded,
      FileCategory.archive => Icons.folder_zip_rounded,
      FileCategory.code => Icons.code_rounded,
      FileCategory.executable => Icons.album_rounded,
      _ => Icons.insert_drive_file_rounded,
    };
  }
}

/// Renders an image/video thumbnail on demand (backed by Telegram thumbnails
/// and cached bytes) with graceful fallback to [FileIconTile].
class FileThumbnailTile extends ConsumerStatefulWidget {
  const FileThumbnailTile({
    super.key,
    required this.node,
    this.width,
    this.height,
    this.iconSize = 40,
    this.highlighted = false,
    this.borderRadius = 8,
    this.fillContainer = false,
    this.showVideoBadge = true,
  });

  final FsNode node;
  final double? width;
  final double? height;
  final double iconSize;
  final bool highlighted;
  final double borderRadius;
  final bool fillContainer;
  final bool showVideoBadge;

  @override
  ConsumerState<FileThumbnailTile> createState() => _FileThumbnailTileState();
}

class _FileThumbnailTileState extends ConsumerState<FileThumbnailTile> {
  Uint8List? _bytes;
  String? _loadedNodeId;

  bool get _supportsThumb =>
      !widget.node.isFolder &&
      !widget.node.isMissingOnTelegram &&
      widget.node.backingMessage != null &&
      (widget.node.category == FileCategory.image ||
          widget.node.category == FileCategory.video);

  @override
  void initState() {
    super.initState();
    _maybeLoad();
  }

  @override
  void didUpdateWidget(covariant FileThumbnailTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.node.id != widget.node.id ||
        oldWidget.node.backingMessage?.messageId !=
            widget.node.backingMessage?.messageId) {
      _bytes = null;
      _loadedNodeId = null;
      _maybeLoad();
    }
  }

  void _maybeLoad() {
    if (!_supportsThumb) return;
    final targetId = widget.node.id;
    _loadedNodeId = targetId;
    ref.read(workspaceProvider.notifier).loadThumbnailBytes(widget.node).then((b) {
      if (!mounted || _loadedNodeId != targetId) return;
      if (b != null && b.isNotEmpty) {
        setState(() => _bytes = b);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final fallback = widget.fillContainer
        ? Container(
            color: p.surfaceContainer,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Center(
                  child: FileIconTile(
                    node: widget.node,
                    size: widget.iconSize,
                    highlighted: widget.highlighted,
                    borderRadius: widget.borderRadius,
                  ),
                ),
                if (widget.showVideoBadge &&
                    widget.node.category == FileCategory.video)
                  Positioned(
                    top: 8,
                    right: 8,
                    child: _videoCornerBadge(),
                  ),
              ],
            ),
          )
        : FileIconTile(
            node: widget.node,
            size: widget.iconSize,
            highlighted: widget.highlighted,
            borderRadius: widget.borderRadius,
          );

    if (_bytes == null) return fallback;

    final isVideo = widget.node.category == FileCategory.video;
    final image = Image.memory(
      _bytes!,
      fit: BoxFit.cover,
      width: widget.fillContainer
          ? double.infinity
          : (widget.width ?? widget.iconSize),
      height: widget.fillContainer
          ? double.infinity
          : (widget.height ?? widget.iconSize),
      cacheWidth: widget.fillContainer ? 480 : 120,
      errorBuilder: (_, _, _) => fallback,
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.borderRadius),
      child: SizedBox(
        width: widget.fillContainer
            ? double.infinity
            : (widget.width ?? widget.iconSize),
        height: widget.fillContainer
            ? double.infinity
            : (widget.height ?? widget.iconSize),
        child: Stack(
          fit: StackFit.expand,
          children: [
            image,
            if (widget.showVideoBadge && isVideo)
              if (widget.fillContainer)
                Positioned(
                  top: 8,
                  right: 8,
                  child: _videoCornerBadge(),
                )
              else
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.62),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 14,
                    ),
                  ),
                ),
          ],
        ),
      ),
    );
  }

  Widget _videoCornerBadge() {
    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.65),
        shape: BoxShape.circle,
      ),
      child: const Icon(
        Icons.play_arrow_rounded,
        color: Colors.white,
        size: 18,
      ),
    );
  }
}
