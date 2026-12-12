import 'dart:async';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/router/app_providers.dart';
import '../../app/theme/tgram_colors.dart';
import '../../app/theme/tgram_typography.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/fs_node.dart';
import '../../data/models/source_channel.dart';
import '../../data/models/sync_status.dart';
import '../../data/models/transfer_task.dart';
import '../../data/sharing/app_link_handler.dart';
import '../widgets/create_folder_dialog.dart';
import '../widgets/file_actions_sheet.dart';
import '../widgets/file_icon_tile.dart';
import '../widgets/move_destination_dialog.dart';
import '../widgets/status_banner.dart';
import '../widgets/tag_manager_sheet.dart';
import '../widgets/tgram_brand_header.dart';
import '../widgets/upload_destination_dialog.dart';
import '../widgets/upload_drop_panel.dart';
import 'channel_selection_screen.dart';
import 'preview_screen.dart';
import 'settings_screen.dart';

class WorkspaceScreen extends ConsumerStatefulWidget {
  const WorkspaceScreen({super.key});

  @override
  ConsumerState<WorkspaceScreen> createState() => _WorkspaceScreenState();
}

class _WorkspaceScreenState extends ConsumerState<WorkspaceScreen> {
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  bool _isDraggingOver = false;
  bool _isPromptingUpload = false;
  final List<UploadSourceItem> _queuedShareItems = [];
  StreamSubscription<List<String>>? _shareSub;
  StreamSubscription<AppLinkTarget>? _linkSub;

