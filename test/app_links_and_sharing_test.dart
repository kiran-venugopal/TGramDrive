import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:tgramdrive/app/app.dart';
import 'package:tgramdrive/app/router/app_providers.dart';
import 'package:tgramdrive/app/theme/tgram_theme.dart';
import 'package:tgramdrive/core/security/secure_store.dart';
import 'package:tgramdrive/data/models/auth_state.dart';
import 'package:tgramdrive/data/models/fs_node.dart';
import 'package:tgramdrive/data/models/source_channel.dart';
import 'package:tgramdrive/data/sharing/app_link_handler.dart';
import 'package:tgramdrive/data/sharing/share_handler.dart';
import 'package:tgramdrive/ui/widgets/upload_destination_dialog.dart';

class _TestReadyAuthController extends AuthController {
  @override
  AuthState build() => const AuthState(
        step: AuthStep.ready,
        user: TelegramUser(id: 777001, firstName: 'Alex', lastName: 'Rivera'),
        usingDemoGateway: true,
      );
}

class _TestSettingsController extends SettingsController {
  @override
  AppSettingsState build() => const AppSettingsState();
}

class _RecordingWorkspaceController extends WorkspaceController {
  final List<({List<String> paths, int chatId, String? folderId})> uploads = [];
  final List<String?> openedFolders = [];
  int _folderSeq = 0;

  late final List<FsNode> _folders = [
    FsNode(
      id: 'existing_folder_1',
      name: 'Existing Folder',
      isFolder: true,
      createdAt: 1000,
      updatedAt: 1000,
    ),
  ];

  @override
  WorkspaceState build() {
    return WorkspaceState(
      initialized: true,
      onboardingCompleted: true,
      section: VirtualNavSection.myFolders,
      currentFolderId: 'existing_folder_1',
      mountedSources: const [
        SourceChannel(
          chatId: 777001,
          accessHash: 0,
          title: 'Saved Messages',
          sourceType: SourceType.savedMessages,
          canPost: true,
          canDelete: true,
        ),
      ],
      nodes: _folders,
      totalFolders: _folders.length,
    );
  }

  @override
  List<FsNode> getAllFolders() => List<FsNode>.from(_folders);

  @override
  FsNode? getNodeById(String nodeId) {
    for (final f in _folders) {
      if (f.id == nodeId) return f;
    }
    return null;
  }

  @override
  FsNode? createFolder(
    String name, {
    String? parentId,
    bool useCurrentFolderIfNull = true,
  }) {
    final effectiveParent = parentId ??
        (useCurrentFolderIfNull && state.section == VirtualNavSection.myFolders
            ? state.currentFolderId
            : null);
    final node = FsNode(
      id: 'created_folder_${++_folderSeq}',
      parentId: effectiveParent,
      name: name,
      isFolder: true,
      createdAt: 2000,
      updatedAt: 2000,
    );
    _folders.add(node);
    state = state.copyWith(
      nodes: List<FsNode>.from(_folders),
      totalFolders: _folders.length,
    );
    return node;
  }

  @override
  void openFolder(String? folderId) {
    openedFolders.add(folderId);
    state = state.copyWith(
      section: VirtualNavSection.myFolders,
      currentFolderId: folderId,
      clearCurrentFolder: folderId == null,
    );
  }

  @override
  Future<void> uploadItems({
    required List<UploadSourceItem> items,
    required int targetChatId,
    String? targetFolderId,
    bool useCurrentFolderIfNull = false,
  }) async {
    await uploadFiles(
      localPaths: items.map((e) => e.localPath ?? e.fileName).toList(),
      targetChatId: targetChatId,
      targetFolderId: targetFolderId,
      useCurrentFolderIfNull: useCurrentFolderIfNull,
    );
  }

  @override
  Future<void> uploadFiles({
    required List<String> localPaths,
    required int targetChatId,
    String? targetFolderId,
    bool useCurrentFolderIfNull = false,
  }) async {
    final destFolder = targetFolderId ??
        (useCurrentFolderIfNull && state.section == VirtualNavSection.myFolders
            ? state.currentFolderId
            : null);
    uploads.add((
      paths: List<String>.from(localPaths),
      chatId: targetChatId,
      folderId: destFolder,
    ));
  }
}

