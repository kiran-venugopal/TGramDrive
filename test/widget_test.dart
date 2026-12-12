import 'package:flutter/material.dart';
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
import 'package:tgramdrive/data/sync/channel_indexer.dart';
import 'package:tgramdrive/ui/screens/channel_selection_screen.dart';
import 'package:tgramdrive/ui/screens/login_screen.dart';
import 'package:tgramdrive/ui/screens/preview_screen.dart';
import 'package:tgramdrive/ui/screens/workspace_screen.dart';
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

    // Also verify mobile layout without overflow
    tester.view.physicalSize = const Size(390, 844);
    await tester.pump();
    expect(find.byType(WorkspaceScreen), findsOneWidget);
    expect(find.text('Tax 2026'), findsOneWidget);
    expect(find.text('Q4_Tax_Summary.pdf'), findsOneWidget);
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
      'WorkspaceScreen supports multi-select across folders and files in list and grid views',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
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

    // Tap Multi-select checklist button -> starts with 0 selected, Move/Trash hidden
    await tester.ensureVisible(find.byIcon(Icons.checklist_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.checklist_rounded));
    await tester.pumpAndSettle();
    expect(find.text('0 selected'), findsOneWidget);
    expect(find.text('Move'), findsNothing);
    expect(find.text('Trash'), findsNothing);

    // Clear and re-enter via plain single tap on a file on mobile -> 1 selected in multi-select mode
    await tester.tap(find.byIcon(Icons.close_rounded));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Q4_Tax_Summary.pdf'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Q4_Tax_Summary.pdf'));
    await tester.pump(const Duration(milliseconds: 350));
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

    // Switch to Grid view and verify multi-select tap toggles still work
    await tester.tap(find.byIcon(Icons.grid_view_rounded));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Q4_Tax_Summary.pdf'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Q4_Tax_Summary.pdf'));
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);

    // Range selection via selectRangeTo selects contiguous items cleanly
    stubWs.selectRangeTo('file_1');
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsOneWidget);

    await tester.tap(find.text('None'));
    await tester.pumpAndSettle();
    expect(find.text('2 selected'), findsNothing);
    expect(find.text('0 selected'), findsNothing);

    // Long-press on folder enters selection mode cleanly without navigating into it
    await tester.ensureVisible(find.text('Tax 2026'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('Tax 2026'));
    await tester.pumpAndSettle();
    expect(find.text('1 selected'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