  @override
  void initState() {
    super.initState();
    final shareHandler = ref.read(shareHandlerProvider);
    final appLinkHandler = ref.read(appLinkHandlerProvider);

    _shareSub =
        shareHandler.incomingFilesStream.listen(_handleIncomingSharedFiles);
    _linkSub =
        appLinkHandler.incomingLinksStream.listen(_handleIncomingAppLink);

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final pendingLinks = appLinkHandler.consumePendingLinks();
      for (final link in pendingLinks) {
        await _handleIncomingAppLink(link);
      }
      final pendingFiles = shareHandler.consumePendingFiles();
      if (pendingFiles.isNotEmpty) {
        await _handleIncomingSharedFiles(pendingFiles);
      }
    });
  }

  @override
  void dispose() {
    _shareSub?.cancel();
    _linkSub?.cancel();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  Future<void> _handleIncomingSharedFiles(List<String> paths) async {
    if (!mounted || paths.isEmpty) return;
    final items = paths
        .map((p) => UploadSourceItem(
              fileName: p.split(RegExp(r'[/\\]')).last,
              sizeBytes: 0,
              localPath: p,
            ))
        .toList();
    if (_isPromptingUpload) {
      _queuedShareItems.addAll(items);
      return;
    }
    await _promptUploadDestinationAndRun(items, fromExternalShare: true);
  }

  Future<void> _handleIncomingAppLink(AppLinkTarget target) async {
    if (!mounted) return;
    final ctrl = ref.read(workspaceProvider.notifier);

    switch (target.action) {
      case AppLinkAction.openRoot:
        ctrl.openFolder(null);
      case AppLinkAction.openFolder:
        final folderId = target.targetId;
        if (folderId == null) {
          ctrl.openFolder(null);
          return;
        }
        final folder = ctrl.getNodeById(folderId);
        if (folder != null && folder.isFolder && !folder.isTrashed) {
          ctrl.openFolder(folder.id);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Linked folder was not found.')),
          );
        }
      case AppLinkAction.openFile:
        final fileId = target.targetId;
        if (fileId == null) return;
        final node = ctrl.getNodeById(fileId);
        if (node == null || node.isTrashed) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Linked file was not found.')),
          );
          return;
        }
        if (node.isFolder) {
          ctrl.openFolder(node.id);
          return;
        }
        if (node.parentId != null) {
          ctrl.openFolder(node.parentId);
        } else {
          ctrl.selectSection(VirtualNavSection.allFiles);
        }
        ctrl.toggleSelection(node.id);
        await _openPreview(node);
      case AppLinkAction.openSection:
        if (target.section != null) {
          ctrl.selectSection(target.section!);
        }
      case AppLinkAction.search:
        final q = target.query ?? '';
        _searchCtrl.text = q;
        ctrl.selectSection(VirtualNavSection.allFiles);
        ctrl.updateFilter(
          ref.read(workspaceProvider).filter.copyWith(text: q),
        );
      case AppLinkAction.upload:
        String? folderId = target.targetId;
        if (folderId != null) {
          final existing = ctrl.getNodeById(folderId);
          if (existing != null && existing.isFolder && !existing.isTrashed) {
            ctrl.openFolder(existing.id);
          } else {
            folderId = null;
          }
        } else if (target.folderName != null &&
            target.folderName!.trim().isNotEmpty) {
          final wanted = target.folderName!.trim();
          final folders = ctrl.getAllFolders();
          final match = folders.where(
            (f) => f.name.toLowerCase() == wanted.toLowerCase(),
          );
          if (match.isNotEmpty) {
            folderId = match.first.id;
          } else {
            final created = ctrl.createFolder(
              wanted,
              parentId: null,
              useCurrentFolderIfNull: false,
            );
            folderId = created?.id;
          }
          if (folderId != null) {
            ctrl.openFolder(folderId);
          }
        }
        await _pickAndUploadFiles(initialFolderIdOverride: folderId);
      case AppLinkAction.unknown:
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Unsupported app link: ${target.rawUri}')),
        );
    }
  }

  Future<void> _pickAndUploadFiles({String? initialFolderIdOverride}) async {
    final files = await FilePicker.pickFiles();
    if (files.isEmpty) return;
    final items = <UploadSourceItem>[];
    for (final f in files) {
      if (kIsWeb) {
        final bytes = await f.readAsBytes();
        items.add(UploadSourceItem(
          fileName: f.name,
          sizeBytes: f.lengthSync() ?? bytes.length,
          bytes: bytes,
        ));
      } else if (f.path != null) {
        final size = f.lengthSync() ?? (await f.length()) ?? 0;
        items.add(UploadSourceItem(
          fileName: f.name,
          sizeBytes: size,
          localPath: f.path,
        ));
      }
    }
    if (items.isEmpty) return;
    await _promptUploadDestinationAndRun(
      items,
      initialFolderIdOverride: initialFolderIdOverride,
    );
  }

  Future<void> _promptUploadDestinationAndRun(
    List<UploadSourceItem> items, {
    bool fromExternalShare = false,
    String? initialFolderIdOverride,
  }) async {
    if (_isPromptingUpload || !mounted || items.isEmpty) return;
    final state = ref.read(workspaceProvider);
    final writable = state.mountedSources.where((s) => s.canPost).toList();
    if (writable.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'No writable source channels mounted. Mount Saved Messages or a writable channel in Settings.'),
          ),
        );
      }
      return;
    }

    _isPromptingUpload = true;
    UploadDestinationResult? result;
    try {
      final ctrl = ref.read(workspaceProvider.notifier);
      final folders = ctrl.getAllFolders();
      final initialFolderId = initialFolderIdOverride ??
          (state.section == VirtualNavSection.myFolders
              ? state.currentFolderId
              : null);

      result = await showDialog<UploadDestinationResult>(
        context: context,
        builder: (_) => UploadDestinationDialog(
          items: items,
          writableSources: writable,
          folders: folders,
          initialFolderId: initialFolderId,
          fromExternalShare: fromExternalShare,
          onCreateFolder: (name, parentId) => ctrl.createFolder(
            name,
            parentId: parentId,
            useCurrentFolderIfNull: false,
          ),
        ),
      );
    } finally {
      _isPromptingUpload = false;
    }

    if (result != null && mounted) {
      final ctrl = ref.read(workspaceProvider.notifier);
      if (fromExternalShare) {
        ctrl.openFolder(result.targetFolderId);
      }

      await ctrl.uploadItems(
        items: items,
        targetChatId: result.targetChatId,
        targetFolderId: result.targetFolderId,
      );
    }

    if (_queuedShareItems.isNotEmpty && mounted) {
      final nextBatch = List<UploadSourceItem>.from(_queuedShareItems);
      _queuedShareItems.clear();
      await _promptUploadDestinationAndRun(nextBatch, fromExternalShare: true);
    }
  }

  Future<void> _showCreateFolderDialog() async {
    final state = ref.read(workspaceProvider);
    final location = state.breadcrumbs.isEmpty
        ? 'My Folders'
        : state.breadcrumbs.last.name;
    final name = await showDialog<String>(
      context: context,
      builder: (_) => CreateFolderDialog(
        locationLabel: location,
        cloudSyncEnabled: state.syncStatus.isCloudSyncEnabled,
      ),
    );
    if (name != null && name.isNotEmpty) {
      ref.read(workspaceProvider.notifier).createFolder(name);
    }
  }

  Future<void> _showRenameDialog(FsNode node) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => CreateFolderDialog(
        locationLabel: node.sourceTitle ?? 'My Folders',
        cloudSyncEnabled: ref.read(workspaceProvider).syncStatus.isCloudSyncEnabled,
        initialName: node.name,
        title: node.isFolder ? 'Rename Folder' : 'Rename File',
        confirmLabel: 'Rename',
      ),
    );
    if (name != null && name.isNotEmpty && name != node.name) {
      await ref.read(workspaceProvider.notifier).renameNode(node, name);
    }
  }

  Future<void> _showMoveDialog(List<String> nodeIds, {bool copyRef = false}) async {
    final folders = ref.read(workspaceProvider.notifier).getAllFolders();
    final dest = await showDialog<String>(
      context: context,
      builder: (_) => MoveDestinationDialog(
        folders: folders,
        excludedIds: nodeIds.toSet(),
        title: copyRef ? 'Copy reference to folder' : 'Move to folder',
        actionLabel: copyRef ? 'Copy Here' : 'Move Here',
      ),
    );
    if (dest == null) return;
    final folderId = dest == '__ROOT__' ? null : dest;
    if (copyRef) {
      ref.read(workspaceProvider.notifier).copyReference(nodeIds.first, folderId);
    } else {
      ref.read(workspaceProvider.notifier).moveNodes(nodeIds, folderId);
    }
  }

  Future<void> _showTagsAndNoteDialog(FsNode node) async {
    final ctrl = ref.read(workspaceProvider.notifier);
    final allTags = ref.read(workspaceProvider).tags;
    await showDialog<void>(
      context: context,
      builder: (_) => TagManagerDialog(
        node: node,
        allTags: allTags,
        onCreateTag: (name, hex) => ctrl.createTag(name, hex),
        onToggleTag: (tagId, attach) => ctrl.toggleNodeTag(node.id, tagId, attach),
        onSaveNote: (note) => ctrl.updateNodeNote(node.id, note),
      ),
    );
  }

  Future<void> _openPreview(FsNode node) async {
    if (node.isFolder) {
      ref.read(workspaceProvider.notifier).openFolder(node.id);
      return;
    }
    final files = ref
        .read(workspaceProvider)
        .nodes
        .where((n) => !n.isFolder)
        .toList();
    final idx = files.indexWhere((f) => f.id == node.id);
    if (idx < 0) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PreviewScreen(siblings: files, initialIndex: idx),
      ),
    );
  }

  Future<void> _openActionsMenu(FsNode node) async {
    final choice = await showModalBottomSheet<FileActionChoice>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => FileActionsSheet(node: node),
    );
    if (choice == null || !mounted) return;
    final ctrl = ref.read(workspaceProvider.notifier);

    switch (choice) {
      case FileActionChoice.open:
        await _openPreview(node);
      case FileActionChoice.rename:
        await _showRenameDialog(node);
      case FileActionChoice.move:
        await _showMoveDialog([node.id]);
      case FileActionChoice.copyRef:
        await _showMoveDialog([node.id], copyRef: true);
      case FileActionChoice.copyAppLink:
        final uri = node.isFolder
            ? AppLinkTarget.buildFolderUri(node.id)
            : AppLinkTarget.buildFileUri(node.id);
        await Clipboard.setData(ClipboardData(text: uri.toString()));
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Copied app link: $uri')),
          );
        }
      case FileActionChoice.tagsAndNote:
        await _showTagsAndNoteDialog(node);
      case FileActionChoice.toggleOffline:
        await ctrl.toggleOfflinePin(node);
      case FileActionChoice.toggleStar:
        ctrl.toggleStarred(node);
      case FileActionChoice.share:
        final cm = ctrl.cacheManager;
        if (cm != null) {
          final bytes = await cm.ensureCachedBytes(node);
          await ref.read(shareHandlerProvider).shareBytes(
                bytes,
                fileName: node.name,
                mimeType: node.mimeType,
                subject: node.name,
              );
        }
      case FileActionChoice.saveAs:
        try {
          final saved = await ctrl.saveNodeToDevice(node);
          if (saved && mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Saved ${node.name}')),
            );
          }
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Download failed: $e')),
            );
          }
        }
      case FileActionChoice.trash:
        ctrl.trashNodes([node.id]);
      case FileActionChoice.restore:
        ctrl.restoreNodes([node.id]);
      case FileActionChoice.deleteForever:
        await _confirmDeleteForever([node.id]);
    }
  }

  Future<void> _confirmDeleteForever(List<String> nodeIds) async {
    bool deleteRemote = true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('Delete Forever?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                  'This permanently removes the selected metadata entries from your index.'),
              const SizedBox(height: 12),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: deleteRemote,
                onChanged: (v) => setState(() => deleteRemote = v ?? false),
                title: const Text(
                    'Also delete underlying file messages from writable Telegram channels'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: TGramColors.darkErrorContainer,
                foregroundColor: TGramColors.darkOnErrorContainer,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete Forever'),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true) {
      await ref
          .read(workspaceProvider.notifier)
          .deleteForever(nodeIds, deleteFromTelegram: deleteRemote);
    }
  }

  Future<void> _confirmEmptyTrash() async {
    bool deleteRemote = true;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('Empty Trash?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                  'All items in Trash will be permanently deleted from your index.'),
              const SizedBox(height: 12),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: deleteRemote,
                onChanged: (v) => setState(() => deleteRemote = v ?? false),
                title: const Text(
                    'Also delete the underlying file messages from Telegram (writable channels only)'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: TGramColors.darkErrorContainer,
                foregroundColor: TGramColors.darkOnErrorContainer,
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Empty Trash'),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true) {
      await ref
          .read(workspaceProvider.notifier)
          .emptyTrash(deleteFromTelegram: deleteRemote);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(workspaceProvider);
    final auth = ref.watch(authProvider);
    final isDesktop = MediaQuery.sizeOf(context).width >= 960;

    if (state.errorToast != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(state.errorToast!)));
        ref.read(workspaceProvider.notifier).dismissToast();
      });
    }

    final inSelection = state.isSelectionMode || state.selectedIds.isNotEmpty;
    final canNavigateUp = state.section == VirtualNavSection.myFolders &&
        state.currentFolderId != null;

    return PopScope(
      canPop: !inSelection && !canNavigateUp,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final ctrl = ref.read(workspaceProvider.notifier);
        if (inSelection) {
          ctrl.clearSelection();
        } else if (canNavigateUp) {
          ctrl.navigateUp();
        }
      },
      child: Shortcuts(
      shortcuts: <ShortcutActivator, Intent>{
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true):
            const _FocusSearchIntent(),
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            const _FocusSearchIntent(),
        const SingleActivator(LogicalKeyboardKey.keyN, meta: true):
            const _NewFolderIntent(),
        const SingleActivator(LogicalKeyboardKey.keyN, control: true):
            const _NewFolderIntent(),
        const SingleActivator(LogicalKeyboardKey.f2): const _RenameIntent(),
        const SingleActivator(LogicalKeyboardKey.delete): const _TrashIntent(),
        const SingleActivator(LogicalKeyboardKey.backspace):
            const _BackUpIntent(),
        const SingleActivator(LogicalKeyboardKey.space):
            const _QuickPreviewIntent(),
        const SingleActivator(LogicalKeyboardKey.keyA, meta: true):
            const _SelectAllIntent(),
        const SingleActivator(LogicalKeyboardKey.keyA, control: true):
            const _SelectAllIntent(),
        const SingleActivator(LogicalKeyboardKey.escape):
            const _ClearSelectionIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          _FocusSearchIntent: CallbackAction<_FocusSearchIntent>(
            onInvoke: (_) {
              _searchFocus.requestFocus();
              return null;
            },
          ),
          _NewFolderIntent: CallbackAction<_NewFolderIntent>(
            onInvoke: (_) {
              _showCreateFolderDialog();
              return null;
            },
          ),
          _RenameIntent: CallbackAction<_RenameIntent>(
            onInvoke: (_) {
              final inspected = state.inspectedNode;
              if (inspected != null) _showRenameDialog(inspected);
              return null;
            },
          ),
          _TrashIntent: CallbackAction<_TrashIntent>(
            onInvoke: (_) {
              if (state.selectedIds.isNotEmpty) {
                ref
                    .read(workspaceProvider.notifier)
                    .trashNodes(state.selectedIds.toList());
              }
              return null;
            },
          ),
          _BackUpIntent: CallbackAction<_BackUpIntent>(
            onInvoke: (_) {
              if (!_searchFocus.hasFocus) {
                ref.read(workspaceProvider.notifier).navigateUp();
              }
              return null;
            },
          ),
          _QuickPreviewIntent: CallbackAction<_QuickPreviewIntent>(
            onInvoke: (_) {
              final inspected = state.inspectedNode;
              if (!_searchFocus.hasFocus && inspected != null) {
                _openPreview(inspected);
              }
              return null;
            },
          ),
          _SelectAllIntent: CallbackAction<_SelectAllIntent>(
            onInvoke: (_) {
              if (!_searchFocus.hasFocus) {
                ref.read(workspaceProvider.notifier).selectAllVisible();
              }
              return null;
            },
          ),
          _ClearSelectionIntent: CallbackAction<_ClearSelectionIntent>(
            onInvoke: (_) {
              if (state.isSelectionMode || state.selectedIds.isNotEmpty) {
                ref.read(workspaceProvider.notifier).clearSelection();
              }
              return null;
            },
          ),
        },
        child: Focus(
          autofocus: true,
          child: DropTarget(
            onDragEntered: (_) => setState(() => _isDraggingOver = true),
            onDragExited: (_) => setState(() => _isDraggingOver = false),
            onDragDone: (details) async {
              setState(() => _isDraggingOver = false);
              final items = <UploadSourceItem>[];
              for (final xf in details.files) {
                if (kIsWeb) {
                  final bytes = await xf.readAsBytes();
                  items.add(UploadSourceItem(
                    fileName: xf.name,
                    sizeBytes: bytes.length,
                    bytes: bytes,
                  ));
                } else {
                  final size = await xf.length();
                  items.add(UploadSourceItem(
                    fileName: xf.name,
                    sizeBytes: size,
                    localPath: xf.path,
                  ));
                }
              }
              if (items.isNotEmpty) {
                await _promptUploadDestinationAndRun(items);
              }
            },
            child: Stack(
              children: [
                Scaffold(
                  drawer: isDesktop
                      ? null
                      : Drawer(
                          child: SafeArea(child: _buildSidebar(context, state)),
                        ),
                  body: SafeArea(
                    child: isDesktop
                        ? _buildDesktopShell(context, state, auth.usingDemoGateway)
                        : _buildMobileShell(context, state, auth.usingDemoGateway),
                  ),
                  bottomNavigationBar: isDesktop
                      ? null
                      : _buildMobileBottomNav(context, state),
                ),
                if (_isDraggingOver)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: Container(
                        color: TGramColors.darkPrimary.withValues(alpha: 0.18),
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 28, vertical: 20),
                            decoration: BoxDecoration(
                              color: context.palette.surfaceContainer,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                  color: TGramColors.brandBlue, width: 2),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.cloud_upload_rounded,
                                    size: 42, color: TGramColors.brandBlue),
                                const SizedBox(height: 8),
                                Text('Drop files to upload to Telegram',
                                    style:
                                        Theme.of(context).textTheme.titleMedium),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
    );
  }

  Widget _buildDesktopShell(
    BuildContext context,
    WorkspaceState state,
    bool usingDemoGateway,
  ) {
    final p = context.palette;
    return Column(
      children: [
        TGramBrandHeader(
          center: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: _buildSearchField(context, state),
            ),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                onPressed: () => ref
                    .read(workspaceProvider.notifier)
                    .toggleViewMode(!state.isGridView),
                tooltip: state.isGridView ? 'List view' : 'Grid view',
                icon: Icon(
                  state.isGridView
                      ? Icons.view_list_rounded
                      : Icons.grid_view_rounded,
                  size: 20,
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                onPressed: () => ref
                    .read(workspaceProvider.notifier)
                    .selectSection(VirtualNavSection.settings),
                tooltip: 'Settings',
                icon: const Icon(Icons.settings_rounded, size: 20),
              ),
            ],
          ),
        ),
        Expanded(
          child: Row(
            children: [
              SizedBox(
                width: 240,
                child: _buildSidebar(context, state),
              ),
              VerticalDivider(width: 1, color: p.outlineVariant),
              Expanded(
                child: state.section == VirtualNavSection.settings
                    ? const SettingsScreen(embedded: true)
                    : _buildMainPane(context, state, usingDemoGateway),
              ),
              VerticalDivider(width: 1, color: p.outlineVariant),
              SizedBox(
                width: 320,
                child: _buildRightInspector(context, state),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildMobileShell(
    BuildContext context,
    WorkspaceState state,
    bool usingDemoGateway,
  ) {
    return Column(
      children: [
        TGramBrandHeader(
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Builder(
                builder: (ctx) => IconButton(
                  onPressed: () => Scaffold.of(ctx).openDrawer(),
                  icon: const Icon(Icons.menu_rounded),
                  tooltip: 'Views & Tags',
                ),
              ),
              IconButton(
                onPressed: () => ref
                    .read(workspaceProvider.notifier)
                    .toggleViewMode(!state.isGridView),
                icon: Icon(
                  state.isGridView
                      ? Icons.view_list_rounded
                      : Icons.grid_view_rounded,
                ),
                tooltip: 'Toggle View',
              ),
            ],
          ),
        ),
        Expanded(
          child: state.section == VirtualNavSection.settings
              ? const SettingsScreen(embedded: true)
              : _buildMainPane(context, state, usingDemoGateway),
        ),
      ],
    );
  }

  Widget _buildMobileBottomNav(BuildContext context, WorkspaceState state) {
    final p = context.palette;
    final idx = switch (state.section) {
      VirtualNavSection.sources => 1,
      VirtualNavSection.settings => 2,
      _ => 0,
    };
    return Container(
      decoration: BoxDecoration(
        color: p.surfaceContainerLowest,
        border: Border(top: BorderSide(color: p.outlineVariant)),
      ),
      child: NavigationBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        selectedIndex: idx,
        onDestinationSelected: (i) {
          final ctrl = ref.read(workspaceProvider.notifier);
          if (i == 0) ctrl.selectSection(VirtualNavSection.myFolders);
          if (i == 1) ctrl.selectSection(VirtualNavSection.sources);
          if (i == 2) ctrl.selectSection(VirtualNavSection.settings);
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.folder_outlined),
            selectedIcon: Icon(Icons.folder_rounded, color: TGramColors.brandBlue),
            label: 'Files',
          ),
          NavigationDestination(
            icon: Icon(Icons.dns_outlined),
            selectedIcon: Icon(Icons.dns_rounded, color: TGramColors.brandBlue),
            label: 'Channels',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings_rounded, color: TGramColors.brandBlue),
            label: 'Settings',
          ),
        ],
      ),
    );
  }

  Widget _buildSidebar(BuildContext context, WorkspaceState state) {
    final p = context.palette;
    final ctrl = ref.read(workspaceProvider.notifier);

    return Container(
      color: p.surfaceContainerLow,
      padding: const EdgeInsets.all(14),
      child: Column(
        children: [
          Expanded(
            child: ListView(
              children: [
                _navItem(
                  context,
                  icon: Icons.folder_rounded,
                  label: 'My Folders',
                  selected: state.section == VirtualNavSection.myFolders,
                  onTap: () => ctrl.selectSection(VirtualNavSection.myFolders),
                ),
                _navItem(
                  context,
                  icon: Icons.layers_rounded,
                  label: 'All Files',
                  selected: state.section == VirtualNavSection.allFiles,
                  onTap: () => ctrl.selectSection(VirtualNavSection.allFiles),
                ),
                _navItem(
                  context,
                  icon: Icons.star_rounded,
                  label: 'Starred',
                  selected: state.section == VirtualNavSection.starred,
                  onTap: () => ctrl.selectSection(VirtualNavSection.starred),
                ),
                _navItem(
                  context,
                  icon: Icons.schedule_rounded,
                  label: 'Recent',
                  selected: state.section == VirtualNavSection.recent,
                  onTap: () => ctrl.selectSection(VirtualNavSection.recent),
                ),
                _navItem(
                  context,
                  icon: Icons.offline_pin_rounded,
                  label: 'Offline',
                  selected: state.section == VirtualNavSection.offline,
                  onTap: () => ctrl.selectSection(VirtualNavSection.offline),
                ),
                _navItem(
                  context,
                  icon: Icons.delete_outline_rounded,
                  label: 'Trash',
                  selected: state.section == VirtualNavSection.trash,
                  onTap: () => ctrl.selectSection(VirtualNavSection.trash),
                ),
                const SizedBox(height: 18),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          'MOUNTED SOURCES',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              Theme.of(context).textTheme.labelMedium?.copyWith(
                                    color: p.onSurfaceVariant,
                                    letterSpacing: 0.8,
                                  ),
                        ),
                      ),
                      InkWell(
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const ChannelSelectionScreen(
                                  isSettingsEdit: true),
                            ),
                          );
                        },
                        child: const Icon(Icons.edit_rounded,
                            size: 15, color: TGramColors.brandBlue),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                for (final src in state.mountedSources)
                  _sourceItem(context, src, state),
                if (state.tags.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      'TAGS',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            color: p.onSurfaceVariant,
                            letterSpacing: 0.8,
                          ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  for (final tag in state.tags)
                    ListTile(
                      dense: true,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                      selected: state.filter.tagId == tag.id,
                      selectedTileColor: p.surfaceVariant,
                      leading: CircleAvatar(
                        radius: 6,
                        backgroundColor: tag.color,
                      ),
                      title: Text(tag.name),
                      onTap: () {
                        final same = state.filter.tagId == tag.id;
                        ctrl.updateFilter(
                          state.filter.copyWith(
                            tagId: same ? null : tag.id,
                            clearTag: same,
                          ),
                        );
                      },
                    ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: p.surfaceContainer,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: p.outlineVariant),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        'Local Index',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      switch (state.syncStatus.mode) {
                        SyncMode.cloudSynced => 'Synced',
                        SyncMode.syncing => 'Syncing...',
                        SyncMode.localOnly => 'Local Only',
                        SyncMode.missingRemoteIndex => 'Local Fallback',
                        SyncMode.floodWait => 'Rate Limit',
                        _ => 'Ready',
                      },
                      style: TGramTypography.mono(
                        fontSize: 11,
                        color: TGramColors.brandBlue,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${state.totalFiles} files • ${Formatters.formatBytes(state.totalBytes)}',
                  style: TGramTypography.mono(
                    fontSize: 11,
                    color: p.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _navItem(
    BuildContext context, {
    required IconData icon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: selected ? TGramColors.darkPrimary : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            children: [
              Icon(icon,
                  size: 19, color: selected ? Colors.white : p.onSurfaceVariant),
              const SizedBox(width: 12),
              Text(
                label,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: selected ? Colors.white : p.onSurfaceVariant,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sourceItem(
    BuildContext context,
    SourceChannel src,
    WorkspaceState state,
  ) {
    final p = context.palette;
    final selected = state.section == VirtualNavSection.sources &&
        state.sourceChatIdFilter == src.chatId;
    final count =
        ref.read(workspaceProvider.notifier).db?.getSourceFileCount(src.chatId) ??
            0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: InkWell(
        onTap: () => ref
            .read(workspaceProvider.notifier)
            .selectSection(VirtualNavSection.sources, sourceChatId: src.chatId),
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? p.surfaceVariant : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Icon(
                src.sourceType == SourceType.savedMessages
                    ? Icons.inbox_rounded
                    : src.canPost
                        ? Icons.folder_shared_rounded
                        : Icons.campaign_rounded,
                size: 17,
                color: selected ? TGramColors.brandBlue : p.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  src.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: selected
                            ? TGramColors.brandBlue
                            : p.onSurfaceVariant,
                      ),
                ),
              ),
              Text(
                '$count',
                style: TGramTypography.mono(
                  fontSize: 11,
                  color: p.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSearchField(BuildContext context, WorkspaceState state) {
    return TextField(
      controller: _searchCtrl,
      focusNode: _searchFocus,
      onChanged: (val) => ref
          .read(workspaceProvider.notifier)
          .updateFilter(state.filter.copyWith(text: val)),
      decoration: InputDecoration(
        prefixIcon: const Icon(Icons.search_rounded, size: 20),
        hintText: 'Search files, folders, notes, or tags (FTS5)...',
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        suffixIcon: state.filter.text.isNotEmpty
            ? IconButton(
                icon: const Icon(Icons.close_rounded, size: 18),
                onPressed: () {
                  _searchCtrl.clear();
                  ref
                      .read(workspaceProvider.notifier)
                      .updateFilter(state.filter.copyWith(text: ''));
                },
              )
            : null,
      ),
    );
  }

  Widget _buildMainPane(
    BuildContext context,
    WorkspaceState state,
    bool usingDemoGateway,
  ) {
    final p = context.palette;
    final ctrl = ref.read(workspaceProvider.notifier);
    final isDesktop = MediaQuery.sizeOf(context).width >= 960;
    final folders = state.nodes.where((n) => n.isFolder).toList();
    final files = state.nodes.where((n) => !n.isFolder).toList();

    return Padding(
      padding: EdgeInsets.all(isDesktop ? 20 : 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StatusBanner(
            syncStatus: state.syncStatus,
            indexerProgress: state.indexerProgress,
            usingDemoGateway: usingDemoGateway,
            onRestoreSync: () => ctrl.restoreSavedMessagesIndex(),
            onDismissSyncBanner: () => ctrl.dismissSyncBanner(),
          ),

          // Breadcrumb & Primary Action Buttons
          Row(
            children: [
              Expanded(child: _buildBreadcrumbs(context, state)),
              if (state.section == VirtualNavSection.trash)
                FilledButton.icon(
                  onPressed: state.nodes.isEmpty ? null : _confirmEmptyTrash,
                  style: FilledButton.styleFrom(
                    backgroundColor: TGramColors.darkErrorContainer,
                    foregroundColor: TGramColors.darkOnErrorContainer,
                    shape: const StadiumBorder(),
                  ),
                  icon: const Icon(Icons.delete_forever_rounded, size: 17),
                  label: const Text('Empty Trash'),
                )
              else ...[
                OutlinedButton.icon(
                  onPressed: _showCreateFolderDialog,
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: p.outlineVariant),
                    shape: const StadiumBorder(),
                  ),
                  icon: const Icon(Icons.create_new_folder_rounded, size: 17),
                  label: Text(isDesktop ? 'New Folder' : 'Folder'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: _pickAndUploadFiles,
                  style: FilledButton.styleFrom(
                    backgroundColor: TGramColors.darkPrimary,
                    foregroundColor: Colors.white,
                    shape: const StadiumBorder(),
                  ),
                  icon: const Icon(Icons.upload_rounded, size: 17),
                  label: Text(isDesktop ? 'Upload Files' : 'Upload'),
                ),
              ],
            ],
          ),

          if (!isDesktop) ...[
            const SizedBox(height: 12),
            _buildSearchField(context, state),
          ],

          const SizedBox(height: 12),
          _buildFilterChipsRow(context, state),

          if (state.isSelectionMode || state.selectedIds.length > 1) ...[
            const SizedBox(height: 10),
            _buildBatchActionBar(context, state),
          ],

          const SizedBox(height: 14),
          Expanded(
            child: state.nodes.isEmpty
                ? _buildEmptyState(context, state)
                : CustomScrollView(
                    slivers: [
                      if (folders.isNotEmpty) ...[
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _sectionHeader(
                              context,
                              'Folders',
                              '${folders.length} folders',
                              trailingAction: files.isEmpty &&
                                      !state.isSelectionMode
                                  ? _buildMultiSelectButton(context)
                                  : null,
                            ),
                          ),
                        ),
                        SliverGrid.builder(
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: isDesktop ? 4 : 2,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 12,
                            mainAxisExtent: 68,
                          ),
                          itemCount: folders.length,
                          itemBuilder: (_, i) =>
                              _buildFolderCard(context, folders[i], state),
                        ),
                        if (files.isNotEmpty)
                          const SliverToBoxAdapter(child: SizedBox(height: 20)),
                      ],
                      if (files.isNotEmpty) ...[
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _sectionHeader(
                              context,
                              'Files',
                              'Sorted: ${state.sortBy.name}',
                              trailingAction: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (!state.isSelectionMode)
                                    _buildMultiSelectButton(context),
                                  _buildSortButton(context, state),
                                ],
                              ),
                            ),
                          ),
                        ),
                        if (state.isGridView)
                          SliverGrid.builder(
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: isDesktop ? 3 : 2,
                              crossAxisSpacing: 12,
                              mainAxisSpacing: 12,
                              mainAxisExtent: 172,
                            ),
                            itemCount: files.length,
                            itemBuilder: (_, i) =>
                                _buildFileGridCard(context, files[i], state),
                          )
                        else
                          DecoratedSliver(
                            decoration: BoxDecoration(
                              color: p.surfaceContainer,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: p.outlineVariant),
                            ),
                            sliver: SliverList.separated(
                              itemCount: files.length,
                              separatorBuilder: (_, _) =>
                                  Divider(height: 1, color: p.outlineVariant),
                              itemBuilder: (_, i) => _buildFileListRow(
                                context,
                                files[i],
                                state,
                                isFirst: i == 0,
                                isLast: i == files.length - 1,
                              ),
                            ),
                          ),
                      ],
                      const SliverToBoxAdapter(child: SizedBox(height: 24)),
                    ],
                  ),
          ),
          if (state.transfers.any((t) =>
              t.state == TransferState.running ||
              t.state == TransferState.queued)) ...[
            const SizedBox(height: 10),
            ActiveTransferBar(transfers: state.transfers),
          ],
        ],
      ),
    );
  }

  Widget _buildBreadcrumbs(BuildContext context, WorkspaceState state) {
    final p = context.palette;
    final ctrl = ref.read(workspaceProvider.notifier);

    if (state.section != VirtualNavSection.myFolders) {
      final title = switch (state.section) {
        VirtualNavSection.allFiles => 'All Files',
        VirtualNavSection.sources => state.mountedSources
                .where((s) => s.chatId == state.sourceChatIdFilter)
                .map((s) => s.title)
                .firstOrNull ??
            'Mounted Sources',
        VirtualNavSection.starred => 'Starred',
        VirtualNavSection.recent => 'Recent (30 days)',
        VirtualNavSection.offline => 'Offline Pinned',
        VirtualNavSection.trash => 'Trash',
        _ => 'TGramDrive',
      };
      return Text(title, style: Theme.of(context).textTheme.headlineMedium);
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          InkWell(
            onTap: () => ctrl.openFolder(null),
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Row(
                children: [
                  Icon(Icons.home_rounded, size: 19, color: p.onSurfaceVariant),
                  const SizedBox(width: 6),
                  Text('My Folders',
                      style: Theme.of(context).textTheme.titleMedium),
                ],
              ),
            ),
          ),
          for (final crumb in state.breadcrumbs) ...[
            Icon(Icons.chevron_right_rounded,
                size: 18, color: p.onSurfaceVariant),
            InkWell(
              onTap: () => ctrl.openFolder(crumb.id),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Text(
                  crumb.name,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        color: crumb.id == state.currentFolderId
                            ? TGramColors.brandBlue
                            : null,
                      ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFilterChipsRow(BuildContext context, WorkspaceState state) {
    final ctrl = ref.read(workspaceProvider.notifier);
    final filter = state.filter;
    final cats = filter.categories;

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          FilterChip(
            label: const Text('Offline'),
            avatar: const Icon(Icons.offline_pin_rounded,
                size: 16, color: TGramColors.brandBlue),
            selected: filter.onlyOffline,
            onSelected: (v) =>
                ctrl.updateFilter(filter.copyWith(onlyOffline: v)),
          ),
          const SizedBox(width: 8),
          FilterChip(
            label: const Text('Starred'),
            avatar: const Icon(Icons.star_rounded,
                size: 16, color: TGramColors.warning),
            selected: filter.onlyStarred,
            onSelected: (v) =>
                ctrl.updateFilter(filter.copyWith(onlyStarred: v)),
          ),
          const SizedBox(width: 8),
          _categoryChip(context, 'PDF & Docs', FileCategory.document, cats),
          const SizedBox(width: 8),
          _categoryChip(context, 'Images', FileCategory.image, cats),
          const SizedBox(width: 8),
          _categoryChip(context, 'Videos', FileCategory.video, cats),
          const SizedBox(width: 8),
          _categoryChip(context, 'Audio', FileCategory.audio, cats),
          const SizedBox(width: 8),
          _categoryChip(context, 'Archives', FileCategory.archive, cats),
          if (filter.hasAnyFilter) ...[
            const SizedBox(width: 8),
            ActionChip(
              label: const Text('Clear Filters'),
              avatar: const Icon(Icons.clear_rounded, size: 16),
              onPressed: () {
                _searchCtrl.clear();
                ctrl.clearFilters();
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _categoryChip(
    BuildContext context,
    String label,
    FileCategory cat,
    Set<FileCategory> active,
  ) {
    final selected = active.contains(cat);
    return FilterChip(
      label: Text(label),
      selected: selected,
      onSelected: (v) {
        final next = Set<FileCategory>.from(active);
        if (v) {
          next.add(cat);
        } else {
          next.remove(cat);
        }
        ref
            .read(workspaceProvider.notifier)
            .updateFilter(ref.read(workspaceProvider).filter.copyWith(
                  categories: next,
                ));
      },
    );
  }

  Widget _buildBatchActionBar(BuildContext context, WorkspaceState state) {
    final p = context.palette;
    final ctrl = ref.read(workspaceProvider.notifier);
    final ids = state.selectedIds.toList();
    final allSelected =
        state.nodes.isNotEmpty && ids.length >= state.nodes.length;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: p.surfaceVariant,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: TGramColors.brandBlue),
      ),
      child: Row(
        children: [
          Text(
            '${ids.length} selected',
            maxLines: 1,
            softWrap: false,
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 6),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: allSelected
                          ? ctrl.clearSelection
                          : ctrl.selectAllVisible,
                      icon: Icon(
                        allSelected
                            ? Icons.deselect_rounded
                            : Icons.select_all_rounded,
                        size: 16,
                      ),
                      label: Text(allSelected ? 'None' : 'All'),
                    ),
                    if (ids.isNotEmpty) ...[
                      if (state.section == VirtualNavSection.trash) ...[
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 6),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () => ctrl.restoreNodes(ids),
                          icon: const Icon(Icons.restore_rounded, size: 16),
                          label: const Text('Restore'),
                        ),
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 6),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () => _confirmDeleteForever(ids),
                          icon: const Icon(Icons.delete_forever_rounded,
                              size: 16, color: TGramColors.darkError),
                          label: const Text('Delete Forever'),
                        ),
                      ] else ...[
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 6),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () => _showMoveDialog(ids),
                          icon: const Icon(Icons.drive_file_move_rounded,
                              size: 16),
                          label: const Text('Move'),
                        ),
                        TextButton.icon(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 6),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () => ctrl.trashNodes(ids),
                          icon: const Icon(Icons.delete_outline_rounded,
                              size: 16, color: TGramColors.darkError),
                          label: const Text('Trash'),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          IconButton(
            onPressed: ctrl.clearSelection,
            icon: const Icon(Icons.close_rounded, size: 18),
            tooltip: 'Clear selection',
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }

  Widget _buildMultiSelectButton(BuildContext context) {
    return IconButton(
      tooltip: 'Multi-select',
      icon: const Icon(Icons.checklist_rounded, size: 18),
      visualDensity: VisualDensity.compact,
      onPressed: () =>
          ref.read(workspaceProvider.notifier).enterSelectionMode(),
    );
  }

  void _onNodeTap(BuildContext context, FsNode node, WorkspaceState state) {
    final ctrl = ref.read(workspaceProvider.notifier);
    if (HardwareKeyboard.instance.isShiftPressed) {
      ctrl.selectRangeTo(node.id);
      return;
    }
    final isModifierPressed = HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    if (isModifierPressed || state.isSelectionMode) {
      ctrl.toggleSelection(node.id, multi: true);
      return;
    }
    if (node.isFolder) {
      ctrl.openFolder(node.id);
      return;
    }
    final isDesktop = MediaQuery.sizeOf(context).width >= 960;
    // On mobile/touch viewports (no right-side inspector or modifier keys),
    // tapping a file enters multi-select mode so subsequent taps add/remove items.
    ctrl.toggleSelection(node.id, multi: !isDesktop);
  }

  void _onNodeLongPress(FsNode node) {
    HapticFeedback.selectionClick();
    ref.read(workspaceProvider.notifier).toggleSelection(node.id, multi: true);
  }

  Widget _buildSelectionIndicator(BuildContext context, bool selected) {
    final p = context.palette;
    return Icon(
      selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
      size: 20,
      color: selected ? TGramColors.brandBlue : p.onSurfaceVariant,
    );
  }

  Widget _sectionHeader(
    BuildContext context,
    String title,
    String meta, {
    Widget? trailingAction,
  }) {
    final p = context.palette;
    return Row(
      children: [
        Text(
          title.toUpperCase(),
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: p.onSurfaceVariant,
                letterSpacing: 0.8,
              ),
        ),
        const Spacer(),
        Text(
          meta,
          style: TGramTypography.mono(fontSize: 11, color: p.onSurfaceVariant),
        ),
        if (trailingAction != null) ...[
          const SizedBox(width: 6),
          trailingAction,
        ],
      ],
    );
  }

  Widget _buildSortButton(BuildContext context, WorkspaceState state) {
    return PopupMenuButton<FileSortField>(
      tooltip: 'Sort files',
      icon: const Icon(Icons.sort_rounded, size: 18),
      onSelected: (field) => ref.read(workspaceProvider.notifier).setSort(field),
      itemBuilder: (_) => const [
        PopupMenuItem(value: FileSortField.updated, child: Text('Updated')),
        PopupMenuItem(value: FileSortField.name, child: Text('Name')),
        PopupMenuItem(value: FileSortField.size, child: Text('Size')),
      ],
    );
  }

  Widget _buildFolderCard(
    BuildContext context,
    FsNode folder,
    WorkspaceState state,
  ) {
    final p = context.palette;
    final selected = state.selectedIds.contains(folder.id);

    return InkWell(
      onTap: () => _onNodeTap(context, folder, state),
      onLongPress: () => _onNodeLongPress(folder),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? p.surfaceVariant : p.surfaceContainer,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? TGramColors.brandBlue : p.outlineVariant,
          ),
        ),
        child: Row(
          children: [
            if (state.isSelectionMode) ...[
              _buildSelectionIndicator(context, selected),
              const SizedBox(width: 8),
            ],
            const Icon(Icons.folder_rounded,
                size: 26, color: TGramColors.brandBlue),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    folder.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    '${folder.childCount} items • ${Formatters.formatBytes(folder.sizeBytes)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TGramTypography.mono(
                      fontSize: 11,
                      color: p.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              onPressed: () => _openActionsMenu(folder),
              icon: Icon(Icons.more_vert, size: 18, color: p.onSurfaceVariant),
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFileListRow(
    BuildContext context,
    FsNode file,
    WorkspaceState state, {
    bool isFirst = false,
    bool isLast = false,
  }) {
    final p = context.palette;
    final selected = state.selectedIds.contains(file.id);
    final rowRadius = BorderRadius.vertical(
      top: isFirst ? const Radius.circular(11) : Radius.zero,
      bottom: isLast ? const Radius.circular(11) : Radius.zero,
    );

    return InkWell(
      onTap: () => _onNodeTap(context, file, state),
      onDoubleTap: state.isSelectionMode ? null : () => _openPreview(file),
      onLongPress: () => _onNodeLongPress(file),
      borderRadius: rowRadius,
      child: Container(
        decoration: BoxDecoration(
          color: selected ? p.surfaceVariant : Colors.transparent,
          borderRadius: rowRadius,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Row(
          children: [
            if (state.isSelectionMode) ...[
              _buildSelectionIndicator(context, selected),
              const SizedBox(width: 10),
            ],
            FileThumbnailTile(
              node: file,
              iconSize: 40,
              highlighted: selected,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          file.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w500,
                                color: selected ? TGramColors.brandBlue : null,
                              ),
                        ),
                      ),
                      if (file.isOfflinePinned) ...[
                        const SizedBox(width: 6),
                        const Icon(Icons.offline_pin_rounded,
                            size: 15, color: TGramColors.brandBlue),
                      ],
                      if (file.isStarred) ...[
                        const SizedBox(width: 4),
                        const Icon(Icons.star_rounded,
                            size: 15, color: TGramColors.warning),
                      ],
                      if (file.isMissingOnTelegram) ...[
                        const SizedBox(width: 6),
                        const MonoBadge(
                          text: 'Missing on Telegram',
                          backgroundColor: TGramColors.darkErrorContainer,
                          textColor: TGramColors.darkOnErrorContainer,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        Formatters.formatBytes(file.sizeBytes),
                        style: TGramTypography.mono(
                          fontSize: 11,
                          color: p.onSurfaceVariant,
                        ),
                      ),
                      if (file.sourceTitle != null)
                        MonoBadge(text: file.sourceTitle!),
                      for (final tag in file.tags)
                        MonoBadge(
                          text: tag.name,
                          backgroundColor: tag.color.withValues(alpha: 0.2),
                          textColor: tag.color,
                        ),
                    ],
                  ),
                ],
              ),
            ),
            if (MediaQuery.sizeOf(context).width >= 600)
              IconButton(
                onPressed: () => _openPreview(file),
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                tooltip: 'Preview / Stream',
              ),
            IconButton(
              onPressed: () => _openActionsMenu(file),
              icon: Icon(Icons.more_vert, size: 18, color: p.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFileGridCard(
    BuildContext context,
    FsNode file,
    WorkspaceState state,
  ) {
    final p = context.palette;
    final selected = state.selectedIds.contains(file.id);

    return InkWell(
      onTap: () => _onNodeTap(context, file, state),
      onDoubleTap: state.isSelectionMode ? null : () => _openPreview(file),
      onLongPress: () => _onNodeLongPress(file),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        decoration: BoxDecoration(
          color: selected ? p.surfaceVariant : p.surfaceContainer,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected ? TGramColors.brandBlue : p.outlineVariant,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Container(
                    color: p.surfaceContainerHigh,
                    child: FileThumbnailTile(
                      node: file,
                      iconSize: 48,
                      borderRadius: 0,
                      fillContainer: true,
                    ),
                  ),
                  if (state.isSelectionMode)
                    Positioned(
                      top: 8,
                      left: 8,
                      child: Container(
                        decoration: BoxDecoration(
                          color: p.surfaceContainerLowest.withValues(alpha: 0.85),
                          shape: BoxShape.circle,
                        ),
                        padding: const EdgeInsets.all(2),
                        child: _buildSelectionIndicator(context, selected),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          file.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                                color: selected ? TGramColors.brandBlue : null,
                              ),
                        ),
                        Text(
                          Formatters.formatBytes(file.sizeBytes),
                          style: TGramTypography.mono(
                            fontSize: 11,
                            color: p.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => _openActionsMenu(file),
                    icon: const Icon(Icons.more_vert, size: 18),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context, WorkspaceState state) {
    final p = context.palette;
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 360),
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: p.surfaceContainer,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: p.outlineVariant),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.folder_open_rounded,
                size: 46, color: TGramColors.brandBlue),
            const SizedBox(height: 12),
            Text(
              state.filter.hasAnyFilter
                  ? 'No matching files found'
                  : 'This view is empty',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              state.filter.hasAnyFilter
                  ? 'Try adjusting your FTS5 search query or filters.'
                  : 'Create a nested folder or drop files here to add them to Telegram.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRightInspector(BuildContext context, WorkspaceState state) {
    final p = context.palette;
    final selected = state.inspectedNode;
    final ctrl = ref.read(workspaceProvider.notifier);

    return Container(
      color: p.surfaceContainerLow,
      padding: const EdgeInsets.all(16),
      child: ListView(
        children: [
          if (selected != null) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'DETAILS',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: p.onSurfaceVariant,
                        letterSpacing: 0.8,
                      ),
                ),
                MonoBadge(
                  text: state.selectedIds.length > 1
                      ? '${state.selectedIds.length} Selected'
                      : 'Selected',
                  backgroundColor: p.secondaryContainer,
                  textColor: p.onSecondaryContainer,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: p.surfaceContainer,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: p.outlineVariant),
              ),
              child: Column(
                children: [
                  FileThumbnailTile(
                    node: selected,
                    width: selected.category == FileCategory.image ||
                            selected.category == FileCategory.video
                        ? 180
                        : 52,
                    height: selected.category == FileCategory.image ||
                            selected.category == FileCategory.video
                        ? 110
                        : 52,
                    iconSize: 52,
                    borderRadius: 12,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    selected.name,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    Formatters.formatBytes(selected.sizeBytes),
                    style: TGramTypography.mono(
                      fontSize: 12,
                      color: p.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: p.surfaceContainer,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: p.outlineVariant),
              ),
              child: Column(
                children: [
                  _detailRow(
                      context, 'Source', selected.sourceTitle ?? 'My Folders'),
                  const SizedBox(height: 6),
                  _detailRow(context, 'Modified',
                      Formatters.formatRelativeDate(selected.updatedAt)),
                  if (!selected.isFolder) ...[
                    const SizedBox(height: 6),
                    _detailRow(context, 'SHA-256',
                        Formatters.shortSha(selected.sha256)),
                  ],
                  if (selected.note != null && selected.note!.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        selected.note!,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            if (!selected.isFolder)
              FilledButton.icon(
                onPressed: () => _openPreview(selected),
                style: FilledButton.styleFrom(
                  backgroundColor: TGramColors.darkPrimary,
                  foregroundColor: Colors.white,
                  shape: const StadiumBorder(),
                ),
                icon: const Icon(Icons.visibility_rounded, size: 17),
                label: const Text('Preview / Stream'),
              ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _showRenameDialog(selected),
                  style: OutlinedButton.styleFrom(
                      shape: const StadiumBorder(),
                      side: BorderSide(color: p.outlineVariant)),
                  icon: const Icon(Icons.edit_rounded, size: 15),
                  label: const Text('Rename'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _showMoveDialog([selected.id]),
                  style: OutlinedButton.styleFrom(
                      shape: const StadiumBorder(),
                      side: BorderSide(color: p.outlineVariant)),
                  icon: const Icon(Icons.drive_file_move_rounded, size: 15),
                  label: const Text('Move'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _showTagsAndNoteDialog(selected),
                  style: OutlinedButton.styleFrom(
                      shape: const StadiumBorder(),
                      side: BorderSide(color: p.outlineVariant)),
                  icon: const Icon(Icons.label_rounded, size: 15),
                  label: const Text('Tags'),
                ),
                OutlinedButton.icon(
                  onPressed: () => ctrl.toggleOfflinePin(selected),
                  style: OutlinedButton.styleFrom(
                      shape: const StadiumBorder(),
                      side: BorderSide(color: p.outlineVariant)),
                  icon: Icon(
                    selected.isOfflinePinned
                        ? Icons.offline_pin_rounded
                        : Icons.offline_pin_outlined,
                    size: 15,
                  ),
                  label: Text(selected.isOfflinePinned ? 'Pinned' : 'Offline'),
                ),
              ],
            ),
            const SizedBox(height: 22),
          ],
          TransferPanel(transfers: state.transfers),
        ],
      ),
    );
  }

  Widget _detailRow(BuildContext context, String label, String val) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        Flexible(
          child: Text(
            val,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TGramTypography.mono(fontSize: 12),
          ),
        ),
      ],
    );
  }
}

class _FocusSearchIntent extends Intent {
  const _FocusSearchIntent();
}

class _NewFolderIntent extends Intent {
  const _NewFolderIntent();
}

class _RenameIntent extends Intent {
  const _RenameIntent();
}

class _TrashIntent extends Intent {
  const _TrashIntent();
}

class _BackUpIntent extends Intent {
  const _BackUpIntent();
}

class _QuickPreviewIntent extends Intent {
  const _QuickPreviewIntent();
}

class _SelectAllIntent extends Intent {
  const _SelectAllIntent();
}

class _ClearSelectionIntent extends Intent {
  const _ClearSelectionIntent();
}