void main() {
  group('AppLinkTarget parsing & building', () {
    test('parses custom scheme and https app links accurately', () {
      final folderCustom = AppLinkTarget.parse('tgramdrive://folder/f_123');
      expect(folderCustom?.action, AppLinkAction.openFolder);
      expect(folderCustom?.targetId, 'f_123');

      final folderHttps =
          AppLinkTarget.parse('https://tgramdrive.app/folder/f_456');
      expect(folderHttps?.action, AppLinkAction.openFolder);
      expect(folderHttps?.targetId, 'f_456');

      final fileCustom = AppLinkTarget.parse('tgramdrive://file/n_789');
      expect(fileCustom?.action, AppLinkAction.openFile);
      expect(fileCustom?.targetId, 'n_789');

      final rootLink = AppLinkTarget.parse('tgramdrive://root');
      expect(rootLink?.action, AppLinkAction.openRoot);

      final httpsRoot = AppLinkTarget.parse('https://tgramdrive.app/');
      expect(httpsRoot?.action, AppLinkAction.openRoot);

      final sectionLink = AppLinkTarget.parse('tgramdrive://section/starred');
      expect(sectionLink?.action, AppLinkAction.openSection);
      expect(sectionLink?.section, VirtualNavSection.starred);

      final settingsLink =
          AppLinkTarget.parse('https://tgramdrive.app/settings');
      expect(settingsLink?.action, AppLinkAction.openSection);
      expect(settingsLink?.section, VirtualNavSection.settings);

      final searchLink =
          AppLinkTarget.parse('tgramdrive://search?q=vacation%20photos');
      expect(searchLink?.action, AppLinkAction.search);
      expect(searchLink?.query, 'vacation photos');

      final uploadLink =
          AppLinkTarget.parse('tgramdrive://upload?folder=Gallery');
      expect(uploadLink?.action, AppLinkAction.upload);
      expect(uploadLink?.folderName, 'Gallery');

      expect(AppLinkTarget.parse('https://unrelated.example.com/a'), isNull);
    });

    test('roundtrips generated folder, file, and section URIs', () {
      final folderUri = AppLinkTarget.buildFolderUri('folder_abc');
      final parsedFolder = AppLinkTarget.parse(folderUri.toString());
      expect(parsedFolder?.action, AppLinkAction.openFolder);
      expect(parsedFolder?.targetId, 'folder_abc');

      final rootUri = AppLinkTarget.buildFolderUri(null, universal: true);
      expect(
        AppLinkTarget.parse(rootUri.toString())?.action,
        AppLinkAction.openRoot,
      );

      final fileUri = AppLinkTarget.buildFileUri('file_xyz');
      final parsedFile = AppLinkTarget.parse(fileUri.toString());
      expect(parsedFile?.action, AppLinkAction.openFile);
      expect(parsedFile?.targetId, 'file_xyz');

      final secUri = AppLinkTarget.buildSectionUri(VirtualNavSection.offline);
      final parsedSec = AppLinkTarget.parse(secUri.toString());
      expect(parsedSec?.action, AppLinkAction.openSection);
      expect(parsedSec?.section, VirtualNavSection.offline);
    });
  });

  group('Cold-start buffering in ShareHandler and AppLinkHandler', () {
    test('buffers shared files until consumed and streams when active', () async {
      final share = ShareHandler();
      share.simulateIncomingFiles(['/tmp/photo1.jpg', '/tmp/photo2.jpg']);
      expect(share.hasPendingFiles, isTrue);

      final consumed = share.consumePendingFiles();
      expect(consumed, ['/tmp/photo1.jpg', '/tmp/photo2.jpg']);
      expect(share.hasPendingFiles, isFalse);

      final streamed = <List<String>>[];
      final sub = share.incomingFilesStream.listen(streamed.add);
      share.simulateIncomingFiles(['/tmp/video1.mp4']);
      await Future<void>.delayed(Duration.zero);

      expect(streamed, [
        ['/tmp/video1.mp4'],
      ]);
      expect(share.hasPendingFiles, isFalse);

      await sub.cancel();
      share.dispose();
    });

    test('buffers app links until consumed and streams when active', () async {
      final links = AppLinkHandler();
      links.simulateIncomingLink('tgramdrive://folder/f_1');
      expect(links.hasPendingLinks, isTrue);

      final pending = links.consumePendingLinks();
      expect(pending.length, 1);
      expect(pending.first.action, AppLinkAction.openFolder);
      expect(pending.first.targetId, 'f_1');
      expect(links.hasPendingLinks, isFalse);

      final streamed = <AppLinkTarget>[];
      final sub = links.incomingLinksStream.listen(streamed.add);
      links.simulateIncomingLink('https://tgramdrive.app/section/recent');
      await Future<void>.delayed(Duration.zero);

      expect(streamed.length, 1);
      expect(streamed.first.action, AppLinkAction.openSection);
      expect(streamed.first.section, VirtualNavSection.recent);

      await sub.cancel();
      links.dispose();
    });
  });

  group('UploadDestinationDialog & Workspace share/link integration', () {
    late Directory tempDir;
    late List<String> sampleFiles;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('tgramdrive_share_test_');
      final f1 = File(p.join(tempDir.path, 'IMG_001.jpg'));
      final f2 = File(p.join(tempDir.path, 'VID_002.mp4'));
      await f1.writeAsBytes([1, 2, 3, 4]);
      await f2.writeAsBytes([5, 6, 7, 8, 9]);
      sampleFiles = [f1.path, f2.path];
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    testWidgets('supports selecting Root or creating a separate folder',
        (tester) async {
      UploadDestinationResult? result;
      final existingFolders = [
        FsNode(
          id: 'f_photos',
          name: 'Photos',
          isFolder: true,
          createdAt: 1000,
          updatedAt: 1000,
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: TGramTheme.dark(),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () async {
                    result = await showDialog<UploadDestinationResult>(
                      context: ctx,
                      builder: (_) => UploadDestinationDialog(
                        filePaths: sampleFiles,
                        fromExternalShare: true,
                        writableSources: const [
                          SourceChannel(
                            chatId: 777001,
                            accessHash: 0,
                            title: 'Saved Messages',
                            sourceType: SourceType.savedMessages,
                            canPost: true,
                            canDelete: true,
                          ),
                        ],
                        folders: existingFolders,
                        onCreateFolder: (name, parentId) => FsNode(
                          id: 'new_gallery_folder',
                          parentId: parentId,
                          name: name,
                          isFolder: true,
                          createdAt: 2000,
                          updatedAt: 2000,
                        ),
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('Save 2 shared files'), findsOneWidget);
      expect(find.text('IMG_001.jpg'), findsOneWidget);
      expect(find.text('VID_002.mp4'), findsOneWidget);
      expect(find.text('My Folders (Root)'), findsOneWidget);

      // Create a separate folder inline and upload into it
      await tester.tap(find.text('New Folder'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField),
        'Gallery Vacation',
      );
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();

      expect(find.text('Upload to Gallery Vacation'), findsOneWidget);
      await tester.tap(find.text('Upload to Gallery Vacation'));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.targetChatId, 777001);
      expect(result!.targetFolderId, 'new_gallery_folder');
    });

    testWidgets(
        'WorkspaceScreen handles shared gallery files to Root even when in subfolder, and handles App Links',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final shareHandler = ShareHandler();
      final appLinkHandler = AppLinkHandler();
      final workspaceCtrl = _RecordingWorkspaceController();

      // Simulate cold-start shared files from a gallery app before UI mounts
      shareHandler.simulateIncomingFiles(sampleFiles);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureStoreProvider
                .overrideWithValue(SecureStore(MemorySecretStore())),
            authProvider.overrideWith(_TestReadyAuthController.new),
            workspaceProvider.overrideWith(() => workspaceCtrl),
            settingsProvider.overrideWith(_TestSettingsController.new),
            shareHandlerProvider.overrideWithValue(shareHandler),
            appLinkHandlerProvider.overrideWithValue(appLinkHandler),
          ],
          child: const TGramDriveApp(),
        ),
      );
      await tester.pumpAndSettle();

      // UploadDestinationDialog should open automatically for the incoming gallery files
      expect(find.text('Save 2 shared files'), findsOneWidget);

      // Even though workspace starts inside 'existing_folder_1', explicitly pick Root!
      await tester.tap(find.text('My Folders (Root)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Upload to Root folder'));
      await tester.pumpAndSettle();

      expect(workspaceCtrl.uploads.length, 1);
      expect(workspaceCtrl.uploads.first.paths, sampleFiles);
      expect(workspaceCtrl.uploads.first.folderId, isNull);

      // Now simulate an App Link opening 'existing_folder_1'
      appLinkHandler.simulateIncomingLink('tgramdrive://folder/existing_folder_1');
      await tester.pumpAndSettle();

      expect(workspaceCtrl.openedFolders.last, 'existing_folder_1');

      shareHandler.dispose();
      appLinkHandler.dispose();
    });
  });
}
