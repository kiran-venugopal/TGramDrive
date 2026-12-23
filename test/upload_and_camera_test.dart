import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:tgramdrive/app/app.dart';
import 'package:tgramdrive/app/router/app_providers.dart';
import 'package:tgramdrive/core/security/secure_store.dart';
import 'package:tgramdrive/data/models/auth_state.dart';
import 'package:tgramdrive/data/models/source_channel.dart';

class _StubReadyAuthController extends AuthController {
  @override
  AuthState build() => const AuthState(
        step: AuthStep.ready,
        user: TelegramUser(id: 777001, firstName: 'Alex', lastName: 'Rivera'),
        usingDemoGateway: true,
      );
}

class _StubSettingsController extends SettingsController {
  @override
  AppSettingsState build() => const AppSettingsState();
}

class _StubUploadWorkspaceController extends WorkspaceController {
  List<UploadSourceItem>? lastUploadedItems;

  @override
  WorkspaceState build() => const WorkspaceState(
        initialized: true,
        onboardingCompleted: true,
        mountedSources: [
          SourceChannel(
            chatId: 777001,
            accessHash: 0,
            title: 'Saved Messages',
            sourceType: SourceType.savedMessages,
            canPost: true,
            canDelete: true,
          ),
        ],
      );

  @override
  Future<void> uploadItems({
    required List<UploadSourceItem> items,
    required int targetChatId,
    String? targetFolderId,
    bool useCurrentFolderIfNull = false,
  }) async {
    lastUploadedItems = items;
  }
}

base class _FakePlatformFile extends PlatformFile {
  _FakePlatformFile({
    required this.name,
    required this.uri,
    required this.bytes,
  });

  @override
  final String name;

  @override
  final Uri uri;

  final Uint8List bytes;

  @override
  XFile get xFile => XFile.fromData(bytes, name: name);

  @override
  int? lengthSync() => bytes.length;

  @override
  Future<int?> length() async => bytes.length;

  @override
  Future<Uint8List> readAsBytes() async => bytes;

  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(bytes);
}

class _FakeFilePickerPlatform extends FilePickerPlatform {
  _FakeFilePickerPlatform({
    this.filesToReturn = const [],
    this.errorToThrow,
  });

  final List<PlatformFile> filesToReturn;
  final Object? errorToThrow;
  FileType? lastType;
  int pickCalls = 0;

  @override
  Future<List<PlatformFile>> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    pickCalls++;
    lastType = type;
    if (errorToThrow != null) throw errorToThrow!;
    return filesToReturn;
  }
}

class _FakeImagePickerPlatform extends ImagePickerPlatform {
  _FakeImagePickerPlatform({
    this.photoToReturn,
    this.videoToReturn,
    this.errorToThrow,
  });

  final XFile? photoToReturn;
  final XFile? videoToReturn;
  final Object? errorToThrow;
  ImageSource? lastImageSource;
  ImageSource? lastVideoSource;
  int imageCalls = 0;
  int videoCalls = 0;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    imageCalls++;
    lastImageSource = source;
    if (errorToThrow != null) throw errorToThrow!;
    return photoToReturn;
  }

  @override
  Future<XFile?> getVideo({
    required ImageSource source,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    Duration? maxDuration,
  }) async {
    videoCalls++;
    lastVideoSource = source;
    if (errorToThrow != null) throw errorToThrow!;
    return videoToReturn;
  }
}

Widget _buildTestApp(_StubUploadWorkspaceController workspace) {
  return ProviderScope(
    overrides: [
      secureStoreProvider.overrideWithValue(SecureStore(MemorySecretStore())),
      authProvider.overrideWith(_StubReadyAuthController.new),
      workspaceProvider.overrideWith(() => workspace),
      settingsProvider.overrideWith(_StubSettingsController.new),
    ],
    child: const TGramDriveApp(),
  );
}

