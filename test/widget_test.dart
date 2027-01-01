import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tgramdrive/app/app.dart';
import 'package:tgramdrive/app/router/app_providers.dart';
import 'package:tgramdrive/app/theme/tgram_theme.dart';
import 'package:tgramdrive/core/security/secure_store.dart';
import 'package:tgramdrive/data/models/auth_state.dart';
import 'package:tgramdrive/data/models/fs_node.dart';
import 'package:tgramdrive/data/models/source_channel.dart';
import 'package:tgramdrive/data/models/sync_status.dart';
import 'package:tgramdrive/data/models/transfer_task.dart';
import 'package:tgramdrive/data/streaming/cache_manager_api.dart';
import 'package:tgramdrive/data/sync/channel_indexer.dart';
import 'package:tgramdrive/data/tdlib/telegram_gateway.dart';
import 'package:tgramdrive/ui/screens/channel_selection_screen.dart';
import 'package:tgramdrive/ui/screens/login_screen.dart';
import 'package:tgramdrive/ui/screens/preview_screen.dart';
import 'package:tgramdrive/ui/screens/settings_screen.dart';
import 'package:tgramdrive/ui/screens/workspace_screen.dart';
import 'package:tgramdrive/ui/widgets/name_conflict_dialog.dart';
import 'package:tgramdrive/ui/widgets/status_banner.dart';
import 'package:tgramdrive/ui/widgets/sync_permission_modal.dart';
import 'package:tgramdrive/ui/widgets/upload_drop_panel.dart';

class _StubAuthController extends AuthController {
  String? lastSubmittedPhone;

  @override
  AuthState build() => const AuthState(step: AuthStep.waitPhoneNumber);

  @override
  Future<void> submitPhone(String phone) async {
    lastSubmittedPhone = phone;
  }
}

class _StubReadyAuthController extends AuthController {
  @override
  AuthState build() => const AuthState(
        step: AuthStep.ready,
        user: TelegramUser(id: 777001, firstName: 'Alex', lastName: 'Rivera'),
        usingDemoGateway: true,
      );
}

class _StubWorkspaceController extends WorkspaceController {
  @override
  WorkspaceState build() {
    final now = DateTime.now().millisecondsSinceEpoch;
    return WorkspaceState(
      initialized: true,
      onboardingCompleted: true,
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
      nodes: [
        FsNode(
          id: 'folder_1',
          name: 'Tax 2026',
          isFolder: true,
          createdAt: now,
          updatedAt: now,
          childCount: 2,
          sizeBytes: 18400000,
        ),
        FsNode(
          id: 'file_1',
          name: 'Q4_Tax_Summary.pdf',
          isFolder: false,
          mimeType: 'application/pdf',
          sizeBytes: 18400000,
          sourceTitle: 'Saved Messages',
          isOfflinePinned: true,
          createdAt: now,
          updatedAt: now,
        ),
      ],
      totalFiles: 1,
      totalFolders: 1,
      totalBytes: 18400000,
    );
  }
}

class _LargeWorkspaceController extends WorkspaceController {
  @override
  WorkspaceState build() {
    final now = DateTime.now().millisecondsSinceEpoch;
    final nodes = List<FsNode>.generate(
      1000,
      (i) => FsNode(
        id: 'file_$i',
        name: 'Item_$i.bin',
        isFolder: false,
        mimeType: 'application/octet-stream',
        sizeBytes: 1024,
        createdAt: now,
        updatedAt: now,
      ),
    );
    return WorkspaceState(
      initialized: true,
      onboardingCompleted: true,
      nodes: nodes,
      totalFiles: 1000,
      totalBytes: 1000 * 1024,
    );
  }

  @override
  void toggleViewMode(bool grid) {
    state = state.copyWith(isGridView: grid);
  }
}

class _DownloadProgressWorkspaceController extends WorkspaceController {
  _DownloadProgressWorkspaceController(this.node);

  final FsNode node;

  @override
  WorkspaceState build() => WorkspaceState(
        initialized: true,
        onboardingCompleted: true,
        nodes: [node],
      );

  void simulateDownloadProgress(int downloadedBytes) {
    state = state.copyWith(
      transfers: [
        TransferTask(
          id: 'dl_${node.id}_1',
          fileName: node.name,
          direction: TransferDirection.download,
          totalBytes: node.sizeBytes,
          transferredBytes: downloadedBytes,
          speedBytesPerSec: 2.5 * 1024 * 1024,
          state: TransferState.running,
        ),
      ],
    );
  }
}

class _StubSettingsController extends SettingsController {
  @override
  AppSettingsState build() => const AppSettingsState();
}

class _OnboardingWorkspaceController extends WorkspaceController {
  List<SourceChannel>? completedChannels;
  bool? completedCloudSync;

