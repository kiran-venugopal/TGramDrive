import 'dart:async';
import 'dart:ui';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;

import '../../app/router/app_providers.dart';
import '../../app/theme/tgram_colors.dart';
import '../../app/theme/tgram_typography.dart';
import '../../core/utils/app_logger.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/fs_node.dart';
import '../../data/models/source_channel.dart';
import '../../data/models/sync_status.dart';
import '../../data/models/transfer_task.dart';
import '../../data/sharing/app_link_handler.dart';
import '../widgets/account_menu_sheet.dart';
import '../widgets/camera_capture_dialog.dart';
import '../widgets/create_folder_dialog.dart';
import '../widgets/file_actions_sheet.dart';
import '../widgets/file_icon_tile.dart';
import '../widgets/floating_nav_dock.dart';
import '../widgets/move_destination_dialog.dart';
import '../widgets/name_conflict_dialog.dart';
import '../widgets/status_banner.dart';
import '../widgets/tag_manager_sheet.dart';
import '../widgets/tgram_brand_header.dart';
import '../widgets/upload_destination_dialog.dart';
import '../widgets/upload_drop_panel.dart';
import '../widgets/user_profile_avatar.dart';
import 'channel_selection_screen.dart';
import 'preview_screen.dart';
import 'settings_screen.dart';

enum _FilesFilterChip {
  all,
  docs,
  sheets,
  archives,
  audio,
  photos,
  videos,
  offline,
  starred,
}

enum _SearchScopeChip {
  all,
  photos,
  videos,
  docs,
  archives,
  audio,
}

class WorkspaceScreen extends ConsumerStatefulWidget {
  const WorkspaceScreen({super.key});

  @override
  ConsumerState<WorkspaceScreen> createState() => _WorkspaceScreenState();
}

class _WorkspaceScreenState extends ConsumerState<WorkspaceScreen> {
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  final _mobileScrollCtrl = ScrollController();

  bool _isDraggingOver = false;
  bool _isPromptingUpload = false;
  bool _isPromptingConflicts = false;
  bool _isPickingFiles = false;
  bool _speedDialOpen = false;
  bool _isMobileScrolled = false;
  static const double _mobileTopBarHeight = 60.0;
  _FilesFilterChip _filesChip = _FilesFilterChip.all;
  _SearchScopeChip _searchScope = _SearchScopeChip.all;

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
    _mobileScrollCtrl.addListener(_onMobileScroll);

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

  void _onMobileScroll() {
    final scrolled =
        _mobileScrollCtrl.hasClients && _mobileScrollCtrl.offset > 24;
    if (scrolled != _isMobileScrolled) {
      setState(() => _isMobileScrolled = scrolled);
    }
  }

