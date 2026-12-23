import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../../app/theme/tgram_colors.dart';
import '../../app/theme/tgram_typography.dart';
import '../../core/utils/app_logger.dart';

class CameraCaptureResult {
  const CameraCaptureResult({
    required this.file,
    required this.isVideo,
  });

  final XFile file;
  final bool isVideo;
}

/// In-app camera capture dialog for desktop apps (macOS, Windows, Linux)
/// backed by `camera` + `camera_desktop`.
class CameraCaptureDialog extends StatefulWidget {
  const CameraCaptureDialog({
    super.key,
    this.initialVideoMode = false,
  });

  final bool initialVideoMode;

  @override
  State<CameraCaptureDialog> createState() => _CameraCaptureDialogState();
}

class _CameraCaptureDialogState extends State<CameraCaptureDialog> {
  List<CameraDescription> _cameras = const [];
  int _selectedCameraIndex = 0;
  CameraController? _controller;
  bool _loading = true;
  bool _busy = false;
  bool _isVideoMode = false;
  bool _isRecording = false;
  int _recordingSeconds = 0;
  Timer? _recordingTimer;
  String? _errorMessage;
  int _initGeneration = 0;

  @override
  void initState() {
    super.initState();
    _isVideoMode = widget.initialVideoMode;
    _loadCamerasAndInit();
  }

  @override
  void dispose() {
    _recordingTimer?.cancel();
    _initGeneration++;
    final controller = _controller;
    _controller = null;
    if (controller != null) {
      unawaited(_safeDispose(controller, wasRecording: _isRecording));
    }
    super.dispose();
  }

  Future<void> _safeDispose(
    CameraController controller, {
    bool wasRecording = false,
  }) async {
    try {
      if (wasRecording && controller.value.isRecordingVideo) {
        await controller.stopVideoRecording();
      }
    } catch (_) {}
    try {
      await controller.dispose();
    } catch (_) {}
  }

  Future<void> _loadCamerasAndInit() async {
    final gen = ++_initGeneration;
    setState(() {
      _loading = true;
      _errorMessage = null;
    });

    try {
      final cameras = await availableCameras();
      if (!mounted || gen != _initGeneration) return;
      if (cameras.isEmpty) {
        setState(() {
          _cameras = const [];
          _loading = false;
          _errorMessage = 'No camera device found on this computer.';
        });
        return;
      }
      _cameras = cameras;
      if (_selectedCameraIndex >= _cameras.length) {
        _selectedCameraIndex = 0;
      }
      await _initializeSelectedCamera(expectedGen: gen);
    } catch (e, st) {
      AppLogger.instance.error('Camera', e, st);
      if (!mounted || gen != _initGeneration) return;
      setState(() {
        _loading = false;
        _errorMessage = _formatCameraError(e);
      });
    }
  }

  Future<void> _initializeSelectedCamera({int? expectedGen}) async {
    final gen = expectedGen ?? ++_initGeneration;
    final previous = _controller;
    final wasRecording = _isRecording;
    _recordingTimer?.cancel();
    _controller = null;
    _isRecording = false;
    _recordingSeconds = 0;

    if (mounted) {
      setState(() {
        _loading = true;
        _errorMessage = null;
      });
    }

    if (previous != null) {
      await _safeDispose(previous, wasRecording: wasRecording);
    }
    if (!mounted || gen != _initGeneration || _cameras.isEmpty) return;

    final controller = CameraController(
      _cameras[_selectedCameraIndex],
      ResolutionPreset.high,
      enableAudio: _isVideoMode,
    );

    try {
      await controller.initialize();
      if (!mounted || gen != _initGeneration) {
        await _safeDispose(controller);
        return;
      }
      setState(() {
        _controller = controller;
        _loading = false;
      });
    } catch (e, st) {
      await _safeDispose(controller);
      AppLogger.instance.error('Camera', e, st);
      if (!mounted || gen != _initGeneration) return;
      setState(() {
        _loading = false;
        _errorMessage = _formatCameraError(e);
      });
    }
  }

  String _formatCameraError(Object error) {
    if (error is CameraException) {
      final desc = error.description?.trim();
      if (desc != null && desc.isNotEmpty) return desc;
      return error.code;
    }
    return error.toString();
  }

  Future<void> _switchMode(bool videoMode) async {
    if (_isVideoMode == videoMode || _busy || _isRecording) return;
    setState(() => _isVideoMode = videoMode);
    if (_cameras.isNotEmpty) {
      await _initializeSelectedCamera();
    }
  }

  Future<void> _switchCamera(int index) async {
    if (index == _selectedCameraIndex || _busy || _isRecording) return;
    _selectedCameraIndex = index;
    await _initializeSelectedCamera();
  }

