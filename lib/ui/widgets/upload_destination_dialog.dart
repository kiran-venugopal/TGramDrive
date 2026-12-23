import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../app/router/app_providers.dart';
import '../../app/theme/tgram_colors.dart';
import '../../app/theme/tgram_typography.dart';
import '../../core/platform/platform_bridge.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/fs_node.dart';
import '../../data/models/source_channel.dart';

class UploadDestinationResult {
  const UploadDestinationResult({
    required this.targetChatId,
    required this.targetFolderId,
  });

  final int targetChatId;
  final String? targetFolderId; // null explicitly means Root (My Folders)
}

/// Dialog shown for incoming gallery/OS shares, file picker uploads, and
/// drag-and-drop uploads so users can place files in Root or a separate folder.
class UploadDestinationDialog extends StatefulWidget {
  const UploadDestinationDialog({
    super.key,
    this.filePaths = const [],
    this.items,
    required this.writableSources,
    required this.folders,
    required this.onCreateFolder,
    this.initialFolderId,
    this.fromExternalShare = false,
  });

  final List<String> filePaths;
  final List<UploadSourceItem>? items;
  final List<SourceChannel> writableSources;
  final List<FsNode> folders;
  final FsNode? Function(String name, String? parentId) onCreateFolder;
  final String? initialFolderId;
  final bool fromExternalShare;

  List<UploadSourceItem> get resolvedItems =>
      items ??
      filePaths
          .map((path) => UploadSourceItem(
                fileName: p.basename(path),
                sizeBytes: 0,
                localPath: path,
              ))
          .toList();

  @override
  State<UploadDestinationDialog> createState() =>
      _UploadDestinationDialogState();
}

class _UploadDestinationDialogState extends State<UploadDestinationDialog> {
  late int _selectedChatId;
  String? _selectedFolderId;
  late List<FsNode> _folders;

  bool _creatingFolder = false;
  bool _createInsideSelected = false;
  final _newFolderCtrl = TextEditingController();
  String? _folderError;

  @override
  void initState() {
    super.initState();
    _selectedChatId = widget.writableSources.first.chatId;
    _folders = List<FsNode>.from(widget.folders);
    _selectedFolderId =
        _folders.any((f) => f.id == widget.initialFolderId)
            ? widget.initialFolderId
            : null;
  }

  @override
  void dispose() {
    _newFolderCtrl.dispose();
    super.dispose();
  }

  List<_FolderEntry> _buildFolderTreeEntries() {
    final byParent = <String?, List<FsNode>>{};
    final validIds = _folders.map((f) => f.id).toSet();
    for (final folder in _folders) {
      final parent =
          (folder.parentId != null && validIds.contains(folder.parentId))
              ? folder.parentId
              : null;
      byParent.putIfAbsent(parent, () => []).add(folder);
    }
    for (final list in byParent.values) {
      list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    }

    final result = <_FolderEntry>[];
    final visited = <String>{};

    void visit(String? parentId, int depth) {
      final children = byParent[parentId] ?? const [];
      for (final f in children) {
        if (!visited.add(f.id)) continue;
        result.add(_FolderEntry(folder: f, depth: depth));
        visit(f.id, depth + 1);
      }
    }

    visit(null, 0);
    return result;
  }

  String _selectedDestinationLabel() {
    if (_selectedFolderId == null) return 'Root folder';
    for (final f in _folders) {
      if (f.id == _selectedFolderId) return f.name;
    }
    return 'Root folder';
  }

