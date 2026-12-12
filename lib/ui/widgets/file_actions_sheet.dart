import 'package:flutter/material.dart';
import '../../app/theme/tgram_colors.dart';
import '../../app/theme/tgram_typography.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/fs_node.dart';
import 'file_icon_tile.dart';

enum FileActionChoice {
  open,
  rename,
  move,
  copyRef,
  copyAppLink,
  tagsAndNote,
  toggleOffline,
  toggleStar,
  share,
  saveAs,
  trash,
  restore,
  deleteForever,
}

class FileActionsSheet extends StatelessWidget {
  const FileActionsSheet({
    super.key,
    required this.node,
  });

  final FsNode node;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      decoration: BoxDecoration(
        color: p.surfaceContainer,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        border: Border.all(color: p.outlineVariant),
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: p.outlineVariant,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  FileIconTile(node: node, size: 44),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          node.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${Formatters.formatBytes(node.sizeBytes)} • ${node.sourceTitle ?? 'My Folders'}',
                          style: TGramTypography.mono(
                            fontSize: 12,
                            color: p.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Divider(color: p.outlineVariant, height: 1),
              const SizedBox(height: 8),
              if (!node.isTrashed) ...[
                _actionTile(
                  context,
                  icon: node.isFolder ? Icons.folder_open : Icons.visibility_rounded,
                  label: node.isFolder ? 'Open folder' : 'Preview / Stream',
                  choice: FileActionChoice.open,
                ),
                _actionTile(
                  context,
                  icon: Icons.edit_rounded,
                  label: 'Rename',
                  choice: FileActionChoice.rename,
                ),
                _actionTile(
                  context,
                  icon: Icons.drive_file_move_rounded,
                  label: 'Move to folder',
                  choice: FileActionChoice.move,
                ),
                if (!node.isFolder)
                  _actionTile(
                    context,
                    icon: Icons.file_copy_rounded,
                    label: 'Copy reference to folder',
                    choice: FileActionChoice.copyRef,
                  ),
                _actionTile(
                  context,
                  icon: Icons.link_rounded,
                  label: 'Copy App Link',
                  choice: FileActionChoice.copyAppLink,
                ),
                _actionTile(
                  context,
                  icon: Icons.label_rounded,
                  label: 'Tags & Note',
                  choice: FileActionChoice.tagsAndNote,
                ),
                _actionTile(
                  context,
                  icon: node.isOfflinePinned
                      ? Icons.offline_pin_rounded
                      : Icons.offline_pin_outlined,
                  label: node.isOfflinePinned
                      ? 'Remove Offline Pin'
                      : 'Make Available Offline',
                  choice: FileActionChoice.toggleOffline,
                ),
                _actionTile(
                  context,
                  icon: node.isStarred ? Icons.star_rounded : Icons.star_border_rounded,
                  label: node.isStarred ? 'Remove Star' : 'Star / Favorite',
                  choice: FileActionChoice.toggleStar,
                ),
                if (!node.isFolder) ...[
                  _actionTile(
                    context,
                    icon: Icons.share_rounded,
                    label: 'Share',
                    choice: FileActionChoice.share,
                  ),
                  _actionTile(
                    context,
                    icon: Icons.download_rounded,
                    label: 'Save As...',
                    choice: FileActionChoice.saveAs,
                  ),
                ],
                const SizedBox(height: 8),
                Divider(color: p.outlineVariant, height: 1),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () =>
                        Navigator.of(context).pop(FileActionChoice.trash),
                    style: FilledButton.styleFrom(
                      backgroundColor: TGramColors.darkErrorContainer,
                      foregroundColor: TGramColors.darkOnErrorContainer,
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    label: Text(node.isFolder ? 'Move Folder to Trash' : 'Move to Trash'),
                  ),
                ),
              ] else ...[
                _actionTile(
                  context,
                  icon: Icons.restore_from_trash_rounded,
                  label: 'Restore',
                  choice: FileActionChoice.restore,
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () =>
                        Navigator.of(context).pop(FileActionChoice.deleteForever),
                    style: FilledButton.styleFrom(
                      backgroundColor: TGramColors.darkErrorContainer,
                      foregroundColor: TGramColors.darkOnErrorContainer,
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    icon: const Icon(Icons.delete_forever_rounded, size: 18),
                    label: const Text('Delete Forever'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _actionTile(
    BuildContext context, {
    required IconData icon,
    required String label,
    required FileActionChoice choice,
  }) {
    final p = context.palette;
    return ListTile(
      dense: true,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      leading: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: p.surfaceContainerHigh,
          shape: BoxShape.circle,
        ),
        child: Icon(icon, size: 18, color: TGramColors.brandBlue),
      ),
      title: Text(label, style: Theme.of(context).textTheme.bodyMedium),
      trailing: Icon(Icons.chevron_right, size: 18, color: p.onSurfaceVariant),
      onTap: () => Navigator.of(context).pop(choice),
    );
  }
}