  late final List<SourceChannel> _channels = List.generate(
    30,
    (i) => SourceChannel(
      chatId: 1000 + i,
      accessHash: 0,
      title: i == 0 ? 'Saved Messages' : 'Channel $i',
      sourceType: i == 0
          ? SourceType.savedMessages
          : (i % 3 == 0 ? SourceType.channel : SourceType.supergroup),
      canPost: i < 10,
      canDelete: i < 10,
    ),
  );

  @override
  WorkspaceState build() => const WorkspaceState(
        initialized: true,
        onboardingCompleted: false,
      );

  @override
  Future<List<SourceChannel>> fetchAvailableChannels() async => _channels;

  @override
  Future<void> completeChannelOnboarding({
    required List<SourceChannel> selectedChannels,
    required bool enableCloudSync,
  }) async {
    completedChannels = List<SourceChannel>.from(selectedChannels);
    completedCloudSync = enableCloudSync;
  }
}

void main() {
  testWidgets('TGramDriveApp renders LoginScreen when unauthenticated',
      (tester) async {
    final stubAuth = _StubAuthController();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStoreProvider.overrideWithValue(SecureStore(MemorySecretStore())),
          authProvider.overrideWith(() => stubAuth),
          settingsProvider.overrideWith(_StubSettingsController.new),
        ],
        child: const TGramDriveApp(),
      ),
    );
    await tester.pump();
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.text('Sign in with Telegram'), findsOneWidget);
    expect(find.text('Send Login Code'), findsOneWidget);

    // Open searchable country picker and choose India (+91)
    await tester.tap(find.byKey(const ValueKey('country_picker_button')));
    await tester.pumpAndSettle();
    expect(find.text('Select Country'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(
          TextField, 'Search country name or code (e.g. India, +91)'),
      'India',
    );
    await tester.pumpAndSettle();
    expect(find.text('India'), findsWidgets);
    expect(find.text('+91'), findsWidgets);

    await tester.tap(find.widgetWithText(ListTile, 'India'));
    await tester.pumpAndSettle();
    expect(find.textContaining('India'), findsOneWidget);

    await tester.enterText(
      find.widgetWithText(TextField, '(555) 234-8910'),
      '98765 43210',
    );
    await tester.tap(find.text('Send Login Code'));
    await tester.pump();
    expect(stubAuth.lastSubmittedPhone, '+919876543210');
  });

  testWidgets('WorkspaceScreen renders desktop and mobile folders and files',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStoreProvider.overrideWithValue(SecureStore(MemorySecretStore())),
          authProvider.overrideWith(_StubReadyAuthController.new),
          workspaceProvider.overrideWith(_StubWorkspaceController.new),
          settingsProvider.overrideWith(_StubSettingsController.new),
        ],
        child: const TGramDriveApp(),
      ),
    );
    await tester.pump();
    expect(find.byType(WorkspaceScreen), findsOneWidget);
    expect(find.text('Tax 2026'), findsOneWidget);
    expect(find.text('Q4_Tax_Summary.pdf'), findsOneWidget);
    expect(find.textContaining('TRANSFERS'), findsNothing);

    // Also verify mobile layout without overflow
    tester.view.physicalSize = const Size(390, 844);
    await tester.pump();
    expect(find.byType(WorkspaceScreen), findsOneWidget);
    expect(find.text('Tax 2026'), findsOneWidget);
    expect(find.text('Q4_Tax_Summary.pdf'), findsOneWidget);
    expect(find.textContaining('TRANSFERS'), findsNothing);
  });

  testWidgets('WorkspaceScreen virtualizes 1,000 files in list and grid views',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final largeCtrl = _LargeWorkspaceController();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStoreProvider.overrideWithValue(SecureStore(MemorySecretStore())),
          authProvider.overrideWith(_StubReadyAuthController.new),
          workspaceProvider.overrideWith(() => largeCtrl),
          settingsProvider.overrideWith(_StubSettingsController.new),
        ],
        child: const TGramDriveApp(),
      ),
    );
    await tester.pump();

    // List view is lazily virtualized: first item built, far offscreen item not built.
    expect(find.text('Item_0.bin'), findsOneWidget);
    expect(find.text('Item_999.bin'), findsNothing);

    // Switch to Grid view: also lazily virtualized.
    largeCtrl.toggleViewMode(true);
    await tester.pump();
    expect(find.text('Item_0.bin'), findsOneWidget);
    expect(find.text('Item_999.bin'), findsNothing);
  });

  testWidgets('ActiveTransferBar & PreviewScreen display live download progress',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final now = DateTime.now().millisecondsSinceEpoch;
    final sampleNode = FsNode(
      id: 'dl_node_1',
      name: 'Movie_Clip.bin',
      isFolder: false,
      mimeType: 'application/octet-stream',
      sizeBytes: 10 * 1024 * 1024,
      createdAt: now,
      updatedAt: now,
    );

    final dlCtrl = _DownloadProgressWorkspaceController(sampleNode);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStoreProvider.overrideWithValue(SecureStore(MemorySecretStore())),
          authProvider.overrideWith(_StubReadyAuthController.new),
          workspaceProvider.overrideWith(() => dlCtrl),
          settingsProvider.overrideWith(_StubSettingsController.new),
        ],
        child: MaterialApp(
          theme: TGramTheme.dark(),
          home: PreviewScreen(
            siblings: [sampleNode],
            initialIndex: 0,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Download'), findsOneWidget);
    dlCtrl.simulateDownloadProgress(4500 * 1024);
    await tester.pump();

    expect(find.byType(ActiveTransferBar), findsOneWidget);
    expect(find.text('Downloading Movie_Clip.bin'), findsOneWidget);
    expect(find.text('44%'), findsAtLeastNWidgets(1));
  });

  testWidgets('SyncPermissionCard exposes explicit Allow and Local-Only choices',
      (tester) async {
    var allowed = false;
    var localOnly = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: TGramTheme.dark(),
        home: Scaffold(
          body: SyncPermissionCard(
            onAllowCloudSync: () => allowed = true,
            onLocalOnly: () => localOnly = true,
          ),
        ),
      ),
    );

    expect(find.text('Sync folder tree via Saved Messages?'), findsOneWidget);
    expect(find.text('tgramdrive_index.v1.db.gz'), findsOneWidget);

    await tester.tap(find.text('Allow & Enable Cloud Sync'));
    expect(allowed, isTrue);

    await tester.tap(find.text('Use Local Cache Only'));
    expect(localOnly, isTrue);
  });

  testWidgets('StatusBanner renders Missing Saved Messages Index fallback CTA',
      (tester) async {
    var restored = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: TGramTheme.dark(),
        home: Scaffold(
          body: StatusBanner(
            syncStatus: const SyncStatus(mode: SyncMode.missingRemoteIndex),
            indexerProgress: const IndexerProgress(),
            usingDemoGateway: false,
            onRestoreSync: () => restored = true,
            onDismissSyncBanner: () {},
          ),
        ),
      ),
    );

    expect(find.textContaining('Working from local cache'), findsOneWidget);
    await tester.tap(find.text('Restore Sync File'));
    expect(restored, isTrue);
  });

  testWidgets(
      'ChannelSelectionScreen exposes Select all, Deselect all, and sticky finish actions without scrolling',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final onboardingCtrl = _OnboardingWorkspaceController();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStoreProvider.overrideWithValue(SecureStore(MemorySecretStore())),
          authProvider.overrideWith(_StubReadyAuthController.new),
          workspaceProvider.overrideWith(() => onboardingCtrl),
          settingsProvider.overrideWith(_StubSettingsController.new),
        ],
        child: const TGramDriveApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ChannelSelectionScreen), findsOneWidget);
    // Writable defaults (10 of 30) are selected initially, and sticky CTA is immediately visible
    expect(find.text('Selected (10)'), findsOneWidget);
    expect(find.text('Allow & Enable Cloud Sync'), findsOneWidget);

    // Deselect all -> 0 selected
    await tester.tap(find.text('Deselect all'));
    await tester.pumpAndSettle();
    expect(find.text('Selected (0)'), findsOneWidget);

    // Select all -> 30 selected
    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();
    expect(find.text('Selected (30)'), findsOneWidget);

    // Filter to Writable
    await tester.tap(find.text('Writable (10)'));
    await tester.pumpAndSettle();
    expect(find.text('Channel 1'), findsAtLeastNWidgets(1));
    expect(find.text('Channel 15'), findsNothing);

    // Switch to mobile viewport: sticky Continue button stays visible at bottom without scrolling
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(find.text('Continue (30)'), findsOneWidget);

    await tester.tap(find.text('Continue (30)'));
    await tester.pumpAndSettle();
    expect(find.text('Allow & Enable Cloud Sync'), findsOneWidget);

    await tester.tap(find.text('Allow & Enable Cloud Sync'));
    await tester.pumpAndSettle();

    expect(onboardingCtrl.completedChannels?.length, 30);
    expect(onboardingCtrl.completedCloudSync, isTrue);
  });

  testWidgets(
      'WorkspaceScreen opens preview on file tap, triggers bulk selection on long-press, and supports multi-select',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final stubWs = _StubWorkspaceController();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStoreProvider.overrideWithValue(SecureStore(MemorySecretStore())),
          authProvider.overrideWith(_StubReadyAuthController.new),
          workspaceProvider.overrideWith(() => stubWs),
          settingsProvider.overrideWith(_StubSettingsController.new),
        ],
        child: const TGramDriveApp(),
      ),
    );
    await tester.pumpAndSettle();

    // Tapping a file opens PreviewScreen directly
    await tester.ensureVisible(find.text('Q4_Tax_Summary.pdf'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Q4_Tax_Summary.pdf'));
    await tester.pumpAndSettle();
    expect(find.byType(PreviewScreen), findsOneWidget);

    // Pop back to WorkspaceScreen
    await tester.tap(find.byIcon(Icons.arrow_back_rounded));
    await tester.pumpAndSettle();
    expect(find.byType(PreviewScreen), findsNothing);

    // Holding (long-press) a file triggers bulk selection view
    await tester.ensureVisible(find.text('Q4_Tax_Summary.pdf'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Q4_Tax_Summary.pdf'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    expect(find.text('Move'), findsOneWidget);
    expect(find.text('Trash'), findsOneWidget);

    // Tapping a folder while in selection mode selects it instead of opening it
    await tester.ensureVisible(find.text('Tax 2026'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tax 2026'));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);

    await tester.tap(find.text('None'));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsNothing);

    // Tap Multi-select checklist button -> starts with 0 selected, Move/Trash hidden
    await tester.ensureVisible(find.byIcon(Icons.checklist_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.checklist_rounded));
    await tester.pumpAndSettle();
    expect(find.text('0 selected'), findsOneWidget);
    expect(find.text('Move'), findsNothing);
    expect(find.text('Trash'), findsNothing);
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();

    // Switch to Grid view and verify long-press bulk selection works there too
    await tester.tap(find.byIcon(Icons.grid_view_rounded));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Q4_Tax_Summary.pdf'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Q4_Tax_Summary.pdf'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);

    // Range selection via selectRangeTo selects contiguous items cleanly
    stubWs.selectRangeTo('folder_1');
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);

    await tester.tap(find.text('None'));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsNothing);

    // Long-press on folder enters selection mode cleanly without navigating into it
    await tester.ensureVisible(find.text('Tax 2026'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Tax 2026'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'PreviewScreen shows left/right navigation arrows only in desktop view',
      (tester) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final siblings = [
      FsNode(
        id: 'f1',
        name: 'First.txt',
        isFolder: false,
        mimeType: 'text/plain',
        sizeBytes: 120,
        createdAt: now,
        updatedAt: now,
      ),
      FsNode(
        id: 'f2',
        name: 'Second.txt',
        isFolder: false,
        mimeType: 'text/plain',
        sizeBytes: 240,
        createdAt: now,
        updatedAt: now,
      ),
      FsNode(
        id: 'f3',
        name: 'Third.txt',
        isFolder: false,
        mimeType: 'text/plain',
        sizeBytes: 360,
        createdAt: now,
        updatedAt: now,
      ),
    ];

    // Desktop view -> left/right arrows visible (when index = 1, both prev and next shown)
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStoreProvider.overrideWithValue(SecureStore(MemorySecretStore())),
          authProvider.overrideWith(_StubReadyAuthController.new),
          workspaceProvider.overrideWith(_StubWorkspaceController.new),
          settingsProvider.overrideWith(_StubSettingsController.new),
        ],
        child: MaterialApp(
          theme: TGramTheme.dark(),
          home: PreviewScreen(siblings: siblings, initialIndex: 1),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.chevron_left_rounded), findsAtLeastNWidgets(1));
    expect(find.byIcon(Icons.chevron_right_rounded), findsAtLeastNWidgets(1));

    // Mobile view -> no left/right arrow buttons in preview
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.chevron_left_rounded), findsNothing);
    expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);
    expect(find.text('Swipe for next file'), findsOneWidget);
  });

  testWidgets(
      'WorkspaceScreen switches between Media, Files, and Search views and opens Speed-Dial',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStoreProvider.overrideWithValue(SecureStore(MemorySecretStore())),
          authProvider.overrideWith(_StubReadyAuthController.new),
          workspaceProvider.overrideWith(_StubWorkspaceController.new),
          settingsProvider.overrideWith(_StubSettingsController.new),
        ],
        child: const TGramDriveApp(),
      ),
    );
    await tester.pumpAndSettle();

    // Switch to Media tab
    await tester.tap(find.byKey(const ValueKey('nav_pill_media')));
    await tester.pumpAndSettle();
    expect(find.text('No photos or videos yet'), findsOneWidget);

    // Switch to Search tab
    await tester.tap(find.byKey(const ValueKey('nav_pill_search')));
    await tester.pumpAndSettle();
    expect(find.text('Results'), findsOneWidget);

    // Open Add Speed-Dial Stack
    await tester.tap(find.byKey(const ValueKey('add_fab_button')));
    await tester.pumpAndSettle();
    expect(find.text('Create folder'), findsOneWidget);
    expect(find.text('Take photo or video'), findsOneWidget);
    expect(find.text('Upload file'), findsOneWidget);
  });

  testWidgets(
      'PreviewScreen displays Telegram sender name, handle, and source chat',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final now = DateTime.now().millisecondsSinceEpoch;
    final node = FsNode(
      id: 'sender_file_1',
      name: 'QuarterlyDeck.txt',
      isFolder: false,
      mimeType: 'text/plain',
      sizeBytes: 512,
      sourceTitle: 'Design Squad',
      backingMessage: const BackingMessage(
        nodeId: 'sender_file_1',
        chatId: -10012345,
        messageId: 42,
      ),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          workspaceProvider.overrideWith(_SenderStubWorkspaceController.new),
        ],
        child: MaterialApp(
          theme: TGramTheme.dark(),
          home: PreviewScreen(siblings: [node], initialIndex: 0),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Alex Mercer'), findsOneWidget);
    expect(find.text('@alexm'), findsOneWidget);
    expect(find.textContaining('Design Squad'), findsOneWidget);
    expect(find.text('AM'), findsOneWidget);
  });

  testWidgets(
      'PreviewScreen renders images without border radius and toggles chrome on tap',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final now = DateTime.now().millisecondsSinceEpoch;
    final imgNode = FsNode(
      id: 'img_toggle_1',
      name: 'Cat.jpg',
      isFolder: false,
      mimeType: 'image/jpeg',
      sizeBytes: 2 * 1024 * 1024,
      sourceTitle: 'Saved Messages',
      backingMessage: const BackingMessage(
        nodeId: 'img_toggle_1',
        chatId: 777001,
        messageId: 7,
      ),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          workspaceProvider.overrideWith(_SenderStubWorkspaceController.new),
        ],
        child: MaterialApp(
          theme: TGramTheme.dark(),
          home: PreviewScreen(siblings: [imgNode], initialIndex: 0),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Image must NOT have ClipRRect border radius or Load Original button
    final imageFinder = find.byType(Image);
    expect(imageFinder, findsOneWidget);
    expect(
      find.ancestor(of: imageFinder, matching: find.byType(ClipRRect)),
      findsNothing,
    );
    expect(find.textContaining('Load Original'), findsNothing);

    // Controls visible initially
    expect(find.text('Cat.jpg'), findsOneWidget);
    expect(find.text('Alex Mercer'), findsOneWidget);

    // Tap image -> hides all controls cleanly
    final tapTarget = find.byKey(const ValueKey('preview_image_tap_target'));
    await tester.tap(tapTarget);
    await tester.pumpAndSettle();
    expect(find.text('Cat.jpg'), findsNothing);
    expect(find.text('Alex Mercer'), findsNothing);
    expect(imageFinder, findsOneWidget);

    // Tap image again -> restores all controls
    await tester.tap(tapTarget);
    await tester.pumpAndSettle();
    expect(find.text('Cat.jpg'), findsOneWidget);
    expect(find.text('Alex Mercer'), findsOneWidget);
  });

  testWidgets(
      'PreviewScreen shows thumbnail first and swaps to background-loaded original without Load Original button',
      (tester) async {
    final completer = Completer<Uint8List>();
    _ProgressiveStubWorkspaceController.pendingOriginal = completer;
    addTearDown(() => _ProgressiveStubWorkspaceController.pendingOriginal = null);

    final now = DateTime.now().millisecondsSinceEpoch;
    final imgNode = FsNode(
      id: 'prog_img_1',
      name: 'Sunset.jpg',
      isFolder: false,
      mimeType: 'image/jpeg',
      sizeBytes: 6 * 1024 * 1024,
      sourceTitle: 'Saved Messages',
      backingMessage: const BackingMessage(
        nodeId: 'prog_img_1',
        chatId: 777001,
        messageId: 99,
      ),
      createdAt: now,
      updatedAt: now,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          workspaceProvider.overrideWith(_ProgressiveStubWorkspaceController.new),
        ],
        child: MaterialApp(
          theme: TGramTheme.dark(),
          home: PreviewScreen(siblings: [imgNode], initialIndex: 0),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    // Thumbnail rendered immediately while original is still loading
    final thumbImg = tester.widget<Image>(find.byType(Image));
    expect(thumbImg.image, isA<MemoryImage>());
    expect(find.textContaining('Load Original'), findsNothing);

    // Complete background original download -> swaps automatically to original
    final originalBytes = Uint8List.fromList([
      ..._SenderStubWorkspaceController._png1x1,
      0x00,
    ]);
    completer.complete(originalBytes);
    await tester.pumpAndSettle();

    final fullImg = tester.widget<Image>(find.byType(Image));
    expect(fullImg.image, isA<ResizeImage>());
    final resized = fullImg.image as ResizeImage;
    expect((resized.imageProvider as MemoryImage).bytes, equals(originalBytes));
    expect(find.textContaining('Load Original'), findsNothing);
  });

  testWidgets(
      'ChannelSelectionScreen displays Users and Bots alongside Channels & Groups',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStoreProvider
              .overrideWithValue(SecureStore(MemorySecretStore())),
          authProvider.overrideWith(_StubReadyAuthController.new),
          workspaceProvider.overrideWith(_MixedSourcesWorkspaceController.new),
          settingsProvider.overrideWith(_StubSettingsController.new),
        ],
        child: const MaterialApp(
          home: ChannelSelectionScreen(isSettingsEdit: true),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Jordan Lee'), findsOneWidget);
    expect(find.text('FileConverterBot'), findsOneWidget);
    expect(find.text('User'), findsOneWidget);
    expect(find.text('Bot'), findsOneWidget);
  });

  testWidgets(
      'Search field supports typing, Backspace deletion, and Space without shortcut interception',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStoreProvider
              .overrideWithValue(SecureStore(MemorySecretStore())),
          authProvider.overrideWith(_StubReadyAuthController.new),
          workspaceProvider.overrideWith(_StubWorkspaceController.new),
          settingsProvider.overrideWith(_StubSettingsController.new),
        ],
        child: const TGramDriveApp(),
      ),
    );
    await tester.pumpAndSettle();

    final searchField = find.byType(TextField);
    expect(searchField, findsOneWidget);
    await tester.tap(searchField);
    await tester.pumpAndSettle();

    await tester.enterText(searchField, 'report');
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(searchField).controller?.text, 'report');

    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(searchField).controller?.text, 'repor');

    await tester.enterText(searchField, 'repor test');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(searchField).controller?.text, 'repor tes');
  });

  test('SettingsScreen.formatSyncSubtitle shows pending count when dirty and hides rev after sync', () {
    final dirtyText = SettingsScreen.formatSyncSubtitle(const SyncStatus(
      mode: SyncMode.cloudSynced,
      enabled: true,
      revision: 42,
      pendingChanges: 3,
      dirty: true,
      lastSyncedAt: 1700000000000,
    ));
    expect(dirtyText, contains('Pending sync (3 changes)'));
    expect(dirtyText, isNot(contains('rev 42')));

    final singleDirtyText = SettingsScreen.formatSyncSubtitle(const SyncStatus(
      mode: SyncMode.cloudSynced,
      enabled: true,
      revision: 43,
      pendingChanges: 1,
      dirty: true,
    ));
    expect(singleDirtyText, 'Pending sync (1 change)');

    final syncingText = SettingsScreen.formatSyncSubtitle(const SyncStatus(
      mode: SyncMode.syncing,
      enabled: true,
      revision: 43,
      pendingChanges: 2,
      dirty: true,
    ));
    expect(syncingText, 'Syncing 2 changes to Saved Messages...');

    final syncedText = SettingsScreen.formatSyncSubtitle(const SyncStatus(
      mode: SyncMode.cloudSynced,
      enabled: true,
      revision: 43,
      pendingChanges: 0,
      dirty: false,
      lastSyncedAt: 1700000000000,
    ));
    expect(syncedText, startsWith('Synced at '));
    expect(syncedText, isNot(contains('rev ')));
    expect(syncedText, isNot(contains('change')));

    final localOnlyText = SettingsScreen.formatSyncSubtitle(const SyncStatus(
      mode: SyncMode.localOnly,
      enabled: false,
      revision: 43,
    ));
    expect(localOnlyText, 'Local only');
  });

  testWidgets(
      'NameConflictDialog handles multiple folder & file conflicts and validates duplicates',
      (tester) async {
    Map<String, String>? resolved;

    await tester.pumpWidget(
      MaterialApp(
        theme: TGramTheme.dark(),
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: ElevatedButton(
                onPressed: () async {
                  resolved = await showDialog<Map<String, String>>(
                    context: ctx,
                    builder: (_) => const NameConflictDialog(
                      conflicts: [
                        NameConflictEntry(
                          id: 'c1',
                          originalName: 'Invoices',
                          suggestedName: 'Invoices (Conflict Copy)',
                          isFolder: true,
                          locationLabel: 'My Folders',
                          existingSiblingNames: {'Invoices'},
                        ),
                        NameConflictEntry(
                          id: 'c2',
                          originalName: 'Report.pdf',
                          suggestedName: 'Report (2).pdf',
                          isFolder: false,
                          locationLabel: 'My Folders',
                          existingSiblingNames: {'Report.pdf'},
                        ),
                      ],
                    ),
                  );
                },
                child: const Text('Open Conflicts'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Conflicts'));
    await tester.pumpAndSettle();

    expect(find.text('2 Name Conflicts'), findsOneWidget);
    expect(find.text('Invoices'), findsOneWidget);
    expect(find.text('Report.pdf'), findsOneWidget);

    // Entering an existing sibling name shows inline validation error & disables Apply
    await tester.enterText(
      find.byKey(const ValueKey('conflict_name_field_c1')),
      'Invoices',
    );
    await tester.pumpAndSettle();
    expect(
      find.text('"Invoices" already exists in My Folders.'),
      findsOneWidget,
    );
    final applyBtnDisabled = tester.widget<FilledButton>(
      find.byKey(const ValueKey('conflict_apply_button')),
    );
    expect(applyBtnDisabled.onPressed, isNull);

    // Choose unique custom names for both conflicts
    await tester.enterText(
      find.byKey(const ValueKey('conflict_name_field_c1')),
      'Invoices_DeviceB',
    );
    await tester.enterText(
      find.byKey(const ValueKey('conflict_name_field_c2')),
      'Report_Final.pdf',
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('conflict_apply_button')));
    await tester.pumpAndSettle();

    expect(resolved, equals({
      'c1': 'Invoices_DeviceB',
      'c2': 'Report_Final.pdf',
    }));
  });

  testWidgets(
      'Mobile scroll floats left menu and right profile buttons with transparent top bar',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final largeCtrl = _LargeWorkspaceController();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStoreProvider
              .overrideWithValue(SecureStore(MemorySecretStore())),
          authProvider.overrideWith(_StubReadyAuthController.new),
          workspaceProvider.overrideWith(() => largeCtrl),
          settingsProvider.overrideWith(_StubSettingsController.new),
        ],
        child: const TGramDriveApp(),
      ),
    );
    await tester.pumpAndSettle();

    // Scroll down to trigger floating top buttons
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -350));
    await tester.pumpAndSettle();

    // Both left menu button and right profile button are still visible and unobstructed
    expect(find.byIcon(Icons.menu_rounded), findsOneWidget);
    expect(find.byKey(const ValueKey('top_bar_account_button')), findsOneWidget);

    // Top bar background fades out and stops intercepting touches when scrolled
    final topBarIgnore = tester.widget<IgnorePointer>(
      find.ancestor(
        of: find.text('TGramDrive'),
        matching: find.byType(IgnorePointer),
      ).first,
    );
    expect(topBarIgnore.ignoring, isTrue);

    // Tapping an item scrolled into the transparent area between the floating buttons must hit the item!
    var tappedItemInTopArea = false;
    for (var i = 0; i < 20; i++) {
      final itemFinder = find.text('Item_$i.bin');
      if (itemFinder.evaluate().isEmpty) continue;
      final rect = tester.getRect(itemFinder);
      if (rect.top >= 0 && rect.bottom <= 60) {
        await tester.tapAt(Offset(195, rect.center.dy));
        await tester.pumpAndSettle();
        tappedItemInTopArea = true;
        break;
      }
    }
    expect(tappedItemInTopArea, isTrue);
    expect(find.byType(PreviewScreen), findsOneWidget);
  });

  testWidgets(
      'ChannelSelectionScreen settings mode allows unmounting sources down to 0',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final editCtrl = _SettingsEditWorkspaceController();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStoreProvider
              .overrideWithValue(SecureStore(MemorySecretStore())),
          authProvider.overrideWith(_StubReadyAuthController.new),
          workspaceProvider.overrideWith(() => editCtrl),
          settingsProvider.overrideWith(_StubSettingsController.new),
        ],
        child: const MaterialApp(
          home: ChannelSelectionScreen(isSettingsEdit: true),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Mount 1 sources'), findsOneWidget);
    await tester.tap(find.text('Deselect all'));
    await tester.pumpAndSettle();

    expect(find.text('Unmount all sources'), findsOneWidget);
    await tester.tap(find.text('Unmount all sources'));
    await tester.pumpAndSettle();

    expect(editCtrl.updatedChannels, isEmpty);
  });

  testWidgets(
      'Profile picture renders in top bar, AccountMenuSheet, and SettingsScreen when available',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          secureStoreProvider
              .overrideWithValue(SecureStore(MemorySecretStore())),
          authProvider.overrideWith(_PhotoReadyAuthController.new),
          workspaceProvider.overrideWith(_StubWorkspaceController.new),
          settingsProvider.overrideWith(_StubSettingsController.new),
        ],
        child: const TGramDriveApp(),
      ),
    );
    await tester.pumpAndSettle();

    // Top bar profile button renders MemoryImage instead of initials
    final topBarBtn = find.byKey(const ValueKey('top_bar_account_button'));
    expect(topBarBtn, findsOneWidget);
    expect(
      find.descendant(of: topBarBtn, matching: find.byType(Image)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: topBarBtn, matching: find.text('AR')),
      findsNothing,
    );

    // Open AccountMenuSheet -> profile picture rendered
    await tester.tap(topBarBtn);
    await tester.pumpAndSettle();
    expect(find.text('Alex Rivera'), findsOneWidget);
    expect(find.byType(Image), findsAtLeastNWidgets(2));

    // Open SettingsScreen -> profile picture rendered
    await tester.tap(find.text('Settings & Storage Cache'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(SettingsScreen),
        matching: find.byType(Image),
      ),
      findsOneWidget,
    );
  });
}