  void _handleCreateFolder() {
    final name = _newFolderCtrl.text.trim();
    if (!Formatters.isValidNodeName(name)) {
      setState(() {
        _folderError = 'Enter a valid folder name without "/" or null bytes.';
      });
      return;
    }

    final parentId = _createInsideSelected ? _selectedFolderId : null;
    final created = widget.onCreateFolder(name, parentId);
    if (created == null) {
      setState(() {
        _folderError = 'Could not create folder (name may already exist here).';
      });
      return;
    }

    setState(() {
      _folders.add(created);
      _selectedFolderId = created.id;
      _creatingFolder = false;
      _folderError = null;
      _newFolderCtrl.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.palette;
    final entries = _buildFolderTreeEntries();
    final count = widget.resolvedItems.length;

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480, maxHeight: 620),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: pal.surfaceVariant,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      widget.fromExternalShare
                          ? Icons.ios_share_rounded
                          : Icons.cloud_upload_rounded,
                      color: TGramColors.brandBlue,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.fromExternalShare
                              ? 'Save $count shared ${count == 1 ? 'file' : 'files'}'
                              : 'Upload $count ${count == 1 ? 'file' : 'files'}',
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                        Text(
                          'Choose Root or a separate folder',
                          style: Theme.of(context).textTheme.bodySmall,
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
              _buildIncomingFilesPreview(context),
              const SizedBox(height: 14),
              if (widget.writableSources.length > 1) ...[
                Text(
                  'Telegram destination channel',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                const SizedBox(height: 6),
                DropdownButtonFormField<int>(
                  initialValue: _selectedChatId,
                  decoration: const InputDecoration(
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  ),
                  items: [
                    for (final ch in widget.writableSources)
                      DropdownMenuItem(
                        value: ch.chatId,
                        child: Row(
                          children: [
                            Icon(
                              switch (ch.sourceType) {
                                SourceType.savedMessages => Icons.inbox_rounded,
                                SourceType.bot => Icons.smart_toy_rounded,
                                SourceType.privateChat => Icons.person_rounded,
                                SourceType.supergroup ||
                                SourceType.group =>
                                  Icons.groups_rounded,
                                SourceType.channel => Icons.folder_shared_rounded,
                              },
                              size: 18,
                              color: TGramColors.brandBlue,
                            ),
                            const SizedBox(width: 8),
                            Text(ch.title),
                          ],
                        ),
                      ),
                  ],
                  onChanged: (val) {
                    if (val != null) setState(() => _selectedChatId = val);
                  },
                ),
                const SizedBox(height: 12),
              ] else ...[
                Row(
                  children: [
                    const Icon(Icons.inbox_rounded,
                        size: 16, color: TGramColors.brandBlue),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        'Channel: ${widget.writableSources.first.title}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
              ],
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      'Destination folder',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                  ),
                  const SizedBox(width: 8),
                  TextButton.icon(
                    onPressed: () {
                      setState(() {
                        _creatingFolder = !_creatingFolder;
                        _folderError = null;
                      });
                    },
                    icon: Icon(
                      _creatingFolder
                          ? Icons.close_rounded
                          : Icons.create_new_folder_rounded,
                      size: 17,
                    ),
                    label: Text(
                      _creatingFolder ? 'Cancel' : 'New Folder',
                    ),
                  ),
                ],
              ),
              if (_creatingFolder) _buildInlineFolderCreator(context),
              const SizedBox(height: 6),
              Flexible(
                child: Material(
                  color: pal.surfaceContainerLow,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(color: pal.outlineVariant),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      ListTile(
                        dense: true,
                        selected: _selectedFolderId == null,
                        selectedTileColor: pal.surfaceVariant,
                        leading: const Icon(Icons.home_rounded,
                            color: TGramColors.brandBlue),
                        title: const Text('My Folders (Root)'),
                        trailing: _selectedFolderId == null
                            ? const Icon(Icons.check_circle_rounded,
                                size: 18, color: TGramColors.brandBlue)
                            : null,
                        onTap: () => setState(() => _selectedFolderId = null),
                      ),
                      for (final entry in entries)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.only(
                            left: 16.0 + (entry.depth * 18.0),
                            right: 16.0,
                          ),
                          selected: _selectedFolderId == entry.folder.id,
                          selectedTileColor: pal.surfaceVariant,
                          leading: const Icon(Icons.folder_rounded,
                              color: TGramColors.brandBlue),
                          title: Text(
                            entry.folder.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: _selectedFolderId == entry.folder.id
                              ? const Icon(Icons.check_circle_rounded,
                                  size: 18, color: TGramColors.brandBlue)
                              : null,
                          onTap: () => setState(
                              () => _selectedFolderId = entry.folder.id),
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
                      side: BorderSide(color: pal.outlineVariant),
                      shape: const StadiumBorder(),
                    ),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: FilledButton.icon(
                      onPressed: () => Navigator.of(context).pop(
                        UploadDestinationResult(
                          targetChatId: _selectedChatId,
                          targetFolderId: _selectedFolderId,
                        ),
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: TGramColors.brandSky,
                        foregroundColor: Colors.white,
                        shape: const StadiumBorder(),
                      ),
                      icon: const Icon(Icons.cloud_upload_rounded, size: 18),
                      label: Text(
                        'Upload to ${_selectedDestinationLabel()}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildIncomingFilesPreview(BuildContext context) {
    final pal = context.palette;
    final allItems = widget.resolvedItems;
    final previewItems = allItems.take(3).toList();
    final extra = allItems.length - previewItems.length;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: pal.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: pal.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final item in previewItems)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  _buildFileThumbnailOrIcon(item),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      item.fileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  if (item.sizeBytes > 0)
                    Text(
                      Formatters.formatBytes(item.sizeBytes),
                      style: TGramTypography.mono(
                        fontSize: 11,
                        color: pal.onSurfaceVariant,
                      ),
                    )
                  else if (item.localPath != null)
                    FutureBuilder<int?>(
                      future: getPlatformFileSize(item.localPath!),
                      builder: (_, snap) {
                        if (!snap.hasData) return const SizedBox.shrink();
                        return Text(
                          Formatters.formatBytes(snap.data!),
                          style: TGramTypography.mono(
                            fontSize: 11,
                            color: pal.onSurfaceVariant,
                          ),
                        );
                      },
                    ),
                ],
              ),
            ),
          if (extra > 0)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '+$extra more ${extra == 1 ? 'file' : 'files'}',
                style: Theme.of(context)
                    .textTheme
                    .labelSmall
                    ?.copyWith(color: pal.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildFileThumbnailOrIcon(UploadSourceItem item) {
    final category = Formatters.categorize(item.fileName, null);
    if (category == FileCategory.image) {
      if (item.bytes != null) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: Image.memory(
            item.bytes!,
            width: 24,
            height: 24,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => const Icon(
              Icons.image_rounded,
              size: 18,
              color: TGramColors.brandBlue,
            ),
          ),
        );
      }
      if (item.localPath != null) {
        return FutureBuilder<Uint8List?>(
          future: readPlatformFilePath(item.localPath!),
          builder: (_, snap) {
            final data = snap.data;
            if (data == null) {
              return const Icon(Icons.image_rounded,
                  size: 18, color: TGramColors.brandBlue);
            }
            return ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Image.memory(
                data,
                width: 24,
                height: 24,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const Icon(
                  Icons.image_rounded,
                  size: 18,
                  color: TGramColors.brandBlue,
                ),
              ),
            );
          },
        );
      }
    }
    final icon = switch (category) {
      FileCategory.folder => Icons.folder_rounded,
      FileCategory.image => Icons.image_rounded,
      FileCategory.video => Icons.videocam_rounded,
      FileCategory.audio => Icons.audiotrack_rounded,
      FileCategory.document => Icons.description_rounded,
      FileCategory.archive => Icons.folder_zip_rounded,
      FileCategory.code => Icons.code_rounded,
      FileCategory.executable => Icons.terminal_rounded,
      FileCategory.other => Icons.insert_drive_file_rounded,
    };
    return Icon(icon, size: 18, color: TGramColors.brandBlue);
  }

  Widget _buildInlineFolderCreator(BuildContext context) {
    final pal = context.palette;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: pal.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: TGramColors.brandBlue.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _newFolderCtrl,
                  autofocus: true,
                  onSubmitted: (_) => _handleCreateFolder(),
                  decoration: InputDecoration(
                    hintText: 'Separate folder name (e.g. Gallery)...',
                    errorText: _folderError,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _handleCreateFolder,
                style: FilledButton.styleFrom(
                  backgroundColor: TGramColors.brandSky,
                  foregroundColor: Colors.white,
                ),
                child: const Text('Create'),
              ),
            ],
          ),
          if (_selectedFolderId != null)
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _createInsideSelected,
              onChanged: (v) =>
                  setState(() => _createInsideSelected = v ?? false),
              title: Text(
                'Create inside "${_selectedDestinationLabel()}" (unchecked = Root)',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
        ],
      ),
    );
  }
}

class _FolderEntry {
  const _FolderEntry({required this.folder, required this.depth});
  final FsNode folder;
  final int depth;
}