  @override
  void dispose() {
    _shareSub?.cancel();
    _linkSub?.cancel();
    _mobileScrollCtrl.removeListener(_onMobileScroll);
    _mobileScrollCtrl.dispose();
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
        ctrl.selectSection(VirtualNavSection.search);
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

  Future<void> _pickAndUploadFiles({
    String? initialFolderIdOverride,
    FileType fileType = FileType.any,
  }) async {
    if (_isPickingFiles) return;
    _isPickingFiles = true;
    final items = <UploadSourceItem>[];
    try {
      final files = await FilePicker.pickFiles(type: fileType);
      if (files.isEmpty) return;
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
        } else {
          final bytes = await f.readAsBytes();
          items.add(UploadSourceItem(
            fileName: f.name,
            sizeBytes: f.lengthSync() ?? bytes.length,
            bytes: bytes,
          ));
        }
      }
    } on PlatformException catch (e, st) {
      AppLogger.instance.error('Upload', e, st);
      if (mounted) {
        final detail = e.message?.trim().isNotEmpty == true
            ? e.message!.trim()
            : e.code;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open file picker: $detail')),
        );
      }
      return;
    } catch (e, st) {
      AppLogger.instance.error('Upload', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not select files: $e')),
        );
      }
      return;
    } finally {
      _isPickingFiles = false;
    }
    if (!mounted || items.isEmpty) return;
    await _promptUploadDestinationAndRun(
      items,
      initialFolderIdOverride: initialFolderIdOverride,
    );
  }

  Future<void> _openCameraPickerSheet() async {
    final usesNativeMobileCamera = kIsWeb ||
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    if (!usesNativeMobileCamera) {
      await _openDesktopCameraDialog();
      return;
    }

    final isVideo = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const ValueKey('camera_take_photo_option'),
              leading: const Icon(Icons.photo_camera_rounded),
              title: const Text('Take photo'),
              onTap: () => Navigator.of(ctx).pop(false),
            ),
            ListTile(
              key: const ValueKey('camera_record_video_option'),
              leading: const Icon(Icons.videocam_rounded),
              title: const Text('Record video'),
              onTap: () => Navigator.of(ctx).pop(true),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (isVideo == null || !mounted) return;
    await _captureFromCamera(isVideo: isVideo);
  }

  Future<UploadSourceItem> _toCameraUploadItem(
    XFile captured, {
    required bool isVideo,
  }) async {
    final fallbackExt = isVideo ? 'mp4' : 'jpg';
    final fallbackPrefix = isVideo ? 'video' : 'photo';
    final baseName = captured.name.trim().isNotEmpty
        ? captured.name.trim()
        : (captured.path.trim().isNotEmpty ? p.basename(captured.path) : '');
    final fileName = baseName.isNotEmpty
        ? baseName
        : '${fallbackPrefix}_${DateTime.now().millisecondsSinceEpoch}.$fallbackExt';

    if (kIsWeb) {
      final bytes = await captured.readAsBytes();
      return UploadSourceItem(
        fileName: fileName,
        sizeBytes: bytes.length,
        bytes: bytes,
      );
    }
    final size = await captured.length();
    return UploadSourceItem(
      fileName: fileName,
      sizeBytes: size,
      localPath: captured.path,
    );
  }

  Future<void> _openDesktopCameraDialog({bool initialVideoMode = false}) async {
    if (_isPickingFiles || !mounted) return;
    _isPickingFiles = true;
    UploadSourceItem? item;
    try {
      final result = await showDialog<CameraCaptureResult>(
        context: context,
        builder: (_) => CameraCaptureDialog(
          initialVideoMode: initialVideoMode,
        ),
      );
      if (result == null) return;
      item = await _toCameraUploadItem(
        result.file,
        isVideo: result.isVideo,
      );
    } catch (e, st) {
      AppLogger.instance.error('Camera', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open camera: $e')),
        );
      }
      return;
    } finally {
      _isPickingFiles = false;
    }
    if (!mounted) return;
    await _promptUploadDestinationAndRun([item]);
  }

  Future<void> _captureFromCamera({required bool isVideo}) async {
    if (_isPickingFiles) return;
    _isPickingFiles = true;
    UploadSourceItem? item;
    try {
      final picker = ImagePicker();
      final captured = isVideo
          ? await picker.pickVideo(source: ImageSource.camera)
          : await picker.pickImage(source: ImageSource.camera);
      if (captured == null) return;

      item = await _toCameraUploadItem(captured, isVideo: isVideo);
    } on PlatformException catch (e, st) {
      AppLogger.instance.error('Upload', e, st);
      if (mounted) {
        final detail = e.message?.trim().isNotEmpty == true
            ? e.message!.trim()
            : e.code;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open camera: $detail')),
        );
      }
      return;
    } catch (e, st) {
      AppLogger.instance.error('Upload', e, st);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not capture media: $e')),
        );
      }
      return;
    } finally {
      _isPickingFiles = false;
    }
    if (!mounted) return;
    await _promptUploadDestinationAndRun([item]);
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
      final resolvedItems = await _resolveUploadNameConflicts(
        items: items,
        targetFolderId: result.targetFolderId,
      );
      if (resolvedItems == null || !mounted) return;
      if (fromExternalShare) {
        ctrl.openFolder(result.targetFolderId);
      }

      await ctrl.uploadItems(
        items: resolvedItems,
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

  Future<List<UploadSourceItem>?> _resolveUploadNameConflicts({
    required List<UploadSourceItem> items,
    required String? targetFolderId,
  }) async {
    final ctrl = ref.read(workspaceProvider.notifier);
    final existing = ctrl.getSiblingNames(targetFolderId);
    final existingLower = existing.map((n) => n.trim().toLowerCase()).toSet();
    final locationLabel = targetFolderId == null
        ? 'My Folders'
        : (ctrl.getNodeById(targetFolderId)?.name ?? 'Folder');

    final seenLower = Set<String>.from(existingLower);
    final reservedSuggestedLower = <String>{};
    final conflicts = <NameConflictEntry>[];

    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final trimmed = item.fileName.trim();
      final lower = trimmed.toLowerCase();
      if (seenLower.contains(lower)) {
        final suggested = ctrl.suggestNonConflictingName(
          parentId: targetFolderId,
          desiredName: trimmed,
          isFolder: false,
          extraTakenLowerNames: reservedSuggestedLower,
          numbered: true,
        );
        reservedSuggestedLower.add(suggested.toLowerCase());
        conflicts.add(NameConflictEntry(
          id: '$i',
          originalName: trimmed,
          suggestedName: suggested,
          isFolder: false,
          locationLabel: locationLabel,
          existingSiblingNames: existing.toSet(),
          targetGroupKey: targetFolderId ?? '__ROOT__',
          detail: existingLower.contains(lower)
              ? 'A file with this name already exists here.'
              : 'Duplicate filename in selected upload batch.',
        ));
      } else {
        seenLower.add(lower);
        reservedSuggestedLower.add(lower);
      }
    }

    if (conflicts.isEmpty) return items;

    final resolutions = await showDialog<Map<String, String>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => NameConflictDialog(
        conflicts: conflicts,
        subtitle:
            'One or more uploaded files conflict with existing names. Choose the file names to upload:',
        confirmLabel: 'Upload with Names',
      ),
    );
    if (resolutions == null) return null;

    return [
      for (var i = 0; i < items.length; i++)
        UploadSourceItem(
          fileName: resolutions['$i'] ?? items[i].fileName,
          sizeBytes: items[i].sizeBytes,
          localPath: items[i].localPath,
          bytes: items[i].bytes,
        ),
    ];
  }

  Future<void> _promptSyncNameConflicts() async {
    if (_isPromptingConflicts || !mounted) return;
    final conflicts = ref.read(workspaceProvider).pendingNameConflicts;
    if (conflicts.isEmpty) return;

    _isPromptingConflicts = true;
    try {
      final ctrl = ref.read(workspaceProvider.notifier);
      final entries = <NameConflictEntry>[];
      for (final c in conflicts) {
        final existing = ctrl.getSiblingNames(
          c.parentId,
          excludeNodeIds: {c.nodeId},
        );
        entries.add(NameConflictEntry(
          id: c.nodeId,
          originalName: c.originalName,
          suggestedName: c.resolvedName,
          isFolder: c.isFolder,
          locationLabel: c.locationPath == '/' ? 'My Folders' : c.locationPath,
          existingSiblingNames: existing.toSet(),
          targetGroupKey: c.parentId ?? '__ROOT__',
          detail:
              'Synced from another device while "${c.originalName}" already existed here.',
        ));
      }

      final resolutions = await showDialog<Map<String, String>>(
        context: context,
        barrierDismissible: false,
        builder: (_) => NameConflictDialog(
          conflicts: entries,
          subtitle:
              'Cloud sync found conflicting folder or file names. Choose the final name to keep for each:',
          confirmLabel: 'Save Names',
          cancelLabel: 'Keep Suggested',
        ),
      );
      if (!mounted) return;
      if (resolutions != null) {
        await ctrl.resolveNameConflicts(resolutions);
      } else {
        ctrl.dismissNameConflicts();
      }
    } finally {
      _isPromptingConflicts = false;
    }
  }

  Future<void> _showCreateFolderDialog() async {
    final state = ref.read(workspaceProvider);
    final ctrl = ref.read(workspaceProvider.notifier);
    final parentId = state.section == VirtualNavSection.myFolders
        ? state.currentFolderId
        : null;
    final location = state.breadcrumbs.isEmpty
        ? 'My Folders'
        : state.breadcrumbs.last.name;
    final existingNames = ctrl.getSiblingNames(parentId).toSet();
    final name = await showDialog<String>(
      context: context,
      builder: (_) => CreateFolderDialog(
        locationLabel: location,
        cloudSyncEnabled: state.syncStatus.isCloudSyncEnabled,
        existingSiblingNames: existingNames,
      ),
    );
    if (name != null && name.isNotEmpty) {
      ctrl.createFolder(name);
    }
  }

  Future<void> _showRenameDialog(FsNode node) async {
    final ctrl = ref.read(workspaceProvider.notifier);
    final existingNames = ctrl
        .getSiblingNames(node.parentId, excludeNodeIds: {node.id})
        .toSet();
    final name = await showDialog<String>(
      context: context,
      builder: (_) => CreateFolderDialog(
        locationLabel: node.sourceTitle ?? 'My Folders',
        cloudSyncEnabled:
            ref.read(workspaceProvider).syncStatus.isCloudSyncEnabled,
        initialName: node.name,
        title: node.isFolder ? 'Rename Folder' : 'Rename File',
        confirmLabel: 'Rename',
        fieldLabel: node.isFolder ? 'Folder name' : 'File name',
        hintText:
            node.isFolder ? 'Enter folder name...' : 'Enter file name...',
        existingSiblingNames: existingNames,
      ),
    );
    if (name != null && name.isNotEmpty && name != node.name) {
      await ctrl.renameNode(node, name);
    }
  }

  Future<void> _showMoveDialog(
    List<String> nodeIds, {
    bool copyRef = false,
  }) async {
    final ctrl = ref.read(workspaceProvider.notifier);
    final folders = ctrl.getAllFolders();
    final dest = await showDialog<String>(
      context: context,
      builder: (_) => MoveDestinationDialog(
        folders: folders,
        excludedIds: nodeIds.toSet(),
        title: copyRef ? 'Copy reference to folder' : 'Move to folder',
        actionLabel: copyRef ? 'Copy Here' : 'Move Here',
      ),
    );
    if (dest == null || !mounted) return;
    final folderId = dest == '__ROOT__' ? null : dest;
    if (copyRef) {
      ctrl.copyReference(nodeIds.first, folderId);
      return;
    }

    final existingInDest = ctrl.getSiblingNames(
      folderId,
      excludeNodeIds: nodeIds.toSet(),
    );
    final existingLower =
        existingInDest.map((n) => n.trim().toLowerCase()).toSet();
    final seenLower = Set<String>.from(existingLower);
    final reservedSuggestedLower = <String>{};
    final locationLabel = folderId == null
        ? 'My Folders'
        : (ctrl.getNodeById(folderId)?.name ?? 'Folder');
    final conflicts = <NameConflictEntry>[];

    for (final id in nodeIds) {
      final node = ctrl.getNodeById(id);
      if (node == null || node.parentId == folderId) continue;
      final lower = node.name.trim().toLowerCase();
      if (seenLower.contains(lower)) {
        final suggested = ctrl.suggestNonConflictingName(
          parentId: folderId,
          desiredName: node.name,
          isFolder: node.isFolder,
          extraTakenLowerNames: reservedSuggestedLower,
          excludeNodeIds: nodeIds.toSet(),
          numbered: true,
        );
        reservedSuggestedLower.add(suggested.toLowerCase());
        conflicts.add(NameConflictEntry(
          id: node.id,
          originalName: node.name,
          suggestedName: suggested,
          isFolder: node.isFolder,
          locationLabel: locationLabel,
          existingSiblingNames: existingInDest.toSet(),
          targetGroupKey: folderId ?? '__ROOT__',
          detail: existingLower.contains(lower)
              ? 'An item with this name already exists in $locationLabel.'
              : 'Multiple moved items share this name.',
        ));
      } else {
        seenLower.add(lower);
        reservedSuggestedLower.add(lower);
      }
    }

    Map<String, String>? renamedNames;
    if (conflicts.isNotEmpty) {
      renamedNames = await showDialog<Map<String, String>>(
        context: context,
        barrierDismissible: false,
        builder: (_) => NameConflictDialog(
          conflicts: conflicts,
          subtitle:
              'Choose names for the conflicting items being moved to $locationLabel:',
          confirmLabel: 'Move with Names',
        ),
      );
      if (renamedNames == null || !mounted) return;
    }

    ctrl.moveNodes(nodeIds, folderId, renamedNames: renamedNames);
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
        onToggleTag: (tagId, attach) =>
            ctrl.toggleNodeTag(node.id, tagId, attach),
        onSaveNote: (note) => ctrl.updateNodeNote(node.id, note),
      ),
    );
  }

  Future<void> _openPreview(
    FsNode node, {
    List<FsNode>? customSiblings,
  }) async {
    if (node.isFolder) {
      ref.read(workspaceProvider.notifier).openFolder(node.id);
      return;
    }
    final files = (customSiblings ??
            ref
                .read(workspaceProvider)
                .nodes
                .where((n) => !n.isFolder)
                .toList())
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

  void _switchSection(
    VirtualNavSection section, {
    int? sourceChatId,
  }) {
    final ctrl = ref.read(workspaceProvider.notifier);
    final current = ref.read(workspaceProvider).section;
    if (current == VirtualNavSection.search &&
        section != VirtualNavSection.search) {
      _searchCtrl.clear();
      _searchScope = _SearchScopeChip.all;
      ctrl.updateFilter(const SearchFilterQuery());
    }
    if (section != VirtualNavSection.myFolders &&
        section != VirtualNavSection.allFiles &&
        section != VirtualNavSection.sources) {
      _filesChip = _FilesFilterChip.all;
    }
    if (_isMobileScrolled) {
      setState(() => _isMobileScrolled = false);
    }
    ctrl.selectSection(section, sourceChatId: sourceChatId);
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

    if (state.pendingNameConflicts.isNotEmpty && !_isPromptingConflicts) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _promptSyncNameConflicts();
      });
    }

    final inSelection = state.isSelectionMode || state.selectedIds.isNotEmpty;
    final canNavigateUp = state.section == VirtualNavSection.myFolders &&
        state.currentFolderId != null;

    return PopScope(
      canPop: !inSelection && !canNavigateUp && !_speedDialOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_speedDialOpen) {
          setState(() => _speedDialOpen = false);
          return;
        }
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
          const SingleActivator(LogicalKeyboardKey.escape):
              const _ClearSelectionIntent(),
        },
        child: Actions(
          actions: <Type, Action<Intent>>{
            _FocusSearchIntent: CallbackAction<_FocusSearchIntent>(
              onInvoke: (_) {
                _switchSection(VirtualNavSection.search);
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
            _ClearSelectionIntent: CallbackAction<_ClearSelectionIntent>(
              onInvoke: (_) {
                if (_speedDialOpen) {
                  setState(() => _speedDialOpen = false);
                } else if (state.isSelectionMode ||
                    state.selectedIds.isNotEmpty) {
                  ref.read(workspaceProvider.notifier).clearSelection();
                }
                return null;
              },
            ),
          },
          child: Focus(
            autofocus: true,
            onKeyEvent: (_, event) {
              if (event is! KeyDownEvent || _isEditableTextFocused()) {
                return KeyEventResult.ignored;
              }
              final key = event.logicalKey;
              final hw = HardwareKeyboard.instance;
              final hasPrimaryModifier = hw.isMetaPressed || hw.isControlPressed;
              if (key == LogicalKeyboardKey.backspace && !hasPrimaryModifier) {
                ref.read(workspaceProvider.notifier).navigateUp();
                return KeyEventResult.handled;
              }
              if (key == LogicalKeyboardKey.delete) {
                if (state.selectedIds.isNotEmpty) {
                  ref
                      .read(workspaceProvider.notifier)
                      .trashNodes(state.selectedIds.toList());
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              }
              if (key == LogicalKeyboardKey.space && !hasPrimaryModifier) {
                final inspected = state.inspectedNode;
                if (inspected != null) {
                  _openPreview(inspected);
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              }
              if (key == LogicalKeyboardKey.keyA && hasPrimaryModifier) {
                ref.read(workspaceProvider.notifier).selectAllVisible();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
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
                            child: SafeArea(
                              child: _buildSidebar(
                                context,
                                state,
                                closeOnTap: true,
                              ),
                            ),
                          ),
                    body: SafeArea(
                      bottom: false,
                      child: isDesktop
                          ? _buildDesktopShell(
                              context, state, auth.usingDemoGateway)
                          : _buildMobileShell(
                              context, state, auth.usingDemoGateway),
                    ),
                  ),
                  if (_isDraggingOver)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: Container(
                          color: TGramColors.brandSky.withValues(alpha: 0.18),
                          child: Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 28, vertical: 20),
                              decoration: BoxDecoration(
                                color: context.palette.surfaceContainer,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: TGramColors.brandSky,
                                  width: 2,
                                ),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.cloud_upload_rounded,
                                      size: 42, color: TGramColors.brandSky),
                                  const SizedBox(height: 8),
                                  Text(
                                    'Drop files to upload to Telegram',
                                    style:
                                        Theme.of(context).textTheme.titleMedium,
                                  ),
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

  // ---------------------------------------------------------------------------
  // Shells (Desktop & Mobile)
  // ---------------------------------------------------------------------------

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
              child: _buildSearchField(
                context,
                state,
                hintText: 'Search files, folders, and media...',
                onTapSearch: () {
                  if (state.section != VirtualNavSection.search) {
                    _switchSection(VirtualNavSection.search);
                  }
                },
              ),
            ),
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildViewModeToggle(context, state),
              const SizedBox(width: 8),
              IconButton(
                onPressed: () => _switchSection(VirtualNavSection.settings),
                tooltip: 'Settings',
                icon: const Icon(Icons.settings_rounded, size: 20),
              ),
              const SizedBox(width: 4),
              _buildAccountAvatarButton(context),
            ],
          ),
        ),
        Expanded(
          child: Row(
            children: [
              SizedBox(
                width: 244,
                child: _buildSidebar(context, state),
              ),
              VerticalDivider(
                  width: 1, color: p.outlineVariant.withValues(alpha: 0.4)),
              Expanded(
                child: _buildSectionBody(
                  context,
                  state,
                  usingDemoGateway,
                  isDesktop: true,
                ),
              ),
              if (state.inspectedNode != null) ...[
                VerticalDivider(
                    width: 1, color: p.outlineVariant.withValues(alpha: 0.4)),
                SizedBox(
                  width: 316,
                  child: _buildRightInspector(context, state),
                ),
              ],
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
    final p = context.palette;
    final scrolled = _isMobileScrolled;

    return Stack(
      children: [
        Positioned.fill(
          child: _buildSectionBody(
            context,
            state,
            usingDemoGateway,
            isDesktop: false,
          ),
        ),
        // Non-scrolled header background & centered brand title; completely
        // non-blocking once scrolled so items underneath remain clickable.
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: _mobileTopBarHeight,
          child: IgnorePointer(
            ignoring: scrolled,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOut,
              opacity: scrolled ? 0.0 : 1.0,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 68),
                decoration: BoxDecoration(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  border: Border(
                    bottom: BorderSide(
                      color: p.outlineVariant.withValues(alpha: 0.35),
                    ),
                  ),
                ),
                child: Center(
                  child: AnimatedScale(
                    duration: const Duration(milliseconds: 140),
                    scale: scrolled ? 0.95 : 1.0,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const TGramBrandLogo(size: 28),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            'TGramDrive',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .titleLarge
                                ?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.25,
                                ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          top: 10,
          left: 16,
          child: Builder(
            builder: (ctx) => _FloatingTopButton(
              scrolled: scrolled,
              tooltip: 'Open navigation menu',
              onTap: () => Scaffold.of(ctx).openDrawer(),
              child: const Icon(Icons.menu_rounded, size: 22),
            ),
          ),
        ),
        Positioned(
          top: 11,
          right: 16,
          child: _buildAccountAvatarButton(context, floatingGlass: scrolled),
        ),
        if (state.section != VirtualNavSection.settings)
          Positioned.fill(
            child: FloatingNavDock(
              activeSection: state.section,
              speedDialOpen: _speedDialOpen,
              onSelectSection: (sec) => _switchSection(sec),
              onToggleSpeedDial: (open) =>
                  setState(() => _speedDialOpen = open),
              onCreateFolder: _showCreateFolderDialog,
              onPickMedia: _openCameraPickerSheet,
              onUploadFile: _pickAndUploadFiles,
            ),
          ),
      ],
    );
  }

  Widget _buildAccountAvatarButton(
    BuildContext context, {
    bool floatingGlass = false,
  }) {
    final p = context.palette;
    final initials = ref.watch(authProvider.select((a) => a.user?.initials));
    final photoBytes =
        ref.watch(authProvider.select((a) => a.profilePhotoBytes));
    return Tooltip(
      message: 'Account & settings',
      child: InkWell(
        key: const ValueKey('top_bar_account_button'),
        onTap: () => showAccountMenuSheet(context, ref),
        customBorder: const CircleBorder(),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: BackdropFilter(
            filter: ImageFilter.blur(
              sigmaX: floatingGlass ? 14 : 0,
              sigmaY: floatingGlass ? 14 : 0,
            ),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: floatingGlass
                    ? p.surfaceContainerLow.withValues(alpha: 0.85)
                    : p.primaryContainer.withValues(alpha: 0.22),
                shape: BoxShape.circle,
                border: Border.all(
                  color: floatingGlass
                      ? p.outlineVariant.withValues(alpha: 0.5)
                      : p.primary.withValues(alpha: 0.35),
                ),
                boxShadow: floatingGlass
                    ? [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.18),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ]
                    : null,
              ),
              child: UserProfileAvatar(
                photoBytes: photoBytes,
                initials: initials,
                size: 38,
                backgroundColor: Colors.transparent,
                textColor: p.primary,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSectionBody(
    BuildContext context,
    WorkspaceState state,
    bool usingDemoGateway, {
    required bool isDesktop,
  }) {
    return switch (state.section) {
      VirtualNavSection.settings => Padding(
          padding: EdgeInsets.only(top: isDesktop ? 0 : _mobileTopBarHeight),
          child: const SettingsScreen(embedded: true),
        ),
      VirtualNavSection.media =>
        _buildMediaGalleryPane(context, state, isDesktop: isDesktop),
      VirtualNavSection.search =>
        _buildSearchPane(context, state, isDesktop: isDesktop),
      _ => _buildFilesPane(context, state, usingDemoGateway,
          isDesktop: isDesktop),
    };
  }

  // ---------------------------------------------------------------------------
  // Sidebar / Drawer
  // ---------------------------------------------------------------------------

  Widget _buildSidebar(
    BuildContext context,
    WorkspaceState state, {
    bool closeOnTap = false,
  }) {
    final p = context.palette;

    void select(VirtualNavSection sec, {int? sourceChatId}) {
      _switchSection(sec, sourceChatId: sourceChatId);
      if (closeOnTap) Navigator.of(context).pop();
    }

    return Material(
      color: p.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
        children: [
          if (closeOnTap) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    const TGramBrandLogo(size: 26),
                    const SizedBox(width: 10),
                    Text(
                      'TGramDrive',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ],
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded, size: 20),
                ),
              ],
            ),
            const SizedBox(height: 12),
          ],
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: p.surfaceContainer,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: p.outlineVariant.withValues(alpha: 0.45),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Telegram Cloud',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      switch (state.syncStatus.mode) {
                        SyncMode.cloudSynced => 'Synced',
                        SyncMode.syncing => 'Syncing...',
                        SyncMode.localOnly => 'Local',
                        SyncMode.missingRemoteIndex => 'Fallback',
                        SyncMode.floodWait => 'Rate Limit',
                        _ => 'Ready',
                      },
                      style: TGramTypography.mono(
                        fontSize: 11,
                        color: p.primary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${state.totalFiles} files · ${Formatters.formatBytes(state.totalBytes)}',
                  style: TGramTypography.mono(
                    fontSize: 11,
                    color: p.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Expanded(
            child: ListView(
              children: [
                _navItem(
                  context,
                  icon: Icons.image_rounded,
                  label: 'Media Gallery',
                  selected: state.section == VirtualNavSection.media,
                  onTap: () => select(VirtualNavSection.media),
                ),
                _navItem(
                  context,
                  icon: Icons.folder_copy_rounded,
                  label: 'Files & Folders',
                  selected: state.section == VirtualNavSection.myFolders,
                  onTap: () => select(VirtualNavSection.myFolders),
                ),
                _navItem(
                  context,
                  icon: Icons.search_rounded,
                  label: 'Search',
                  selected: state.section == VirtualNavSection.search,
                  onTap: () => select(VirtualNavSection.search),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Divider(
                    height: 1,
                    color: p.outlineVariant.withValues(alpha: 0.4),
                  ),
                ),
                _navItem(
                  context,
                  icon: Icons.layers_rounded,
                  label: 'All Files',
                  selected: state.section == VirtualNavSection.allFiles,
                  onTap: () => select(VirtualNavSection.allFiles),
                ),
                _navItem(
                  context,
                  icon: Icons.star_rounded,
                  label: 'Starred',
                  selected: state.section == VirtualNavSection.starred,
                  onTap: () => select(VirtualNavSection.starred),
                ),
                _navItem(
                  context,
                  icon: Icons.schedule_rounded,
                  label: 'Recent',
                  selected: state.section == VirtualNavSection.recent,
                  onTap: () => select(VirtualNavSection.recent),
                ),
                _navItem(
                  context,
                  icon: Icons.offline_pin_rounded,
                  label: 'Offline',
                  selected: state.section == VirtualNavSection.offline,
                  onTap: () => select(VirtualNavSection.offline),
                ),
                _navItem(
                  context,
                  icon: Icons.delete_outline_rounded,
                  label: 'Trash',
                  selected: state.section == VirtualNavSection.trash,
                  onTap: () => select(VirtualNavSection.trash),
                ),
                const SizedBox(height: 16),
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
                          if (closeOnTap) Navigator.of(context).pop();
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const ChannelSelectionScreen(
                                  isSettingsEdit: true),
                            ),
                          );
                        },
                        child: Icon(Icons.edit_rounded,
                            size: 15, color: p.primary),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                for (final src in state.mountedSources)
                  _sourceItem(context, src, state, onSelected: () {
                    select(VirtualNavSection.sources, sourceChatId: src.chatId);
                  }),
                if (state.tags.isNotEmpty) ...[
                  const SizedBox(height: 16),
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
                          borderRadius: BorderRadius.circular(12)),
                      selected: state.filter.tagId == tag.id,
                      selectedTileColor:
                          p.primaryContainer.withValues(alpha: 0.16),
                      leading: CircleAvatar(
                        radius: 6,
                        backgroundColor: tag.color,
                      ),
                      title: Text(tag.name),
                      onTap: () {
                        final same = state.filter.tagId == tag.id;
                        ref.read(workspaceProvider.notifier).updateFilter(
                              state.filter.copyWith(
                                tagId: same ? null : tag.id,
                                clearTag: same,
                              ),
                            );
                        if (closeOnTap) Navigator.of(context).pop();
                      },
                    ),
                ],
                if (closeOnTap) ...[
                  const SizedBox(height: 10),
                  _navItem(
                    context,
                    icon: Icons.settings_rounded,
                    label: 'Settings',
                    selected: state.section == VirtualNavSection.settings,
                    onTap: () {
                      Navigator.of(context).pop();
                      Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => const SettingsScreen()),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        ],
        ),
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
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? p.primaryContainer.withValues(alpha: 0.18)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              Icon(icon,
                  size: 19, color: selected ? p.primary : p.onSurfaceVariant),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: selected
                            ? p.primary
                            : Theme.of(context).colorScheme.onSurface,
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w500,
                      ),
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
    WorkspaceState state, {
    required VoidCallback onSelected,
  }) {
    final p = context.palette;
    final selected = state.section == VirtualNavSection.sources &&
        state.sourceChatIdFilter == src.chatId;
    final count =
        ref.read(workspaceProvider.notifier).db?.getSourceFileCount(src.chatId) ??
            0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: InkWell(
        onTap: onSelected,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: selected
                ? p.primaryContainer.withValues(alpha: 0.16)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Icon(
                src.sourceType == SourceType.savedMessages
                    ? Icons.inbox_rounded
                    : src.sourceType == SourceType.bot
                        ? Icons.smart_toy_rounded
                        : src.sourceType == SourceType.privateChat
                            ? Icons.person_rounded
                            : (src.sourceType == SourceType.supergroup ||
                                    src.sourceType == SourceType.group)
                                ? Icons.groups_rounded
                                : (src.canPost
                                    ? Icons.folder_shared_rounded
                                    : Icons.campaign_rounded),
                size: 17,
                color: selected ? p.primary : p.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  src.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: selected ? p.primary : p.onSurfaceVariant,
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

  // ---------------------------------------------------------------------------
  // Screen 1: Seamless Media Gallery (media/code.html)
  // ---------------------------------------------------------------------------

  Widget _buildMediaGalleryPane(
    BuildContext context,
    WorkspaceState state, {
    required bool isDesktop,
  }) {
    final p = context.palette;
    final mediaNodes = state.nodes
        .where((n) =>
            !n.isFolder &&
            (n.category == FileCategory.image ||
                n.category == FileCategory.video))
        .toList();

    final showBatchBar = state.isSelectionMode || state.selectedIds.length > 1;
    return Column(
      children: [
        if (showBatchBar)
          Padding(
            padding: EdgeInsets.fromLTRB(
              16,
              (isDesktop ? 10 : _mobileTopBarHeight + 10),
              16,
              8,
            ),
            child: _buildBatchActionBar(context, state),
          ),
        if (isDesktop)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
            child: Row(
              children: [
                Text(
                  'Media Gallery',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                const SizedBox(width: 10),
                Text(
                  '${mediaNodes.length} items',
                  style: TGramTypography.mono(
                    fontSize: 12,
                    color: p.onSurfaceVariant,
                  ),
                ),
                const Spacer(),
                OutlinedButton.icon(
                  key: const ValueKey('desktop_camera_button_media'),
                  onPressed: _openDesktopCameraDialog,
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(
                      color: p.outlineVariant.withValues(alpha: 0.6),
                    ),
                    shape: const StadiumBorder(),
                  ),
                  icon: const Icon(Icons.photo_camera_rounded, size: 17),
                  label: const Text('Camera'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: () =>
                      _pickAndUploadFiles(fileType: FileType.media),
                  style: FilledButton.styleFrom(
                    backgroundColor: TGramColors.brandSky,
                    foregroundColor: Colors.white,
                    shape: const StadiumBorder(),
                  ),
                  icon: const Icon(Icons.add_photo_alternate_rounded, size: 17),
                  label: const Text('Upload Media'),
                ),
              ],
            ),
          ),
        Expanded(
          child: mediaNodes.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.photo_library_outlined,
                          size: 48,
                          color: p.primary,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'No photos or videos yet',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Tap + to upload photos or videos from your device or mount Telegram channels.',
                          textAlign: TextAlign.center,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                )
              : GridView.builder(
                  controller: isDesktop ? null : _mobileScrollCtrl,
                  padding: EdgeInsets.only(
                    top: isDesktop
                        ? 0
                        : (showBatchBar ? 0 : _mobileTopBarHeight),
                    bottom: isDesktop ? 24 : 104,
                  ),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: isDesktop ? 4 : 2,
                    crossAxisSpacing: 1,
                    mainAxisSpacing: 1,
                    childAspectRatio: 1.0,
                  ),
                  itemCount: mediaNodes.length,
                  itemBuilder: (_, idx) {
                    final item = mediaNodes[idx];
                    final selected = state.selectedIds.contains(item.id);
                    return GestureDetector(
                      onTap: () => _onNodeTap(
                        context,
                        item,
                        state,
                        customSiblings: mediaNodes,
                      ),
                      onLongPress: () => _onNodeLongPress(item),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          FileThumbnailTile(
                            node: item,
                            borderRadius: 0,
                            fillContainer: true,
                            iconSize: 44,
                          ),
                          if (selected)
                            Container(
                              color: p.primary.withValues(alpha: 0.28),
                            ),
                          if (state.isSelectionMode || selected)
                            Positioned(
                              top: 8,
                              left: 8,
                              child: Container(
                                decoration: BoxDecoration(
                                  color: p.surfaceContainerLowest
                                      .withValues(alpha: 0.85),
                                  shape: BoxShape.circle,
                                ),
                                padding: const EdgeInsets.all(2),
                                child:
                                    _buildSelectionIndicator(context, selected),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Screen 2: Dedicated Search Screen (search/code.html)
  // ---------------------------------------------------------------------------

  Widget _buildSearchPane(
    BuildContext context,
    WorkspaceState state, {
    required bool isDesktop,
  }) {
    final p = context.palette;
    final ctrl = ref.read(workspaceProvider.notifier);

    final results = state.nodes.where((n) {
      return switch (_searchScope) {
        _SearchScopeChip.all => true,
        _SearchScopeChip.photos => n.category == FileCategory.image,
        _SearchScopeChip.videos => n.category == FileCategory.video,
        _SearchScopeChip.docs =>
          n.category == FileCategory.document || n.category == FileCategory.code,
        _SearchScopeChip.archives => n.category == FileCategory.archive,
        _SearchScopeChip.audio => n.category == FileCategory.audio,
      };
    }).toList();

    return CustomScrollView(
      controller: isDesktop ? null : _mobileScrollCtrl,
      slivers: [
        if (!isDesktop)
          const SliverToBoxAdapter(
            child: SizedBox(height: _mobileTopBarHeight),
          ),
        if (state.isSelectionMode || state.selectedIds.length > 1)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                isDesktop ? 20 : 16,
                14,
                isDesktop ? 20 : 16,
                0,
              ),
              child: _buildBatchActionBar(context, state),
            ),
          ),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              isDesktop ? 20 : 16,
              16,
              isDesktop ? 20 : 16,
              12,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!isDesktop) ...[
                  _buildSearchField(
                    context,
                    state,
                    hintText: 'Search files, folders, and media...',
                    autofocus: true,
                    onSubmitted: (val) {
                      if (val.trim().isNotEmpty) {
                        ctrl.addRecentSearch(val);
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                ],
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final scope in _SearchScopeChip.values) ...[
                        _pillChip(
                          context,
                          label: switch (scope) {
                            _SearchScopeChip.all => 'All',
                            _SearchScopeChip.photos => 'Photos',
                            _SearchScopeChip.videos => 'Videos',
                            _SearchScopeChip.docs => 'Docs',
                            _SearchScopeChip.archives => 'Archives',
                            _SearchScopeChip.audio => 'Audio',
                          },
                          selected: _searchScope == scope,
                          onTap: () => setState(() => _searchScope = scope),
                        ),
                        const SizedBox(width: 6),
                      ],
                    ],
                  ),
                ),
                if (state.recentSearches.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Recent searches',
                        style: Theme.of(context).textTheme.labelMedium?.copyWith(
                              color: p.onSurfaceVariant,
                            ),
                      ),
                      TextButton(
                        onPressed: ctrl.clearRecentSearches,
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                          'Clear',
                          style:
                              Theme.of(context).textTheme.labelSmall?.copyWith(
                                    color: p.primary,
                                  ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final term in state.recentSearches)
                        InkWell(
                          onTap: () {
                            _searchCtrl.text = term;
                            ctrl.updateFilter(
                              state.filter.copyWith(text: term),
                            );
                          },
                          borderRadius: BorderRadius.circular(999),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 7),
                            decoration: BoxDecoration(
                              color: p.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: p.outlineVariant.withValues(alpha: 0.5),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.history_rounded,
                                    size: 15, color: p.onSurfaceVariant),
                                const SizedBox(width: 6),
                                Text(
                                  term,
                                  style: Theme.of(context).textTheme.labelMedium,
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 18),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Results',
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    Text(
                      '${results.length} ${results.length == 1 ? 'item' : 'items'}',
                      style: TGramTypography.mono(
                        fontSize: 12,
                        color: p.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        if (results.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.search_off_rounded,
                      size: 44,
                      color: p.onSurfaceVariant,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'No matching files or media found',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: p.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              isDesktop ? 20 : 16,
              0,
              isDesktop ? 20 : 16,
              isDesktop ? 24 : 104,
            ),
            sliver: SliverList.separated(
              itemCount: results.length,
              separatorBuilder: (_, _) => const SizedBox(height: 6),
              itemBuilder: (_, idx) => _buildFileListCard(
                context,
                results[idx],
                state,
                siblings: results,
                showDateInMeta: true,
              ),
            ),
          ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // Screen 3: Files & Folders (files_list_view & files_grid_view)
  // ---------------------------------------------------------------------------

  Widget _buildFilesPane(
    BuildContext context,
    WorkspaceState state,
    bool usingDemoGateway, {
    required bool isDesktop,
  }) {
    final p = context.palette;
    final ctrl = ref.read(workspaceProvider.notifier);

    final folders = state.nodes.where((n) => n.isFolder).toList();
    final rawFiles = state.nodes.where((n) => !n.isFolder).toList();
    final files = _applyFilesChipFilter(rawFiles);
    final groups = _groupFilesByDate(files);

    final showHeaderRow = state.breadcrumbs.isNotEmpty ||
        state.section != VirtualNavSection.myFolders ||
        isDesktop;
    final showBatchBar =
        state.isSelectionMode || state.selectedIds.length > 1;
    final hasActiveTransfer = state.transfers.any((t) =>
        t.state == TransferState.running || t.state == TransferState.queued);

    Widget buildHeaderControls() {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StatusBanner(
            syncStatus: state.syncStatus,
            indexerProgress: state.indexerProgress,
            usingDemoGateway: usingDemoGateway,
            onRestoreSync: () => ctrl.restoreSavedMessagesIndex(),
            onDismissSyncBanner: () => ctrl.dismissSyncBanner(),
          ),
          if (showHeaderRow) ...[
            Row(
              children: [
                Expanded(child: _buildBreadcrumbs(context, state)),
                if (state.section == VirtualNavSection.trash)
                  FilledButton.icon(
                    onPressed:
                        state.nodes.isEmpty ? null : _confirmEmptyTrash,
                    style: FilledButton.styleFrom(
                      backgroundColor: TGramColors.darkErrorContainer,
                      foregroundColor: TGramColors.darkOnErrorContainer,
                      shape: const StadiumBorder(),
                    ),
                    icon: const Icon(Icons.delete_forever_rounded, size: 17),
                    label: const Text('Empty Trash'),
                  )
                else if (isDesktop) ...[
                  OutlinedButton.icon(
                    key: const ValueKey('desktop_camera_button_files'),
                    onPressed: _openDesktopCameraDialog,
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(
                          color: p.outlineVariant.withValues(alpha: 0.6)),
                      shape: const StadiumBorder(),
                    ),
                    icon: const Icon(Icons.photo_camera_rounded, size: 17),
                    label: const Text('Camera'),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: _showCreateFolderDialog,
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(
                          color: p.outlineVariant.withValues(alpha: 0.6)),
                      shape: const StadiumBorder(),
                    ),
                    icon: const Icon(Icons.create_new_folder_rounded, size: 17),
                    label: const Text('New Folder'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _pickAndUploadFiles,
                    style: FilledButton.styleFrom(
                      backgroundColor: TGramColors.brandSky,
                      foregroundColor: Colors.white,
                      shape: const StadiumBorder(),
                    ),
                    icon: const Icon(Icons.upload_rounded, size: 17),
                    label: const Text('Upload Files'),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 12),
          ],
          if (showBatchBar) ...[
            _buildBatchActionBar(context, state),
            const SizedBox(height: 10),
          ],
        ],
      );
    }

    final fileSlivers = <Widget>[
      if (!isDesktop) ...[
        const SliverToBoxAdapter(
          child: SizedBox(height: _mobileTopBarHeight + 12),
        ),
        SliverToBoxAdapter(child: buildHeaderControls()),
      ],
      if (folders.isNotEmpty) ...[
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                Text(
                  'Folders',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                const Spacer(),
                Text(
                  state.isGridView
                      ? '${folders.length} items'
                      : '${folders.length} folders',
                  style: TGramTypography.mono(
                    fontSize: 12,
                    color: p.onSurfaceVariant,
                  ),
                ),
                if (files.isEmpty && !state.isSelectionMode) ...[
                  const SizedBox(width: 6),
                  _buildMultiSelectButton(context),
                ],
              ],
            ),
          ),
        ),
        if (state.isGridView)
          SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: isDesktop ? 4 : 2,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              mainAxisExtent: 104,
            ),
            itemCount: folders.length,
            itemBuilder: (_, i) =>
                _buildFolderGridCard(context, folders[i], state),
          )
        else
          SliverToBoxAdapter(
            child: SizedBox(
              height: 64,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: folders.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, i) =>
                    _buildFolderCompactCard(context, folders[i], state),
              ),
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 22)),
      ],
      if (rawFiles.isNotEmpty || _filesChip != _FilesFilterChip.all) ...[
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'Files',
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const Spacer(),
                  if (!state.isSelectionMode) _buildMultiSelectButton(context),
                  _buildSortButton(context, state),
                  const SizedBox(width: 4),
                  _buildViewModeToggle(context, state),
                ],
              ),
              const SizedBox(height: 10),
              _buildFilesTypeChipsRow(context, state),
              const SizedBox(height: 14),
            ],
          ),
        ),
        if (files.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 32),
              child: Center(
                child: Text(
                  'No files match this filter',
                  style: Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.copyWith(color: p.onSurfaceVariant),
                ),
              ),
            ),
          )
        else
          for (final group in groups) ...[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    group.label,
                    style: Theme.of(context)
                        .textTheme
                        .labelMedium
                        ?.copyWith(color: p.onSurfaceVariant),
                  ),
                ),
              ),
            ),
            if (state.isGridView)
              SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: isDesktop ? 4 : 2,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  mainAxisExtent: 162,
                ),
                itemCount: group.items.length,
                itemBuilder: (_, i) => _buildFileGridCard(
                  context,
                  group.items[i],
                  state,
                  siblings: files,
                ),
              )
            else
              SliverList.separated(
                itemCount: group.items.length,
                separatorBuilder: (_, _) => const SizedBox(height: 6),
                itemBuilder: (_, i) => _buildFileListCard(
                  context,
                  group.items[i],
                  state,
                  siblings: files,
                ),
              ),
            const SliverToBoxAdapter(child: SizedBox(height: 16)),
          ],
      ],
      SliverToBoxAdapter(
        child: SizedBox(height: isDesktop ? 24 : 104),
      ),
    ];

    return Padding(
      padding: EdgeInsets.fromLTRB(
        isDesktop ? 20 : 16,
        isDesktop ? 16 : 0,
        isDesktop ? 20 : 16,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isDesktop) buildHeaderControls(),
          Expanded(
            child: folders.isEmpty && files.isEmpty
                ? Column(
                    children: [
                      if (!isDesktop) ...[
                        const SizedBox(height: _mobileTopBarHeight + 12),
                        buildHeaderControls(),
                      ],
                      Expanded(child: _buildEmptyState(context, state)),
                    ],
                  )
                : CustomScrollView(
                    controller: isDesktop ? null : _mobileScrollCtrl,
                    slivers: fileSlivers,
                  ),
          ),
          if (hasActiveTransfer) ...[
            const SizedBox(height: 8),
            ActiveTransferBar(transfers: state.transfers),
            SizedBox(height: isDesktop ? 10 : 88),
          ],
        ],
      ),
    );
  }

  List<FsNode> _applyFilesChipFilter(List<FsNode> rawFiles) {
    return switch (_filesChip) {
      _FilesFilterChip.all => rawFiles,
      _FilesFilterChip.docs => rawFiles
          .where((n) =>
              (n.category == FileCategory.document &&
                  !Formatters.isSpreadsheet(n.name)) ||
              n.category == FileCategory.code)
          .toList(),
      _FilesFilterChip.sheets =>
        rawFiles.where((n) => Formatters.isSpreadsheet(n.name)).toList(),
      _FilesFilterChip.archives =>
        rawFiles.where((n) => n.category == FileCategory.archive).toList(),
      _FilesFilterChip.audio =>
        rawFiles.where((n) => n.category == FileCategory.audio).toList(),
      _FilesFilterChip.photos =>
        rawFiles.where((n) => n.category == FileCategory.image).toList(),
      _FilesFilterChip.videos =>
        rawFiles.where((n) => n.category == FileCategory.video).toList(),
      _FilesFilterChip.offline =>
        rawFiles.where((n) => n.isOfflinePinned).toList(),
      _FilesFilterChip.starred => rawFiles.where((n) => n.isStarred).toList(),
    };
  }

  List<({String label, List<FsNode> items})> _groupFilesByDate(
    List<FsNode> files,
  ) {
    final groups = <({String label, List<FsNode> items})>[];
    String? currentLabel;
    List<FsNode>? currentItems;

    for (final file in files) {
      final label = Formatters.formatDateGroupLabel(file.displayTimestampMs);
      if (label != currentLabel) {
        currentLabel = label;
        currentItems = <FsNode>[file];
        groups.add((label: label, items: currentItems));
      } else {
        currentItems!.add(file);
      }
    }
    return groups;
  }

  Widget _buildViewModeToggle(BuildContext context, WorkspaceState state) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final containerBg =
        isDark ? p.surfaceContainerLow : p.surfaceContainerLowest;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: containerBg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: p.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ViewToggleBtn(
            icon: Icons.grid_view_rounded,
            tooltip: 'Grid view',
            selected: state.isGridView,
            onTap: () =>
                ref.read(workspaceProvider.notifier).toggleViewMode(true),
          ),
          _ViewToggleBtn(
            icon: Icons.view_list_rounded,
            tooltip: 'List view',
            selected: !state.isGridView,
            onTap: () =>
                ref.read(workspaceProvider.notifier).toggleViewMode(false),
          ),
        ],
      ),
    );
  }

  bool _isEditableTextFocused() {
    if (_searchFocus.hasFocus) return true;
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return false;
    return ctx.widget is EditableText ||
        ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  Widget _buildSearchField(
    BuildContext context,
    WorkspaceState state, {
    required String hintText,
    bool autofocus = false,
    VoidCallback? onTapSearch,
    ValueChanged<String>? onSubmitted,
  }) {
    final p = context.palette;
    return TextField(
      controller: _searchCtrl,
      focusNode: _searchFocus,
      autofocus: autofocus,
      onTap: onTapSearch,
      onSubmitted: onSubmitted,
      onChanged: (val) {
        if (onTapSearch != null &&
            state.section != VirtualNavSection.search &&
            val.isNotEmpty) {
          _switchSection(VirtualNavSection.search);
        }
        ref
            .read(workspaceProvider.notifier)
            .updateFilter(state.filter.copyWith(text: val));
      },
      decoration: InputDecoration(
        prefixIcon: Icon(Icons.search_rounded, size: 20, color: p.primary),
        hintText: hintText,
        isDense: true,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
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
        _ => 'Files',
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
                  Icon(Icons.home_rounded, size: 18, color: p.onSurfaceVariant),
                  const SizedBox(width: 6),
                  Text('My Folders',
                      style: Theme.of(context).textTheme.titleSmall),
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
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        color: crumb.id == state.currentFolderId
                            ? p.primary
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

  Widget _buildFilesTypeChipsRow(BuildContext context, WorkspaceState state) {
    final items = <(_FilesFilterChip, String)>[
      (_FilesFilterChip.all, 'All'),
      (_FilesFilterChip.docs, 'Docs'),
      (_FilesFilterChip.sheets, 'Sheets'),
      (_FilesFilterChip.archives, 'Archives'),
      (_FilesFilterChip.audio, 'Audio'),
      (_FilesFilterChip.photos, 'Photos'),
      (_FilesFilterChip.videos, 'Videos'),
      (_FilesFilterChip.offline, 'Offline'),
      (_FilesFilterChip.starred, 'Starred'),
    ];

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final (chip, label) in items) ...[
            _pillChip(
              context,
              label: label,
              selected: _filesChip == chip,
              onTap: () => setState(() => _filesChip = chip),
            ),
            const SizedBox(width: 6),
          ],
          if (state.filter.hasAnyFilter || _filesChip != _FilesFilterChip.all)
            _pillChip(
              context,
              label: 'Clear',
              selected: false,
              onTap: () {
                _searchCtrl.clear();
                setState(() => _filesChip = _FilesFilterChip.all);
                ref.read(workspaceProvider.notifier).clearFilters();
              },
            ),
        ],
      ),
    );
  }

  Widget _pillChip(
    BuildContext context, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final inactiveBg =
        isDark ? p.surfaceContainerLow : p.surfaceContainerLowest;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? p.primaryContainer.withValues(alpha: 0.22)
              : inactiveBg,
          borderRadius: BorderRadius.circular(999),
          border: selected
              ? null
              : Border.all(color: p.outlineVariant.withValues(alpha: 0.5)),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: selected ? p.primary : p.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Cards & Batch Action Bar
  // ---------------------------------------------------------------------------

  Widget _buildBatchActionBar(BuildContext context, WorkspaceState state) {
    final p = context.palette;
    final ctrl = ref.read(workspaceProvider.notifier);
    final ids = state.selectedIds.toList();
    final allSelected =
        state.nodes.isNotEmpty && ids.length >= state.nodes.length;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: p.primaryContainer.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.primary),
      ),
      child: Row(
        children: [
          Text(
            '${ids.length} selected',
            maxLines: 1,
            softWrap: false,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: p.primary,
                ),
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
      icon: const Icon(Icons.checklist_rounded, size: 19),
      visualDensity: VisualDensity.compact,
      onPressed: () =>
          ref.read(workspaceProvider.notifier).enterSelectionMode(),
    );
  }

  /// Tap behavior:
  /// - In bulk selection mode (or Shift / Ctrl / Cmd held): toggle selection.
  /// - Otherwise, folder -> open folder; file -> open PreviewScreen!
  void _onNodeTap(
    BuildContext context,
    FsNode node,
    WorkspaceState state, {
    List<FsNode>? customSiblings,
  }) {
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
    _openPreview(node, customSiblings: customSiblings);
  }

  /// Long-press / hold behavior: triggers bulk selection view!
  void _onNodeLongPress(FsNode node) {
    HapticFeedback.selectionClick();
    ref.read(workspaceProvider.notifier).toggleSelection(node.id, multi: true);
  }

  Widget _buildSelectionIndicator(BuildContext context, bool selected) {
    final p = context.palette;
    return Icon(
      selected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
      size: 20,
      color: selected ? p.primary : p.onSurfaceVariant,
    );
  }

  Widget _buildSortButton(BuildContext context, WorkspaceState state) {
    return PopupMenuButton<FileSortField>(
      tooltip: 'Sort files',
      icon: const Icon(Icons.sort_rounded, size: 19),
      onSelected: (field) => ref.read(workspaceProvider.notifier).setSort(field),
      itemBuilder: (_) => const [
        PopupMenuItem(value: FileSortField.updated, child: Text('Updated')),
        PopupMenuItem(value: FileSortField.name, child: Text('Name')),
        PopupMenuItem(value: FileSortField.size, child: Text('Size')),
      ],
    );
  }

  /// Compact horizontal folder card for List View (`files_list_view/code.html`).
  Widget _buildFolderCompactCard(
    BuildContext context,
    FsNode folder,
    WorkspaceState state,
  ) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final selected = state.selectedIds.contains(folder.id);
    final cardBg = selected
        ? p.primaryContainer.withValues(alpha: 0.16)
        : (isDark ? p.surfaceContainerLow : p.surfaceContainerLowest);

    return InkWell(
      onTap: () => _onNodeTap(context, folder, state),
      onLongPress: () => _onNodeLongPress(folder),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        width: 176,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected
                ? p.primary
                : p.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
        child: Row(
          children: [
            if (state.isSelectionMode) ...[
              _buildSelectionIndicator(context, selected),
              const SizedBox(width: 6),
            ],
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: p.surfaceContainer,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(Icons.folder_rounded, size: 20, color: p.primary),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    folder.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                  ),
                  Text(
                    '${folder.childCount} files',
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
          ],
        ),
      ),
    );
  }

  /// Rich 2-column folder card for Grid View (`files_grid_view/code.html`).
  Widget _buildFolderGridCard(
    BuildContext context,
    FsNode folder,
    WorkspaceState state,
  ) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final selected = state.selectedIds.contains(folder.id);
    final cardBg = selected
        ? p.primaryContainer.withValues(alpha: 0.16)
        : (isDark ? p.surfaceContainerLow : p.surfaceContainerLowest);

    return InkWell(
      onTap: () => _onNodeTap(context, folder, state),
      onLongPress: () => _onNodeLongPress(folder),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected
                ? p.primary
                : p.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (state.isSelectionMode) ...[
                      _buildSelectionIndicator(context, selected),
                      const SizedBox(width: 6),
                    ],
                    Icon(Icons.folder_rounded, size: 28, color: p.primary),
                  ],
                ),
                InkWell(
                  onTap: () => _openActionsMenu(folder),
                  borderRadius: BorderRadius.circular(999),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(Icons.more_horiz_rounded,
                        size: 18, color: p.onSurfaceVariant),
                  ),
                ),
              ],
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  folder.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                Text(
                  '${folder.childCount} files · ${Formatters.formatBytes(folder.sizeBytes)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TGramTypography.mono(
                    fontSize: 11,
                    color: p.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// List View file card (`files_list_view/code.html` & `search/code.html`).
  Widget _buildFileListCard(
    BuildContext context,
    FsNode file,
    WorkspaceState state, {
    List<FsNode>? siblings,
    bool showDateInMeta = false,
  }) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final selected = state.selectedIds.contains(file.id);
    final cardBg = selected
        ? p.primaryContainer.withValues(alpha: 0.16)
        : (isDark ? p.surfaceContainerLow : p.surfaceContainerLowest);

    final ext = Formatters.extensionOf(file.name).toUpperCase();
    final typePrefix = file.isFolder
        ? 'Folder'
        : (ext.isNotEmpty ? ext : file.category.name.toUpperCase());
    final baseMeta = file.isFolder
        ? '${file.childCount} items · ${Formatters.formatBytes(file.sizeBytes)}'
        : '$typePrefix · ${Formatters.formatBytes(file.sizeBytes)}';
    final fullMeta = showDateInMeta
        ? '$baseMeta · ${Formatters.formatDateGroupLabel(file.displayTimestampMs)}'
        : baseMeta;

    return InkWell(
      onTap: () => _onNodeTap(context, file, state, customSiblings: siblings),
      onLongPress: () => _onNodeLongPress(file),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? p.primary
                : p.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
        child: Row(
          children: [
            if (state.isSelectionMode) ...[
              _buildSelectionIndicator(context, selected),
              const SizedBox(width: 8),
            ],
            FileThumbnailTile(
              node: file,
              iconSize: 40,
              borderRadius: 6,
              highlighted: selected,
              showVideoBadge: true,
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
                          style:
                              Theme.of(context).textTheme.labelMedium?.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: selected ? p.primary : null,
                                  ),
                        ),
                      ),
                      if (file.isOfflinePinned) ...[
                        const SizedBox(width: 6),
                        Icon(Icons.offline_pin_rounded,
                            size: 14, color: p.primary),
                      ],
                      if (file.isStarred) ...[
                        const SizedBox(width: 4),
                        const Icon(Icons.star_rounded,
                            size: 14, color: TGramColors.warning),
                      ],
                      if (file.isMissingOnTelegram) ...[
                        const SizedBox(width: 6),
                        const MonoBadge(
                          text: 'Missing',
                          backgroundColor: TGramColors.darkErrorContainer,
                          textColor: TGramColors.darkOnErrorContainer,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    fullMeta,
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
              onPressed: () => _openActionsMenu(file),
              icon: Icon(Icons.more_horiz_rounded,
                  size: 19, color: p.onSurfaceVariant),
              visualDensity: VisualDensity.compact,
              tooltip: '${file.name} options',
            ),
          ],
        ),
      ),
    );
  }

  /// Grid View file card (`files_grid_view/code.html`).
  Widget _buildFileGridCard(
    BuildContext context,
    FsNode file,
    WorkspaceState state, {
    List<FsNode>? siblings,
  }) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final selected = state.selectedIds.contains(file.id);
    final cardBg = selected
        ? p.primaryContainer.withValues(alpha: 0.16)
        : (isDark ? p.surfaceContainerLow : p.surfaceContainerLowest);
    final ext = Formatters.extensionOf(file.name).toUpperCase();
    final meta =
        '${ext.isNotEmpty ? '$ext · ' : ''}${Formatters.formatBytes(file.sizeBytes)}';

    return InkWell(
      onTap: () => _onNodeTap(context, file, state, customSiblings: siblings),
      onLongPress: () => _onNodeLongPress(file),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected
                ? p.primary
                : p.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 96,
              width: double.infinity,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  FileThumbnailTile(
                    node: file,
                    iconSize: 44,
                    borderRadius: 0,
                    fillContainer: true,
                  ),
                  if (state.isSelectionMode)
                    Positioned(
                      top: 8,
                      left: 8,
                      child: Container(
                        decoration: BoxDecoration(
                          color:
                              p.surfaceContainerLowest.withValues(alpha: 0.85),
                          shape: BoxShape.circle,
                        ),
                        padding: const EdgeInsets.all(2),
                        child: _buildSelectionIndicator(context, selected),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 6, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            file.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .labelMedium
                                ?.copyWith(
                                  fontWeight: FontWeight.w600,
                                  color: selected ? p.primary : null,
                                ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            meta,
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
                    InkWell(
                      onTap: () => _openActionsMenu(file),
                      borderRadius: BorderRadius.circular(999),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(Icons.more_horiz_rounded,
                            size: 18, color: p.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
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
          color: p.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: p.outlineVariant.withValues(alpha: 0.5)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.folder_open_rounded, size: 46, color: p.primary),
            const SizedBox(height: 12),
            Text(
              state.filter.hasAnyFilter
                  ? 'No matching files found'
                  : 'No files yet',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              state.filter.hasAnyFilter
                  ? 'Try adjusting your search query or filters.'
                  : 'Tap + to upload from device or create a folder.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Right Inspector (Desktop)
  // ---------------------------------------------------------------------------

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
                borderRadius: BorderRadius.circular(16),
                border:
                    Border.all(color: p.outlineVariant.withValues(alpha: 0.5)),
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
                borderRadius: BorderRadius.circular(14),
                border:
                    Border.all(color: p.outlineVariant.withValues(alpha: 0.5)),
              ),
              child: Column(
                children: [
                  _detailRow(
                      context, 'Source', selected.sourceTitle ?? 'My Folders'),
                  const SizedBox(height: 6),
                  _detailRow(
                      context,
                      selected.isFolder ? 'Modified' : 'Uploaded',
                      Formatters.formatRelativeDate(
                          selected.displayTimestampMs)),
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
                  backgroundColor: TGramColors.brandSky,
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
                      side: BorderSide(
                          color: p.outlineVariant.withValues(alpha: 0.6))),
                  icon: const Icon(Icons.edit_rounded, size: 15),
                  label: const Text('Rename'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _showMoveDialog([selected.id]),
                  style: OutlinedButton.styleFrom(
                      shape: const StadiumBorder(),
                      side: BorderSide(
                          color: p.outlineVariant.withValues(alpha: 0.6))),
                  icon: const Icon(Icons.drive_file_move_rounded, size: 15),
                  label: const Text('Move'),
                ),
                OutlinedButton.icon(
                  onPressed: () => _showTagsAndNoteDialog(selected),
                  style: OutlinedButton.styleFrom(
                      shape: const StadiumBorder(),
                      side: BorderSide(
                          color: p.outlineVariant.withValues(alpha: 0.6))),
                  icon: const Icon(Icons.label_rounded, size: 15),
                  label: const Text('Tags'),
                ),
                OutlinedButton.icon(
                  onPressed: () => ctrl.toggleOfflinePin(selected),
                  style: OutlinedButton.styleFrom(
                      shape: const StadiumBorder(),
                      side: BorderSide(
                          color: p.outlineVariant.withValues(alpha: 0.6))),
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
          ],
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

class _FloatingTopButton extends StatelessWidget {
  const _FloatingTopButton({
    required this.scrolled,
    required this.tooltip,
    required this.onTap,
    required this.child,
  });

  final bool scrolled;
  final String tooltip;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: BackdropFilter(
            filter: ImageFilter.blur(
              sigmaX: scrolled ? 14 : 0,
              sigmaY: scrolled ? 14 : 0,
            ),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: scrolled
                    ? p.surfaceContainerLow.withValues(alpha: 0.85)
                    : Colors.transparent,
                shape: BoxShape.circle,
                border: scrolled
                    ? Border.all(color: p.outlineVariant.withValues(alpha: 0.5))
                    : null,
                boxShadow: scrolled
                    ? [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.18),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ]
                    : null,
              ),
              child: Center(child: child),
            ),
          ),
        ),
      ),
    );
  }
}

class _ViewToggleBtn extends StatelessWidget {
  const _ViewToggleBtn({
    required this.icon,
    required this.tooltip,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: 34,
          height: 28,
          decoration: BoxDecoration(
            color: selected
                ? p.primaryContainer.withValues(alpha: 0.22)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Icon(
            icon,
            size: 18,
            color: selected ? p.primary : p.onSurfaceVariant,
          ),
        ),
      ),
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

class _ClearSelectionIntent extends Intent {
  const _ClearSelectionIntent();
}