class _PhotoReadyAuthController extends AuthController {
  @override
  AuthState build() => AuthState(
        step: AuthStep.ready,
        user: const TelegramUser(id: 777001, firstName: 'Alex', lastName: 'Rivera'),
        profilePhotoBytes: _SenderStubWorkspaceController._png1x1,
        usingDemoGateway: true,
      );
}

class _SettingsEditWorkspaceController extends _OnboardingWorkspaceController {
  List<SourceChannel>? updatedChannels;

  @override
  WorkspaceState build() => const WorkspaceState(
        initialized: true,
        onboardingCompleted: true,
        mountedSources: [
          SourceChannel(
            chatId: 1000,
            accessHash: 0,
            title: 'Saved Messages',
            sourceType: SourceType.savedMessages,
            canPost: true,
            canDelete: true,
          ),
        ],
      );

  @override
  Future<void> updateMountedChannels(List<SourceChannel> selectedChannels) async {
    updatedChannels = List<SourceChannel>.from(selectedChannels);
  }
}

class _MixedSourcesWorkspaceController extends _OnboardingWorkspaceController {
  @override
  Future<List<SourceChannel>> fetchAvailableChannels() async => const [
        SourceChannel(
          chatId: 777001,
          accessHash: 0,
          title: 'Saved Messages',
          sourceType: SourceType.savedMessages,
          canPost: true,
          canDelete: true,
        ),
        SourceChannel(
          chatId: 881002,
          accessHash: 881002,
          title: 'Jordan Lee',
          sourceType: SourceType.privateChat,
          canPost: true,
          canDelete: true,
        ),
        SourceChannel(
          chatId: 991003,
          accessHash: 991003,
          title: 'FileConverterBot',
          sourceType: SourceType.bot,
          canPost: true,
          canDelete: true,
        ),
      ];
}

