import 'dart:async';
import 'dart:io';

// ignore: depend_on_referenced_packages
import 'package:camera_platform_interface/camera_platform_interface.dart';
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
import 'package:tgramdrive/data/models/fs_node.dart';
import 'package:tgramdrive/data/models/source_channel.dart';
import 'package:tgramdrive/data/models/transfer_task.dart';
import 'package:tgramdrive/data/tdlib/demo_telegram_gateway.dart';
import 'package:tgramdrive/data/tdlib/telegram_gateway.dart';
import 'package:tgramdrive/ui/widgets/camera_capture_dialog.dart';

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
    this.reportedLength,
  });

  @override
  final String name;

  @override
  final Uri uri;

  final Uint8List bytes;
  final int? reportedLength;

  @override
  XFile get xFile => XFile.fromData(bytes, name: name);

  @override
  int? lengthSync() => reportedLength ?? bytes.length;

  @override
  Future<int?> length() async => reportedLength ?? bytes.length;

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

class _FakeCameraPlatform extends CameraPlatform {
  _FakeCameraPlatform({
    this.cameras = const [],
    this.photoToReturn,
    this.videoToReturn,
  });

  final List<CameraDescription> cameras;
  final XFile? photoToReturn;
  final XFile? videoToReturn;

  final _initControllers = <int, StreamController<CameraInitializedEvent>>{};
  final _errorControllers = <int, StreamController<CameraErrorEvent>>{};
  final _closingControllers = <int, StreamController<CameraClosingEvent>>{};
  int _nextId = 1;
  int takePictureCalls = 0;
  int startRecordingCalls = 0;
  int stopRecordingCalls = 0;
  int disposeCalls = 0;

  @override
  Future<List<CameraDescription>> availableCameras() async => cameras;

  @override
  Future<int> createCameraWithSettings(
    CameraDescription cameraDescription,
    MediaSettings? mediaSettings,
  ) async {
    final id = _nextId++;
    _initControllers[id] =
        StreamController<CameraInitializedEvent>.broadcast();
    _errorControllers[id] = StreamController<CameraErrorEvent>.broadcast();
    _closingControllers[id] = StreamController<CameraClosingEvent>.broadcast();
    return id;
  }

  @override
  Future<void> initializeCamera(
    int cameraId, {
    ImageFormatGroup imageFormatGroup = ImageFormatGroup.unknown,
  }) async {
    scheduleMicrotask(() {
      _initControllers[cameraId]?.add(
        CameraInitializedEvent(
          cameraId,
          1280,
          720,
          ExposureMode.auto,
          false,
          FocusMode.auto,
          false,
        ),
      );
    });
  }

  @override
  Stream<CameraInitializedEvent> onCameraInitialized(int cameraId) =>
      _initControllers[cameraId]!.stream;

  @override
  Stream<CameraErrorEvent> onCameraError(int cameraId) =>
      _errorControllers[cameraId]!.stream;

  @override
  Stream<CameraClosingEvent> onCameraClosing(int cameraId) =>
      _closingControllers[cameraId]!.stream;

  @override
  Stream<DeviceOrientationChangedEvent> onDeviceOrientationChanged() =>
      const Stream.empty();

  @override
  Widget buildPreview(int cameraId) =>
      Container(key: ValueKey('fake_camera_preview_$cameraId'));

  @override
  Future<XFile> takePicture(int cameraId) async {
    takePictureCalls++;
    return photoToReturn!;
  }

  @override
  Future<void> startVideoCapturing(VideoCaptureOptions options) async {
    startRecordingCalls++;
  }

  @override
  Future<XFile> stopVideoRecording(int cameraId) async {
    stopRecordingCalls++;
    return videoToReturn!;
  }