  Future<void> _handleCapturePressed() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized || _busy) return;

    if (!_isVideoMode) {
      setState(() {
        _busy = true;
        _errorMessage = null;
      });
      try {
        final photo = await controller.takePicture();
        if (!mounted) return;
        Navigator.of(context).pop(
          CameraCaptureResult(file: photo, isVideo: false),
        );
      } catch (e, st) {
        AppLogger.instance.error('Camera', e, st);
        if (!mounted) return;
        setState(() {
          _busy = false;
          _errorMessage = _formatCameraError(e);
        });
      }
      return;
    }

    if (!_isRecording) {
      setState(() {
        _busy = true;
        _errorMessage = null;
      });
      try {
        await controller.startVideoRecording();
        if (!mounted) return;
        _recordingTimer?.cancel();
        setState(() {
          _busy = false;
          _isRecording = true;
          _recordingSeconds = 0;
        });
        _recordingTimer = Timer.periodic(const Duration(seconds: 1), (_) {
          if (!mounted || !_isRecording) return;
          setState(() => _recordingSeconds++);
        });
      } catch (e, st) {
        AppLogger.instance.error('Camera', e, st);
        if (!mounted) return;
        setState(() {
          _busy = false;
          _errorMessage = _formatCameraError(e);
        });
      }
    } else {
      setState(() {
        _busy = true;
        _errorMessage = null;
      });
      _recordingTimer?.cancel();
      try {
        final video = await controller.stopVideoRecording();
        if (!mounted) return;
        _isRecording = false;
        Navigator.of(context).pop(
          CameraCaptureResult(file: video, isVideo: true),
        );
      } catch (e, st) {
        AppLogger.instance.error('Camera', e, st);
        if (!mounted) return;
        setState(() {
          _busy = false;
          _isRecording = false;
          _errorMessage = _formatCameraError(e);
        });
      }
    }
  }

  String _formatDuration(int totalSeconds) {
    final m = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String _cameraLabel(CameraDescription camera, int index) {
    final name = camera.name.trim();
    if (name.isNotEmpty) return name;
    return 'Camera ${index + 1}';
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.palette;
    final controller = _controller;
    final canCapture =
        !_loading && !_busy && controller != null && controller.value.isInitialized;

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 620),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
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
                    child: const Icon(
                      Icons.photo_camera_rounded,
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
                          'Camera',
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                        Text(
                          _isVideoMode
                              ? 'Record a video to upload'
                              : 'Take a photo to upload',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  if (_cameras.length > 1) ...[
                    Flexible(
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<int>(
                          key: const ValueKey('camera_device_dropdown'),
                          isDense: true,
                          isExpanded: true,
                          value: _selectedCameraIndex,
                          items: [
                            for (var i = 0; i < _cameras.length; i++)
                              DropdownMenuItem(
                                value: i,
                                child: Text(
                                  _cameraLabel(_cameras[i], i),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                          ],
                          onChanged: (_busy || _isRecording)
                              ? null
                              : (idx) {
                                  if (idx != null) _switchCamera(idx);
                                },
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  IconButton(
                    tooltip: 'Close',
                    onPressed: _busy ? null : () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment<bool>(
                        value: false,
                        icon: Icon(Icons.photo_camera_rounded, size: 16),
                        label: Text('Photo'),
                      ),
                      ButtonSegment<bool>(
                        value: true,
                        icon: Icon(Icons.videocam_rounded, size: 16),
                        label: Text('Video'),
                      ),
                    ],
                    selected: {_isVideoMode},
                    onSelectionChanged: (_busy || _isRecording)
                        ? null
                        : (selection) {
                            if (selection.isNotEmpty) {
                              _switchMode(selection.first);
                            }
                          },
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Flexible(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    color: Colors.black,
                    constraints: const BoxConstraints(minHeight: 240, maxHeight: 380),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        if (_loading)
                          const Center(child: CircularProgressIndicator())
                        else if (_errorMessage != null && controller == null)
                          Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.videocam_off_rounded,
                                  size: 40,
                                  color: Colors.white.withValues(alpha: 0.72),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  _errorMessage!,
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodyMedium
                                      ?.copyWith(color: Colors.white70),
                                ),
                                const SizedBox(height: 12),
                                OutlinedButton.icon(
                                  onPressed: _loadCamerasAndInit,
                                  icon: const Icon(Icons.refresh_rounded, size: 16),
                                  label: const Text('Retry'),
                                ),
                              ],
                            ),
                          )
                        else if (controller != null &&
                            controller.value.isInitialized)
                          Center(child: CameraPreview(controller)),
                        if (_isRecording)
                          Positioned(
                            top: 12,
                            left: 12,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.72),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.fiber_manual_record_rounded,
                                    size: 12,
                                    color: Colors.redAccent,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    'REC ${_formatDuration(_recordingSeconds)}',
                                    style: TGramTypography.mono(
                                      fontSize: 12,
                                      color: Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              if (_errorMessage != null && controller != null) ...[
                const SizedBox(height: 8),
                Text(
                  _errorMessage!,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.error,
                      ),
                ),
              ],
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    onPressed: _busy ? null : () => Navigator.of(context).pop(),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: pal.outlineVariant),
                      shape: const StadiumBorder(),
                    ),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: FilledButton.icon(
                      key: const ValueKey('camera_capture_action_button'),
                      onPressed: canCapture ? _handleCapturePressed : null,
                      style: FilledButton.styleFrom(
                        backgroundColor: _isRecording
                            ? Colors.redAccent
                            : TGramColors.brandSky,
                        foregroundColor: Colors.white,
                        shape: const StadiumBorder(),
                      ),
                      icon: _busy
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Icon(
                              _isRecording
                                  ? Icons.stop_rounded
                                  : (_isVideoMode
                                      ? Icons.fiber_manual_record_rounded
                                      : Icons.camera_alt_rounded),
                              size: 18,
                            ),
                      label: Text(
                        _isRecording
                            ? 'Stop & Upload'
                            : (_isVideoMode ? 'Start Recording' : 'Take Photo'),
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
}