void main() {
  late FilePickerPlatform originalFilePicker;
  late ImagePickerPlatform originalImagePicker;

  setUp(() {
    originalFilePicker = FilePickerPlatform.instance;
    originalImagePicker = ImagePickerPlatform.instance;
  });

  tearDown(() {
    FilePickerPlatform.instance = originalFilePicker;
    ImagePickerPlatform.instance = originalImagePicker;
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Desktop Upload Files opens picker and destination dialog',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;

    final fakeFilePicker = _FakeFilePickerPlatform(
      filesToReturn: [
        _FakePlatformFile(
          name: 'report.pdf',
          uri: Uri.file('/tmp/report.pdf'),
          bytes: Uint8List.fromList([1, 2, 3, 4]),
        ),
      ],
    );
    FilePickerPlatform.instance = fakeFilePicker;

    final workspace = _StubUploadWorkspaceController();
    await tester.pumpWidget(_buildTestApp(workspace));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Upload Files'));
    await tester.pumpAndSettle();

    expect(fakeFilePicker.pickCalls, 1);
    expect(fakeFilePicker.lastType, FileType.any);
    expect(find.text('Upload 1 file'), findsOneWidget);
    expect(find.text('report.pdf'), findsOneWidget);

    await tester.tap(find.text('Upload to Root folder'));
    await tester.pumpAndSettle();

    expect(workspace.lastUploadedItems, hasLength(1));
    expect(workspace.lastUploadedItems!.first.fileName, 'report.pdf');
    expect(workspace.lastUploadedItems!.first.localPath, '/tmp/report.pdf');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
      'Desktop Upload Files shows SnackBar error when FilePicker throws',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;

    FilePickerPlatform.instance = _FakeFilePickerPlatform(
      errorToThrow: PlatformException(
        code: 'ENTITLEMENT_NOT_FOUND',
        message: 'Read-Write entitlement is required.',
      ),
    );

    final workspace = _StubUploadWorkspaceController();
    await tester.pumpWidget(_buildTestApp(workspace));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Upload Files'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Could not open file picker: Read-Write entitlement is required.',
      ),
      findsOneWidget,
    );
    expect(workspace.lastUploadedItems, isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
      'Desktop Upload Files falls back to bytes when PlatformFile has no local path',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;

    final fakeFilePicker = _FakeFilePickerPlatform(
      filesToReturn: [
        _FakePlatformFile(
          name: 'notes.txt',
          uri: Uri.parse('content://com.example/notes.txt'),
          bytes: Uint8List.fromList([10, 20, 30]),
        ),
      ],
    );
    FilePickerPlatform.instance = fakeFilePicker;

    final workspace = _StubUploadWorkspaceController();
    await tester.pumpWidget(_buildTestApp(workspace));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Upload Files'));
    await tester.pumpAndSettle();

    expect(find.text('Upload 1 file'), findsOneWidget);
    await tester.tap(find.text('Upload to Root folder'));
    await tester.pumpAndSettle();

    expect(workspace.lastUploadedItems, hasLength(1));
    expect(workspace.lastUploadedItems!.first.localPath, isNull);
    expect(workspace.lastUploadedItems!.first.bytes, equals([10, 20, 30]));
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
      'Mobile Take photo or video opens camera sheet and captures photo',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;

    final fakeFilePicker = _FakeFilePickerPlatform();
    FilePickerPlatform.instance = fakeFilePicker;

    final fakeImagePicker = _FakeImagePickerPlatform(
      photoToReturn: XFile.fromData(
        Uint8List.fromList([1, 2, 3, 4, 5]),
        name: 'camera_shot.jpg',
        path: '/tmp/camera_shot.jpg',
      ),
    );
    ImagePickerPlatform.instance = fakeImagePicker;

    final workspace = _StubUploadWorkspaceController();
    await tester.pumpWidget(_buildTestApp(workspace));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('add_fab_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take photo or video'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('camera_take_photo_option')), findsOneWidget);
    expect(find.byKey(const ValueKey('camera_record_video_option')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('camera_take_photo_option')));
    await tester.pumpAndSettle();

    expect(fakeImagePicker.imageCalls, 1);
    expect(fakeImagePicker.lastImageSource, ImageSource.camera);
    expect(fakeFilePicker.pickCalls, 0);
    expect(find.text('Upload 1 file'), findsOneWidget);
    expect(find.text('camera_shot.jpg'), findsOneWidget);

    await tester.tap(find.text('Upload to Root folder'));
    await tester.pumpAndSettle();

    expect(workspace.lastUploadedItems, hasLength(1));
    expect(workspace.lastUploadedItems!.first.fileName, 'camera_shot.jpg');
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Mobile Record video captures video from camera', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;

    final fakeImagePicker = _FakeImagePickerPlatform(
      videoToReturn: XFile.fromData(
        Uint8List.fromList([9, 8, 7]),
        name: 'clip.mp4',
        path: '/tmp/clip.mp4',
      ),
    );
    ImagePickerPlatform.instance = fakeImagePicker;

    final workspace = _StubUploadWorkspaceController();
    await tester.pumpWidget(_buildTestApp(workspace));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('add_fab_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take photo or video'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('camera_record_video_option')));
    await tester.pumpAndSettle();

    expect(fakeImagePicker.videoCalls, 1);
    expect(fakeImagePicker.lastVideoSource, ImageSource.camera);
    expect(find.text('clip.mp4'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Mobile camera error shows SnackBar instead of failing silently',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;

    ImagePickerPlatform.instance = _FakeImagePickerPlatform(
      errorToThrow: PlatformException(
        code: 'camera_access_denied',
        message: 'Camera permission denied.',
      ),
    );

    final workspace = _StubUploadWorkspaceController();
    await tester.pumpWidget(_buildTestApp(workspace));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('add_fab_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take photo or video'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('camera_take_photo_option')));
    await tester.pumpAndSettle();

    expect(
      find.text('Could not open camera: Camera permission denied.'),
      findsOneWidget,
    );
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
      'Narrow desktop viewport falls back to media file picker for Take photo or video',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;

    final fakeFilePicker = _FakeFilePickerPlatform();
    FilePickerPlatform.instance = fakeFilePicker;
    final fakeImagePicker = _FakeImagePickerPlatform();
    ImagePickerPlatform.instance = fakeImagePicker;

    final workspace = _StubUploadWorkspaceController();
    await tester.pumpWidget(_buildTestApp(workspace));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('add_fab_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take photo or video'));
    await tester.pumpAndSettle();

    expect(fakeFilePicker.pickCalls, 1);
    expect(fakeFilePicker.lastType, FileType.media);
    expect(fakeImagePicker.imageCalls, 0);
    expect(fakeImagePicker.videoCalls, 0);
    debugDefaultTargetPlatformOverride = null;
  });
}