class _ProgressiveFakeCacheManager implements AppCacheManager {
  _ProgressiveFakeCacheManager(this._completer);
  final Completer<Uint8List> _completer;

  @override
  int maxCacheBytes = 512 * 1024 * 1024;

  @override
  Future<Uint8List?> getCachedBytesIfPresent(FsNode node) async => null;

  @override
  Future<Uint8List> ensureCachedBytes(
    FsNode node, {
    bool pinOffline = false,
    void Function(int downloaded, int total)? onProgress,
  }) =>
      _completer.future;

  @override
  Future<String?> ensureCachedPath(
    FsNode node, {
    bool pinOffline = false,
    void Function(int downloaded, int total)? onProgress,
  }) async =>
      null;

  @override
  Future<void> evictIfNeeded() async {}

  @override
  Future<int> clearUnpinnedCache() async => 0;

  @override
  Future<({int unpinnedBytes, int pinnedBytes})> getCacheUsage() async =>
      (unpinnedBytes: 0, pinnedBytes: 0);
}

class _ProgressiveStubWorkspaceController extends _SenderStubWorkspaceController {
  static Completer<Uint8List>? pendingOriginal;

  @override
  AppCacheManager? get cacheManager => pendingOriginal != null
      ? _ProgressiveFakeCacheManager(pendingOriginal!)
      : null;

  @override
  Future<Uint8List?> loadThumbnailBytes(FsNode node) async =>
      _SenderStubWorkspaceController._png1x1;
}

class _SenderStubWorkspaceController extends _StubWorkspaceController {
  static final _png1x1 = Uint8List.fromList(const [
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // PNG header
    0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, // IHDR
    0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
    0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, // IDAT
    0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
    0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00,
    0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, // IEND
    0x42, 0x60, 0x82,
  ]);

  @override
  Future<TelegramSenderInfo?> loadSenderInfo(FsNode node) async {
    return const TelegramSenderInfo(
      displayName: 'Alex Mercer',
      username: 'alexm',
      chatTitle: 'Design Squad',
    );
  }

  @override
  Future<Uint8List?> loadPreviewBytes(FsNode node) async => _png1x1;
}