  @override
  Future<void> dispose(int cameraId) async {
    disposeCalls++;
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
  late CameraPlatform originalCamera;

  setUp(() {
    originalFilePicker = FilePickerPlatform.instance;
    originalImagePicker = ImagePickerPlatform.instance;
    originalCamera = CameraPlatform.instance;
  });

  tearDown(() {
    FilePickerPlatform.instance = originalFilePicker;
    ImagePickerPlatform.instance = originalImagePicker;
    CameraPlatform.instance = originalCamera;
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
      'Desktop Camera button opens CameraCaptureDialog and captures photo',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;

    final fakeCamera = _FakeCameraPlatform(
      cameras: const [
        CameraDescription(
          name: 'FaceTime HD Camera',
          lensDirection: CameraLensDirection.front,
          sensorOrientation: 0,
        ),
      ],
      photoToReturn: XFile.fromData(
        Uint8List.fromList([5, 6, 7, 8]),
        name: 'desktop_photo.jpg',
        path: '/tmp/desktop_photo.jpg',
      ),
    );
    CameraPlatform.instance = fakeCamera;

    final workspace = _StubUploadWorkspaceController();
    await tester.pumpWidget(_buildTestApp(workspace));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('desktop_camera_button_files')));
    await tester.pumpAndSettle();

    expect(find.byType(CameraCaptureDialog), findsOneWidget);
    expect(find.text('Take Photo'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('camera_capture_action_button')));
    await tester.pumpAndSettle();

    expect(fakeCamera.takePictureCalls, 1);
    expect(find.text('Upload 1 file'), findsOneWidget);
    expect(find.text('desktop_photo.jpg'), findsOneWidget);

    await tester.tap(find.text('Upload to Root folder'));
    await tester.pumpAndSettle();

    expect(workspace.lastUploadedItems, hasLength(1));
    expect(workspace.lastUploadedItems!.first.fileName, 'desktop_photo.jpg');
    expect(fakeCamera.disposeCalls, 1);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('Desktop CameraCaptureDialog records video and uploads it',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;

    final fakeCamera = _FakeCameraPlatform(
      cameras: const [
        CameraDescription(
          name: 'Integrated Webcam',
          lensDirection: CameraLensDirection.front,
          sensorOrientation: 0,
        ),
      ],
      videoToReturn: XFile.fromData(
        Uint8List.fromList([1, 2, 3, 4, 5, 6]),
        name: 'desktop_clip.mp4',
        path: '/tmp/desktop_clip.mp4',
      ),
    );
    CameraPlatform.instance = fakeCamera;

    final workspace = _StubUploadWorkspaceController();
    await tester.pumpWidget(_buildTestApp(workspace));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('desktop_camera_button_files')));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Video'));
    await tester.pumpAndSettle();
    expect(find.text('Start Recording'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('camera_capture_action_button')));
    await tester.pumpAndSettle();
    expect(fakeCamera.startRecordingCalls, 1);
    expect(find.text('Stop & Upload'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('camera_capture_action_button')));
    await tester.pumpAndSettle();
    expect(fakeCamera.stopRecordingCalls, 1);
    expect(find.text('desktop_clip.mp4'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
      'Desktop CameraCaptureDialog shows empty camera message with Retry',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;

    CameraPlatform.instance = _FakeCameraPlatform(cameras: const []);

    final workspace = _StubUploadWorkspaceController();
    await tester.pumpWidget(_buildTestApp(workspace));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('desktop_camera_button_files')));
    await tester.pumpAndSettle();

    expect(
      find.text('No camera device found on this computer.'),
      findsOneWidget,
    );
    expect(find.text('Retry'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
      'Narrow desktop viewport opens CameraCaptureDialog for Take photo or video',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;

    final fakeCamera = _FakeCameraPlatform(
      cameras: const [
        CameraDescription(
          name: 'FaceTime HD Camera',
          lensDirection: CameraLensDirection.front,
          sensorOrientation: 0,
        ),
      ],
    );
    CameraPlatform.instance = fakeCamera;

    final workspace = _StubUploadWorkspaceController();
    await tester.pumpWidget(_buildTestApp(workspace));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('add_fab_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Take photo or video'));
    await tester.pumpAndSettle();

    expect(find.byType(CameraCaptureDialog), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets(
      'Mobile Upload resolves true byte size when PlatformFile.lengthSync reports 0',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    debugDefaultTargetPlatformOverride = TargetPlatform.android;

    FilePickerPlatform.instance = _FakeFilePickerPlatform(
      filesToReturn: [
        _FakePlatformFile(
          name: 'saf_doc.pdf',
          uri: Uri.parse('content://com.android.providers/saf_doc.pdf'),
          bytes: Uint8List.fromList(List<int>.filled(4096, 7)),
          reportedLength: 0,
        ),
      ],
    );

    final workspace = _StubUploadWorkspaceController();
    await tester.pumpWidget(_buildTestApp(workspace));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('add_fab_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Upload file'));
    await tester.pumpAndSettle();

    expect(find.text('Upload 1 file'), findsOneWidget);
    await tester.tap(find.text('Upload to Root folder'));
    await tester.pumpAndSettle();

    expect(workspace.lastUploadedItems, hasLength(1));
    expect(workspace.lastUploadedItems!.first.fileName, 'saf_doc.pdf');
    expect(workspace.lastUploadedItems!.first.sizeBytes, 4096);
    debugDefaultTargetPlatformOverride = null;
  });

