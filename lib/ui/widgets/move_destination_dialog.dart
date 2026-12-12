import 'package:flutter/material.dart';
import '../../app/theme/tgram_colors.dart';
import '../../app/theme/tgram_theme.dart';
import '../../data/models/fs_node.dart';

/// Destination folder picker used by Move and Copy Reference actions.
class MoveDestinationDialog extends StatefulWidget {
  const MoveDestinationDialog({
    super.key,
    required this.folders,
    required this.excludedIds,
    this.title = 'Move to folder',
    this.actionLabel = 'Move Here',
  });

  final List<FsNode> folders;
  final Set<String> excludedIds;
  final String title;
  final String actionLabel;

  @override
  State<MoveDestinationDialog> createState() => _MoveDestinationDialogState();
}

class _MoveDestinationDialogState extends State<MoveDestinationDialog> {
  String? _selectedFolderId; // null = Root (My Folders)

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final available = widget.folders
        .where((f) => !widget.excludedIds.contains(f.id))
        .toList();

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420, maxHeight: 480),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.drive_file_move_rounded,
                      color: TGramColors.brandBlue),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(widget.title,
                        style: Theme.of(context).textTheme.headlineSmall),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    color: p.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: p.outlineVariant),
                  ),
                  child: ListView(
                    children: [
                      ListTile(
                        selected: _selectedFolderId == null,
                        selectedTileColor: p.surfaceVariant,
                        leading: const Icon(Icons.home_rounded,
                            color: TGramColors.brandBlue),
                        title: const Text('My Folders (Root)'),
                        onTap: () => setState(() => _selectedFolderId = null),
                      ),
                      for (final folder in available)
                        ListTile(
                          selected: _selectedFolderId == folder.id,
                          selectedTileColor: p.surfaceVariant,
                          leading: const Icon(Icons.folder_rounded,
                              color: TGramColors.brandBlue),
                          title: Text(folder.name),
                          onTap: () =>
                              setState(() => _selectedFolderId = folder.id),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: p.outlineVariant),
                      shape: const StadiumBorder(),
                    ),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 10),
                  FilledButton(
                    onPressed: () =>
                        Navigator.of(context).pop(_selectedFolderId ?? '__ROOT__'),
                    style: FilledButton.styleFrom(
                      backgroundColor: TGramColors.darkPrimary,
                      foregroundColor: Colors.white,
                      shape: const StadiumBorder(),
                    ),
                    child: Text(widget.actionLabel),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