  test(
      'WorkspaceController.uploadItems streams progress and persists non-zero size when UploadSourceItem starts at 0',
      () async {
    final tmpDir = await Directory.systemTemp.createTemp('tgramdrive_upload_');
    final tmpFile = File('${tmpDir.path}/local_video.mp4');
    await tmpFile.writeAsBytes(List<int>.filled(8192, 42));
    addTearDown(() async {
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
      final accountDir = Directory('${Directory.systemTemp.path}/accounts/888901');
      if (await accountDir.exists()) {
        await accountDir.delete(recursive: true);
      }
    });

    final gateway = _ProgressUploadGateway();
    addTearDown(gateway.dispose);

    final container = ProviderContainer(
      overrides: [
        secureStoreProvider.overrideWithValue(SecureStore(MemorySecretStore())),
      ],
    );
    addTearDown(container.dispose);

    final ctrl = container.read(workspaceProvider.notifier);
    await ctrl.attachSession(
      user: const TelegramUser(id: 888901, firstName: 'Upload', lastName: 'Tester'),
      gateway: gateway,
    );
    ctrl.db!.setMountedSources(const [
      SourceChannel(
        chatId: 888901,
        accessHash: 0,
        title: 'Saved Messages',
        sourceType: SourceType.savedMessages,
        canPost: true,
        canDelete: true,
      ),
    ]);

    final observedTransfers = <TransferTask>[];
    final sub = container.listen(
      workspaceProvider.select((s) => s.transfers),
      (_, next) {
        if (next.isNotEmpty) {
          observedTransfers.add(next.first);
        }
      },
    );
    addTearDown(sub.close);

    await ctrl.uploadItems(
      items: [
        UploadSourceItem(
          fileName: 'local_video.mp4',
          sizeBytes: 0,
          localPath: tmpFile.path,
        ),
      ],
      targetChatId: 888901,
    );

    expect(
      observedTransfers.any(
        (t) =>
            t.state == TransferState.running &&
            t.totalBytes == 8192 &&
            t.transferredBytes == 4096,
      ),
      isTrue,
    );
    expect(
      observedTransfers.last.state,
      TransferState.completed,
    );
    expect(observedTransfers.last.totalBytes, 8192);
    expect(observedTransfers.last.transferredBytes, 8192);

    final savedNodes = ctrl.db!.listNodes(section: VirtualNavSection.allFiles);
    expect(savedNodes, hasLength(1));
    expect(savedNodes.first.name, 'local_video.mp4');
    expect(savedNodes.first.sizeBytes, 8192);
  });
}

class _ProgressUploadGateway extends DemoTelegramGateway {
  @override
  Future<TelegramDiscoveredFile> uploadDocument({
    required int chatId,
    required String localPath,
    required String fileName,
    String? caption,
    void Function(int sentBytes, int totalBytes)? onProgress,
  }) async {
    final len = await File(localPath).length();
    onProgress?.call(0, len);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    onProgress?.call(len ~/ 2, len);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    onProgress?.call(len, len);
    return TelegramDiscoveredFile(
      chatId: chatId,
      messageId: 9901,
      name: fileName,
      mimeType: 'video/mp4',
      sizeBytes: len,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      telegramFileId: 'fid_9901',
      telegramUniqueId: 'uid_9901',
    );
  }
}
