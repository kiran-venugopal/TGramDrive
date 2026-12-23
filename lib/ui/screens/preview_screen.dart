import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../app/router/app_providers.dart';
import '../../app/theme/tgram_colors.dart';
import '../../app/theme/tgram_typography.dart';
import '../../core/utils/app_logger.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/fs_node.dart';
import '../../data/models/transfer_task.dart';
import '../../data/tdlib/telegram_gateway.dart';
import '../widgets/native_video_helper.dart';
import '../widgets/upload_drop_panel.dart';
import '../widgets/web_media_player.dart';

class PreviewScreen extends ConsumerStatefulWidget {
  const PreviewScreen({
    super.key,
    required this.siblings,
    required this.initialIndex,
  });

  final List<FsNode> siblings;
  final int initialIndex;

  @override
  ConsumerState<PreviewScreen> createState() => _PreviewScreenState();
}

class _PreviewScreenState extends ConsumerState<PreviewScreen> {
  late int _index;
  Uint8List? _fileBytes;
  String? _textContent;
  Uri? _streamUri;
  Uri? _pdfStreamUri;
  bool _loading = true;
  bool _isPreviewVariant = false;
  int _loadToken = 0;
  String? _error;
  TelegramSenderInfo? _senderInfo;
  final Set<String> _clearedMissingIds = {};

  Player? _player;
  VideoController? _videoController;
  StreamSubscription<String>? _playerErrorSub;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<bool>? _bufferingSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration>? _durationSub;
  StreamSubscription<Tracks>? _tracksSub;
  StreamSubscription<Track>? _trackSub;
  StreamSubscription<int?>? _widthSub;
  StreamSubscription<int?>? _heightSub;

  bool _isPlaying = false;
  bool _isBuffering = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Tracks _tracks = const Tracks();
  Track _activeTrack = const Track();
  int? _videoWidth;
  int? _videoHeight;
  double _playbackRate = 1.0;
  bool _showControls = true;
  bool _isMuted = false;
  bool _hideImageChrome = false;

  FsNode get _node => widget.siblings[_index];

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.siblings.length - 1);
    _loadCurrent();
  }

  @override
  void dispose() {
    _disposePlayer();
    super.dispose();
  }

  void _disposePlayer() {
    _playerErrorSub?.cancel();
    _playingSub?.cancel();
    _bufferingSub?.cancel();
    _positionSub?.cancel();
    _durationSub?.cancel();
    _tracksSub?.cancel();
    _trackSub?.cancel();
    _widthSub?.cancel();
    _heightSub?.cancel();
    _playerErrorSub = null;
    _playingSub = null;
    _bufferingSub = null;
    _positionSub = null;
    _durationSub = null;
    _tracksSub = null;
    _trackSub = null;
    _widthSub = null;
    _heightSub = null;
    _player?.dispose();
    _player = null;
    _videoController = null;
    _isPlaying = false;
    _isBuffering = false;
    _position = Duration.zero;
    _duration = Duration.zero;
    _tracks = const Tracks();
    _activeTrack = const Track();
    _videoWidth = null;
    _videoHeight = null;
  }

  Future<void> _loadCurrent({bool forceOriginal = false}) async {
    final token = ++_loadToken;
    _disposePlayer();
    setState(() {
      if (!forceOriginal) {
        _loading = true;
        _fileBytes = null;
        _textContent = null;
        _streamUri = null;
        _pdfStreamUri = null;
        _isPreviewVariant = false;
        _senderInfo = null;
      }
      _error = null;
      _showControls = true;
      if (_node.category != FileCategory.image) {
        _hideImageChrome = false;
      }
    });

    final node = _node;
    final ctrl = ref.read(workspaceProvider.notifier);
    if (!forceOriginal) {
      unawaited(_loadSenderInfo(node, token));
    }
    final isPdf = Formatters.extensionOf(node.name) == 'pdf';

    try {
      if (node.category == FileCategory.video ||
          node.category == FileCategory.audio) {
        if (kIsWeb &&
            node.category == FileCategory.video &&
            node.sizeBytes >= 1536 * 1024 * 1024) {
          if (mounted && token == _loadToken) {
            setState(() {
              _error =
                  'Videos over 1.5 GB (${Formatters.formatBytes(node.sizeBytes)}) exceed browser WASM memory for seeking. Use Save As or open in the native desktop/mobile TGramDrive app (TMPlayer).';
              _loading = false;
            });
          }
          return;
        }
        final server = ctrl.streamServer;
        if (server != null) {
          final uri = await server.registerAndGetStreamUri(node);
          if (!mounted || token != _loadToken) return;
          _streamUri = uri;
          if (!kIsWeb) {
            try {
              final player = Player(
                configuration: const PlayerConfiguration(
                  bufferSize: 64 * 1024 * 1024,
                ),
              );
              final videoCtrl = VideoController(player);
              await configurePlatformMediaPlayer(player);

              _playerErrorSub = player.stream.error.listen((msg) {
                if (!mounted || token != _loadToken || msg.trim().isEmpty) {
                  return;
                }
                AppLogger.instance.error('Player', '${node.name}: $msg');
                setState(() {
                  _error = msg;
                  if (msg.toLowerCase().contains('failed to open')) {
                    _isBuffering = false;
                  }
                });
              });
              _playingSub = player.stream.playing.listen((v) {
                if (mounted && token == _loadToken) {
                  setState(() => _isPlaying = v);
                }
              });
              _bufferingSub = player.stream.buffering.listen((v) {
                if (mounted && token == _loadToken) {
                  setState(() => _isBuffering = v);
                }
              });
              _positionSub = player.stream.position.listen((v) {
                if (mounted && token == _loadToken) {
                  setState(() {
                    _position = v;
                    if (v > Duration.zero && _error != null) {
                      _error = null;
                    }
                  });
                }
              });
              _durationSub = player.stream.duration.listen((v) {
                if (mounted && token == _loadToken) {
                  setState(() => _duration = v);
                }
              });
              _tracksSub = player.stream.tracks.listen((v) {
                if (mounted && token == _loadToken) {
                  setState(() => _tracks = v);
                }
              });
              _trackSub = player.stream.track.listen((v) {
                if (mounted && token == _loadToken) {
                  setState(() => _activeTrack = v);
                }
              });
              _widthSub = player.stream.width.listen((v) {
                if (mounted && token == _loadToken) {
                  setState(() => _videoWidth = v);
                }
              });
              _heightSub = player.stream.height.listen((v) {
                if (mounted && token == _loadToken) {
                  setState(() => _videoHeight = v);
                }
              });

              await player.open(
                Media(
                  uri.toString(),
                  httpHeaders: const {'Accept': '*/*'},
                ),
              );
              if (!mounted || token != _loadToken) {
                await player.dispose();
                return;
              }
              _player = player;
              _videoController = videoCtrl;
            } catch (e) {
              _error = 'Stream ready at $uri ($e)';
            }
          }
        }
        if (mounted && token == _loadToken) {
          setState(() {
            _loading = false;
          });
        }
        return;
      }

      final cache = ctrl.cacheManager;

      if (node.category == FileCategory.image) {
        if (!forceOriginal && cache != null) {
          final cached = await cache.getCachedBytesIfPresent(node);
          if (!mounted || token != _loadToken) return;
          if (cached != null && cached.isNotEmpty) {
            setState(() {
              _fileBytes = cached;
              _isPreviewVariant = false;
              _loading = false;
            });
            return;
          }
        }

        // Show thumbnail immediately if available, then load original size in background.
        if (!forceOriginal) {
          var initialVariant = await ctrl.loadThumbnailBytes(node);
          if (!mounted || token != _loadToken) return;
          if ((initialVariant == null || initialVariant.isEmpty) &&
              node.sizeBytes > 512 * 1024) {
            initialVariant = await ctrl.loadPreviewBytes(node);
            if (!mounted || token != _loadToken) return;
          }
          if (initialVariant != null && initialVariant.isNotEmpty) {
            setState(() {
              _fileBytes = initialVariant;
              _isPreviewVariant = true;
              _loading = false;
            });
            if (cache == null) return;
            try {
              final original = await cache.ensureCachedBytes(node);
              if (!mounted || token != _loadToken) return;
              if (original.isNotEmpty) {
                setState(() {
                  _fileBytes = original;
                  _isPreviewVariant = false;
                });
              }
            } catch (_) {
              // Preserve visible thumbnail if background original fetch fails.
            }
            return;
          }
        }

        if (cache != null) {
          final bytes = await cache.ensureCachedBytes(node);
          if (!mounted || token != _loadToken) return;
          if (bytes.isEmpty) {
            throw StateError('Empty file returned from Telegram.');
          }
          _fileBytes = bytes;
          _isPreviewVariant = false;
        }
      } else if (isPdf) {
        if (!forceOriginal && cache != null) {
          final cached = await cache.getCachedBytesIfPresent(node);
          if (!mounted || token != _loadToken) return;
          if (cached != null && cached.isNotEmpty) {
            setState(() {
              _fileBytes = cached;
              _isPreviewVariant = false;
              _loading = false;
            });
            return;
          }
        }

        if (!forceOriginal &&
            node.sizeBytes > 1024 * 1024 &&
            ctrl.streamServer != null) {
          final uri = await ctrl.streamServer!.registerAndGetStreamUri(node);
          if (!mounted || token != _loadToken) return;
          setState(() {
            _pdfStreamUri = uri;
            _isPreviewVariant = true;
            _loading = false;
          });
          return;
        }

        if (cache != null) {
          final bytes = await cache.ensureCachedBytes(node);
          if (!mounted || token != _loadToken) return;
          if (bytes.isEmpty) {
            throw StateError('Empty file returned from Telegram.');
          }
          _fileBytes = bytes;
          _isPreviewVariant = false;
        }
      } else if (node.category == FileCategory.code) {
        if (!forceOriginal && cache != null) {
          final cached = await cache.getCachedBytesIfPresent(node);
          if (!mounted || token != _loadToken) return;
          if (cached != null && cached.isNotEmpty) {
            _fileBytes = cached;
            _isPreviewVariant = false;
            _textContent = cached.length <= 2 * 1024 * 1024
                ? utf8.decode(cached, allowMalformed: true)
                : 'File too large for inline text preview (${Formatters.formatBytes(cached.length)}).';
            setState(() {
              _loading = false;
            });
            return;
          }
        }

        final bm = node.backingMessage;
        if (!forceOriginal &&
            node.sizeBytes > 512 * 1024 &&
            bm != null &&
            ctrl.gateway != null) {
          final headChunk = await ctrl.gateway!.readFileChunk(
            chatId: bm.chatId,
            messageId: bm.messageId,
            offset: 0,
            count: 256 * 1024,
            telegramFileId: bm.telegramFileId,
          );
          if (!mounted || token != _loadToken) return;
          final bytes = Uint8List.fromList(headChunk);
          if (bytes.isNotEmpty) {
            setState(() {
              _fileBytes = bytes;
              _textContent = utf8.decode(bytes, allowMalformed: true);
              _isPreviewVariant = true;
              _loading = false;
            });
            return;
          }
        }

        if (cache != null) {
          final bytes = await cache.ensureCachedBytes(node);
          if (!mounted || token != _loadToken) return;
          if (bytes.isEmpty) {
            throw StateError('Empty file returned from Telegram.');
          }
          _fileBytes = bytes;
          _isPreviewVariant = false;
          if (bytes.length <= 2 * 1024 * 1024) {
            _textContent = utf8.decode(bytes, allowMalformed: true);
          } else {
            _textContent =
                'File too large for inline text preview (${Formatters.formatBytes(bytes.length)}).';
          }
        }
      }
    } catch (e) {
      _error = e.toString();
    }

    if (mounted && token == _loadToken) {
      setState(() {
        _loading = false;
      });
    }
  }

  void _goPrev() {
    if (_index <= 0) return;
    _index--;
    _loadCurrent();
  }

  void _goNext() {
    if (_index >= widget.siblings.length - 1) return;
    _index++;
    _loadCurrent();
  }

  Future<void> _saveAs() async {
    try {
      final saved =
          await ref.read(workspaceProvider.notifier).saveNodeToDevice(_node);
      if (!mounted) return;
      if (saved) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Saved ${_node.name}')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Save failed: $e')),
      );
    }
  }

  Future<void> _shareFile() async {
    final cache = ref.read(workspaceProvider.notifier).cacheManager;
    if (cache == null) return;
    try {
      final bytes = await cache.ensureCachedBytes(_node);
      await ref.read(shareHandlerProvider).shareBytes(
            bytes,
            fileName: _node.name,
            mimeType: _node.mimeType,
            subject: _node.name,
          );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Share failed: $e')));
      }
    }
  }

  void _trashCurrent() {
    ref.read(workspaceProvider.notifier).trashNodes([_node.id]);
    Navigator.of(context).pop();
  }

  Future<void> _loadSenderInfo(FsNode node, int token) async {
    final info = await ref.read(workspaceProvider.notifier).loadSenderInfo(node);
    if (!mounted || token != _loadToken || info == null) return;
    setState(() => _senderInfo = info);
  }

  Future<void> _openInfoSheet() async {
    final node = _node;
    final sender = _senderInfo;
    final senderValue = sender == null
        ? (node.sourceTitle ?? 'Telegram')
        : (sender.username != null
            ? '${sender.displayName} (@${sender.username})'
            : sender.displayName);
    final sourceChat = sender?.chatTitle ?? node.sourceTitle ?? 'My Folders';
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final p = ctx.palette;
        final ext = Formatters.extensionOf(node.name).toUpperCase();
        final typeLabel = ext.isNotEmpty
            ? '$ext · ${node.category.name}'
            : (node.mimeType ?? node.category.name);
        return Container(
          decoration: BoxDecoration(
            color: p.surfaceContainerLow,
            borderRadius:
                const BorderRadius.vertical(top: Radius.circular(24)),
            border: Border.all(color: p.outlineVariant.withValues(alpha: 0.5)),
          ),
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: p.outlineVariant,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        node.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(ctx).textTheme.titleMedium,
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: const Icon(Icons.close_rounded, size: 20),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                _metaRow(ctx, 'Sender', senderValue),
                const SizedBox(height: 8),
                _metaRow(ctx, 'Source Chat', sourceChat),
                const SizedBox(height: 8),
                _metaRow(ctx, 'Type', typeLabel),
                const SizedBox(height: 8),
                _metaRow(ctx, 'Size', Formatters.formatBytes(node.sizeBytes)),
                const SizedBox(height: 8),
                _metaRow(
                  ctx,
                  node.isFolder ? 'Modified' : 'Uploaded',
                  Formatters.formatShortDate(node.displayTimestampMs),
                ),
                const SizedBox(height: 8),
                _metaRow(ctx, 'SHA-256', Formatters.shortSha(node.sha256)),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          ref
                              .read(workspaceProvider.notifier)
                              .toggleOfflinePin(node);
                          Navigator.of(ctx).pop();
                        },
                        style: OutlinedButton.styleFrom(
                          shape: const StadiumBorder(),
                          side: BorderSide(
                            color: p.outlineVariant.withValues(alpha: 0.6),
                          ),
                        ),
                        icon: Icon(
                          node.isOfflinePinned
                              ? Icons.offline_pin_rounded
                              : Icons.offline_pin_outlined,
                          size: 16,
                        ),
                        label: Text(
                          node.isOfflinePinned ? 'Pinned Offline' : 'Pin Offline',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          ref
                              .read(workspaceProvider.notifier)
                              .toggleStarred(node);
                          Navigator.of(ctx).pop();
                        },
                        style: OutlinedButton.styleFrom(
                          shape: const StadiumBorder(),
                          side: BorderSide(
                            color: p.outlineVariant.withValues(alpha: 0.6),
                          ),
                        ),
                        icon: Icon(
                          node.isStarred
                              ? Icons.star_rounded
                              : Icons.star_border_rounded,
                          size: 16,
                        ),
                        label: Text(node.isStarred ? 'Starred' : 'Star'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDesktop = MediaQuery.sizeOf(context).width >= 900;
    final isImageOnly = _hideImageChrome &&
        _node.category == FileCategory.image &&
        _fileBytes != null;
    final transfers = ref.watch(workspaceProvider.select((s) => s.transfers));

    TransferTask? activeDownload;
    for (final t in transfers) {
      if (t.direction == TransferDirection.download &&
          t.id.startsWith('dl_${_node.id}_') &&
          (t.state == TransferState.running ||
              t.state == TransferState.queued)) {
        activeDownload = t;
        break;
      }
    }

    return Shortcuts(
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.arrowLeft): _PrevMediaIntent(),
        SingleActivator(LogicalKeyboardKey.arrowRight): _NextMediaIntent(),
      },
      child: Actions(
        actions: <Type, Action<Intent>>{
          _PrevMediaIntent: CallbackAction<_PrevMediaIntent>(
            onInvoke: (_) {
              _goPrev();
              return null;
            },
          ),
          _NextMediaIntent: CallbackAction<_NextMediaIntent>(
            onInvoke: (_) {
              _goNext();
              return null;
            },
          ),
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            backgroundColor: isImageOnly ? Colors.black : null,
            body: SafeArea(
              top: !isImageOnly,
              bottom: !isImageOnly,
              child: Column(
                children: [
                  if (!isImageOnly)
                    _buildTopBar(
                      context,
                      isDesktop: isDesktop,
                      activeDownload: activeDownload,
                    ),
                  if (!isImageOnly && activeDownload != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                      child: ActiveTransferBar(transfers: [activeDownload]),
                    ),
                  Expanded(
                    child: isDesktop
                        ? Row(
                            children: [
                              Expanded(
                                child: _buildStage(
                                  context,
                                  isDesktop: true,
                                  isImageOnly: isImageOnly,
                                ),
                              ),
                              if (!isImageOnly) ...[
                                VerticalDivider(
                                  width: 1,
                                  color: p.outlineVariant.withValues(alpha: 0.4),
                                ),
                                SizedBox(
                                  width: 320,
                                  child: _buildDetailsPanel(context),
                                ),
                              ],
                            ],
                          )
                        : Column(
                            children: [
                              Expanded(
                                child: _buildStage(
                                  context,
                                  isDesktop: false,
                                  isImageOnly: isImageOnly,
                                ),
                              ),
                              if (!isImageOnly)
                                _buildMobileBottomDock(
                                  context,
                                  activeDownload: activeDownload,
                                ),
                            ],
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

  Widget _buildTopBar(
    BuildContext context, {
    required bool isDesktop,
    TransferTask? activeDownload,
  }) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        border: Border(
          bottom: BorderSide(color: p.outlineVariant.withValues(alpha: 0.35)),
        ),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back_rounded),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _node.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(
                  '${_index + 1} of ${widget.siblings.length} · ${Formatters.formatBytes(_node.sizeBytes)}',
                  style: TGramTypography.mono(
                    fontSize: 11,
                    color: p.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (isDesktop)
            FilledButton.icon(
              onPressed: activeDownload != null ? null : _saveAs,
              style: FilledButton.styleFrom(
                backgroundColor: TGramColors.brandSky,
                foregroundColor: Colors.white,
                shape: const StadiumBorder(),
              ),
              icon: activeDownload != null
                  ? const SizedBox(
                      width: 15,
                      height: 15,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.download_rounded, size: 16),
              label: Text(
                activeDownload != null
                    ? (activeDownload.totalBytes > 0
                        ? '${activeDownload.percent}%'
                        : 'Downloading...')
                    : 'Download',
              ),
            )
          else
            IconButton(
              onPressed: _openInfoSheet,
              tooltip: 'Media options',
              icon: const Icon(Icons.more_horiz_rounded),
            ),
        ],
      ),
    );
  }

  Widget _buildStage(
    BuildContext context, {
    required bool isDesktop,
    required bool isImageOnly,
  }) {
    final p = context.palette;
    final hasMultiple = widget.siblings.length > 1;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragEnd: !isDesktop && hasMultiple
          ? (details) {
              final vx = details.primaryVelocity ?? 0;
              if (vx < -250) {
                _goNext();
              } else if (vx > 250) {
                _goPrev();
              }
            }
          : null,
      child: Container(
        color: isImageOnly ? Colors.black : p.surfaceDim,
        padding: isImageOnly ? EdgeInsets.zero : EdgeInsets.all(isDesktop ? 20 : 14),
        child: Column(
          children: [
            if (!isImageOnly) ...[
              _buildSourceInfoBar(context),
              const SizedBox(height: 12),
            ],
            Expanded(
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Center(
                    child: _loading
                        ? const CircularProgressIndicator()
                        : _buildPreviewContent(context),
                  ),
                  // Left & Right Arrows ONLY in desktop view!
                  if (!isImageOnly && isDesktop && hasMultiple && _index > 0)
                    Positioned(
                      left: 8,
                      child: _DesktopStageArrowButton(
                        icon: Icons.chevron_left_rounded,
                        tooltip: 'Previous file',
                        onTap: _goPrev,
                      ),
                    ),
                  if (!isImageOnly &&
                      isDesktop &&
                      hasMultiple &&
                      _index < widget.siblings.length - 1)
                    Positioned(
                      right: 8,
                      child: _DesktopStageArrowButton(
                        icon: Icons.chevron_right_rounded,
                        tooltip: 'Next file',
                        onTap: _goNext,
                      ),
                    ),
                ],
              ),
            ),
            if (!isImageOnly) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (hasMultiple && !isDesktop) ...[
                    _buildPaginationDots(context),
                  ] else if (hasMultiple && isDesktop) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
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
                          IconButton(
                            onPressed: _index > 0 ? _goPrev : null,
                            tooltip: 'Previous file',
                            icon: const Icon(Icons.chevron_left_rounded),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            child: Text(
                              '${_index + 1} of ${widget.siblings.length}',
                              style: TGramTypography.mono(
                                fontSize: 12,
                                color: p.onSurfaceVariant,
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: _index < widget.siblings.length - 1
                                ? _goNext
                                : null,
                            tooltip: 'Next file',
                            icon: const Icon(Icons.chevron_right_rounded),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
              if (hasMultiple && !isDesktop) ...[
                const SizedBox(height: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                  decoration: BoxDecoration(
                    color: p.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                        color: p.outlineVariant.withValues(alpha: 0.45)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.swipe_rounded, size: 16, color: p.primary),
                      const SizedBox(width: 6),
                      Text(
                        'Swipe for next file',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: p.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  String _initialsFor(String label) {
    final words = label
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.length >= 2) {
      return '${String.fromCharCode(words.first.runes.first)}${String.fromCharCode(words.last.runes.first)}'
          .toUpperCase();
    }
    if (words.isNotEmpty) {
      return String.fromCharCodes(words.first.runes.take(2)).toUpperCase();
    }
    return 'TG';
  }

  Widget _buildSourceInfoBar(BuildContext context) {
    final p = context.palette;
    final sender = _senderInfo;
    final sourceChat = sender?.chatTitle ?? _node.sourceTitle ?? 'Saved Messages';
    final senderName = sender?.displayName ?? sourceChat;
    final handle = sender?.username;
    final ext = Formatters.extensionOf(_node.name);
    final initials = sender?.initials ?? _initialsFor(senderName);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: p.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.outlineVariant.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: p.primaryContainer.withValues(alpha: 0.2),
              shape: BoxShape.circle,
              border: Border.all(color: p.primary.withValues(alpha: 0.35)),
            ),
            child: Center(
              child: Text(
                initials,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: p.primary,
                      fontWeight: FontWeight.w700,
                    ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        senderName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                    ),
                    if (handle != null && handle.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Text(
                        '@$handle',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TGramTypography.mono(
                          fontSize: 11,
                          color: p.primary,
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 1),
                Row(
                  children: [
                    Icon(
                      Icons.forum_outlined,
                      size: 12,
                      color: p.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        ext.isNotEmpty
                            ? '$sourceChat · ${ext.toUpperCase()}'
                            : sourceChat,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TGramTypography.mono(
                          fontSize: 11,
                          color: p.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                Formatters.formatTimeOnly(_node.displayTimestampMs),
                style: TGramTypography.mono(
                  fontSize: 11,
                  color: p.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 2),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.near_me_rounded, size: 12, color: p.primary),
                  const SizedBox(width: 4),
                  Text(
                    'Telegram',
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: p.primary,
                        ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPaginationDots(BuildContext context) {
    final p = context.palette;
    final total = widget.siblings.length;
    final showCount = total > 9 ? 9 : total;
    final startIdx =
        total <= 9 ? 0 : (_index - 4).clamp(0, total - showCount);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < showCount; i++)
          Builder(
            builder: (_) {
              final idx = startIdx + i;
              final active = idx == _index;
              return GestureDetector(
                onTap: () {
                  _index = idx;
                  _loadCurrent();
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  height: 6,
                  width: active ? 20 : 6,
                  decoration: BoxDecoration(
                    color: active ? p.primary : p.outlineVariant,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _buildMobileBottomDock(
    BuildContext context, {
    TransferTask? activeDownload,
  }) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dockBg = isDark
        ? p.surfaceContainerLow.withValues(alpha: 0.9)
        : p.surfaceContainerLowest.withValues(alpha: 0.9);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: dockBg,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: p.outlineVariant.withValues(alpha: 0.5),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.22),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  onPressed: _shareFile,
                  tooltip: 'Share file',
                  icon: const Icon(Icons.share_rounded),
                ),
                const SizedBox(width: 4),
                IconButton(
                  onPressed: activeDownload != null ? null : _saveAs,
                  tooltip: 'Save to device',
                  icon: activeDownload != null
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download_rounded),
                ),
                const SizedBox(width: 4),
                IconButton(
                  onPressed: _openInfoSheet,
                  tooltip: 'File details',
                  icon: const Icon(Icons.info_outline_rounded),
                ),
                const SizedBox(width: 4),
                IconButton(
                  onPressed: _trashCurrent,
                  tooltip: 'Delete file',
                  color: Theme.of(context).colorScheme.error,
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Preview Content & TMPlayer-style Video Player
  // ---------------------------------------------------------------------------

  Widget _buildPreviewContent(BuildContext context) {
    final p = context.palette;
    final node = _node;

    if (node.isMissingOnTelegram && !_clearedMissingIds.contains(node.id)) {
      return _infoPlaceholder(
        context,
        icon: Icons.broken_image_rounded,
        title: 'Missing on Telegram',
        subtitle:
            'The underlying message was deleted outside TGramDrive (MESSAGE_ID_INVALID).',
        actionLabel: 'Retry from Telegram',
        onAction: () {
          _clearedMissingIds.add(node.id);
          ref.read(workspaceProvider.notifier).clearMissingOnTelegram(node.id);
          _loadCurrent();
        },
      );
    }

    if (node.category == FileCategory.video &&
        (kIsWeb ? _streamUri != null : _videoController != null)) {
      return _buildVideoPlayer(context, node);
    }

    if (node.category == FileCategory.audio &&
        (kIsWeb ? _streamUri != null : _player != null)) {
      return _buildAudioPlayer(context, node);
    }

    if (node.category == FileCategory.image && _fileBytes != null) {
      return SizedBox.expand(
        child: InteractiveViewer(
          minScale: 0.5,
          maxScale: 5.0,
          child: GestureDetector(
            key: const ValueKey('preview_image_tap_target'),
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _hideImageChrome = !_hideImageChrome),
            child: Center(
              child: Image.memory(
                _fileBytes!,
                fit: BoxFit.contain,
                gaplessPlayback: true,
                cacheWidth: _isPreviewVariant ? null : 1920,
                errorBuilder: (_, _, _) => _infoPlaceholder(
                  context,
                  icon: Icons.image_not_supported_rounded,
                  title: node.name,
                  subtitle:
                      'Unable to decode image preview (${_error ?? 'cached file'})',
                ),
              ),
            ),
          ),
        ),
      );
    }

    if (Formatters.extensionOf(node.name) == 'pdf') {
      if (_pdfStreamUri != null) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: PdfViewer.uri(
            _pdfStreamUri!,
            preferRangeAccess: true,
          ),
        );
      }
      if (_fileBytes != null) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: PdfViewer.data(_fileBytes!, sourceName: node.name),
        );
      }
    }

    if (node.category == FileCategory.code && _textContent != null) {
      return Container(
        width: double.infinity,
        height: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: p.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: p.outlineVariant.withValues(alpha: 0.5)),
        ),
        child: SingleChildScrollView(
          child: SelectableText(
            _textContent!,
            style: TGramTypography.mono(
              fontSize: 13,
              color: Theme.of(context).colorScheme.onSurface,
            ),
          ),
        ),
      );
    }

    return _infoPlaceholder(
      context,
      icon: Icons.insert_drive_file_rounded,
      title: node.name,
      subtitle: _error ??
          'Preview cached/streamed on demand. Tap Download or Save As to export.',
      actionLabel: _error != null ? 'Retry' : null,
      onAction: _error != null ? () => _loadCurrent() : null,
    );
  }

  String _friendlyWebVideoError(String raw, FsNode node) {
    final lower = raw.toLowerCase();
    if (lower.contains('pipeline_error_read') ||
        lower.contains('demuxer') ||
        lower.contains('not supported') ||
        lower.contains('wasm') ||
        lower.contains('1.5 gb')) {
      final ext = Formatters.extensionOf(node.name).toUpperCase();
      final fmt = ext.isNotEmpty ? '$ext ' : '';
      return 'Browser player cannot stream this ${fmt}video (${Formatters.formatBytes(node.sizeBytes)}) directly. Web browsers limit WASM seeks above 1.5 GB and lack native codecs like HEVC/MKV/AC-3. Use Save As or open in the native desktop/mobile app.';
    }
    return raw;
  }

  Widget _buildVideoPlayer(BuildContext context, FsNode node) {
    final p = context.palette;
    final ratio = (_videoWidth != null &&
            _videoHeight != null &&
            _videoWidth! > 0 &&
            _videoHeight! > 0)
        ? (_videoWidth! / _videoHeight!).clamp(0.4, 2.5)
        : (16 / 9);

    if (kIsWeb) {
      if (_error != null || _streamUri == null) {
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: p.surfaceContainerLow,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: p.outlineVariant.withValues(alpha: 0.55),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: TGramColors.brandSky.withValues(alpha: 0.14),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.smart_display_outlined,
                      size: 28,
                      color: TGramColors.brandSky,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Web playback unavailable',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _friendlyWebVideoError(
                      _error ?? 'Stream unavailable on this browser.',
                      node,
                    ),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: p.onSurfaceVariant,
                          height: 1.45,
                        ),
                  ),
                  const SizedBox(height: 18),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      FilledButton.icon(
                        onPressed: _saveAs,
                        style: FilledButton.styleFrom(
                          backgroundColor: TGramColors.brandSky,
                          foregroundColor: Colors.white,
                          shape: const StadiumBorder(),
                        ),
                        icon: const Icon(Icons.download_rounded, size: 18),
                        label: const Text('Save As'),
                      ),
                      if (node.sizeBytes < 1536 * 1024 * 1024)
                        OutlinedButton.icon(
                          onPressed: () => _loadCurrent(),
                          style: OutlinedButton.styleFrom(
                            shape: const StadiumBorder(),
                          ),
                          icon: const Icon(Icons.refresh_rounded, size: 18),
                          label: const Text('Retry'),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      }
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: buildPlatformWebMediaView(
                  uri: _streamUri!,
                  isVideo: true,
                  playbackRate: _playbackRate,
                  onError: (msg) {
                    if (mounted) {
                      setState(() => _error = _friendlyWebVideoError(msg, node));
                    }
                  },
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            children: [
              for (final rate in [0.5, 1.0, 1.25, 1.5, 2.0])
                ChoiceChip(
                  label: Text('${rate}x'),
                  selected: _playbackRate == rate,
                  onSelected: (_) => setState(() => _playbackRate = rate),
                ),
            ],
          ),
        ],
      );
    }

    final totalMs = _duration.inMilliseconds;
    final posMs = _position.inMilliseconds.clamp(0, totalMs > 0 ? totalMs : 1);
    final audioTracks = _tracks.audio
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList();
    final subTracks = _tracks.subtitle
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList();

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: AspectRatio(
              aspectRatio: ratio,
              child: GestureDetector(
                onTap: () => setState(() => _showControls = !_showControls),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Video(
                      controller: _videoController!,
                      controls: NoVideoControls,
                    ),
                    if (_isBuffering && _error == null)
                      const Center(
                        child: CircularProgressIndicator(),
                      )
                    else if (!_isPlaying || _showControls)
                      Center(
                        child: GestureDetector(
                          onTap: () => _player?.playOrPause(),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(999),
                            child: BackdropFilter(
                              filter:
                                  ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                              child: Container(
                                width: 64,
                                height: 64,
                                decoration: BoxDecoration(
                                  color: p.surfaceContainerLow
                                      .withValues(alpha: 0.8),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: p.outlineVariant
                                        .withValues(alpha: 0.6),
                                  ),
                                ),
                                child: Icon(
                                  _isPlaying
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  size: 34,
                                  color: p.primary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (_showControls)
                      Positioned(
                        left: 12,
                        right: 12,
                        bottom: 12,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(999),
                          child: BackdropFilter(
                            filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 6),
                              decoration: BoxDecoration(
                                color: p.surfaceContainerLow
                                    .withValues(alpha: 0.86),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: p.outlineVariant
                                      .withValues(alpha: 0.55),
                                ),
                              ),
                              child: Row(
                                children: [
                                  IconButton(
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                        minWidth: 30, minHeight: 30),
                                    onPressed: () {
                                      final next = _position -
                                          const Duration(seconds: 10);
                                      _player?.seek(next < Duration.zero
                                          ? Duration.zero
                                          : next);
                                    },
                                    tooltip: 'Back 10s',
                                    icon: const Icon(Icons.replay_10_rounded,
                                        size: 18),
                                  ),
                                  Text(
                                    Formatters.formatDuration(_position),
                                    style: TGramTypography.mono(fontSize: 11),
                                  ),
                                  Expanded(
                                    child: SliderTheme(
                                      data: SliderTheme.of(context).copyWith(
                                        trackHeight: 3,
                                        thumbShape: const RoundSliderThumbShape(
                                            enabledThumbRadius: 6),
                                      ),
                                      child: Slider(
                                        value: totalMs > 0
                                            ? posMs.toDouble()
                                            : 0.0,
                                        max: totalMs > 0
                                            ? totalMs.toDouble()
                                            : 1.0,
                                        onChanged: totalMs > 0
                                            ? (v) => _player?.seek(Duration(
                                                milliseconds: v.round()))
                                            : null,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    Formatters.formatDuration(_duration),
                                    style: TGramTypography.mono(
                                      fontSize: 11,
                                      color: p.onSurfaceVariant,
                                    ),
                                  ),
                                  IconButton(
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                        minWidth: 30, minHeight: 30),
                                    onPressed: () {
                                      final next = _position +
                                          const Duration(seconds: 10);
                                      _player?.seek(
                                          _duration > Duration.zero &&
                                                  next > _duration
                                              ? _duration
                                              : next);
                                    },
                                    tooltip: 'Forward 10s',
                                    icon: const Icon(Icons.forward_10_rounded,
                                        size: 18),
                                  ),
                                  IconButton(
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                        minWidth: 30, minHeight: 30),
                                    onPressed: () {
                                      setState(() => _isMuted = !_isMuted);
                                      _player?.setVolume(_isMuted ? 0 : 100);
                                    },
                                    tooltip: _isMuted ? 'Unmute' : 'Mute',
                                    icon: Icon(
                                      _isMuted
                                          ? Icons.volume_off_rounded
                                          : Icons.volume_up_rounded,
                                      size: 18,
                                    ),
                                  ),
                                  IconButton(
                                    padding: EdgeInsets.zero,
                                    constraints: const BoxConstraints(
                                        minWidth: 30, minHeight: 30),
                                    onPressed: () =>
                                        _openFullscreenVideo(context),
                                    tooltip: 'Fullscreen',
                                    icon: const Icon(Icons.fullscreen_rounded,
                                        size: 20),
                                  ),
                                ],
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
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(
            _error!,
            textAlign: TextAlign.center,
            style: Theme.of(context)
                .textTheme
                .bodySmall
                ?.copyWith(color: TGramColors.darkError),
          ),
          const SizedBox(height: 6),
          OutlinedButton.icon(
            onPressed: () => _loadCurrent(),
            style: OutlinedButton.styleFrom(
              shape: const StadiumBorder(),
              visualDensity: VisualDensity.compact,
            ),
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: const Text('Retry'),
          ),
        ],
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          alignment: WrapAlignment.center,
          children: [
            for (final rate in [0.5, 1.0, 1.25, 1.5, 2.0])
              ChoiceChip(
                label: Text('${rate}x'),
                selected: _playbackRate == rate,
                onSelected: (_) {
                  setState(() => _playbackRate = rate);
                  _player?.setRate(rate);
                },
              ),
            if (audioTracks.length > 1)
              PopupMenuButton<AudioTrack>(
                tooltip: 'Audio Track',
                onSelected: (t) => _player?.setAudioTrack(t),
                itemBuilder: (_) => [
                  for (final t in audioTracks)
                    PopupMenuItem(
                      value: t,
                      child: Row(
                        children: [
                          if (_activeTrack.audio == t)
                            const Icon(Icons.check_rounded, size: 16)
                          else
                            const SizedBox(width: 16),
                          const SizedBox(width: 8),
                          Text(
                            t.title ??
                                t.language ??
                                'Audio ${t.id} (${t.codec ?? 'track'})',
                          ),
                        ],
                      ),
                    ),
                ],
                child: Chip(
                  avatar: const Icon(Icons.audiotrack_rounded, size: 16),
                  label: Text(
                    _activeTrack.audio.language ??
                        _activeTrack.audio.title ??
                        'Audio',
                  ),
                ),
              ),
            if (subTracks.isNotEmpty)
              PopupMenuButton<SubtitleTrack>(
                tooltip: 'Subtitles',
                onSelected: (t) => _player?.setSubtitleTrack(t),
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: SubtitleTrack.no(),
                    child: const Text('Subtitles Off'),
                  ),
                  for (final t in subTracks)
                    PopupMenuItem(
                      value: t,
                      child: Row(
                        children: [
                          if (_activeTrack.subtitle == t)
                            const Icon(Icons.check_rounded, size: 16)
                          else
                            const SizedBox(width: 16),
                          const SizedBox(width: 8),
                          Text(
                            t.title ?? t.language ?? 'Subtitle ${t.id}',
                          ),
                        ],
                      ),
                    ),
                ],
                child: Chip(
                  avatar: const Icon(Icons.subtitles_rounded, size: 16),
                  label: Text(
                    _activeTrack.subtitle.id == 'no'
                        ? 'Subs: Off'
                        : (_activeTrack.subtitle.language ??
                            _activeTrack.subtitle.title ??
                            'Subs'),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Future<void> _openFullscreenVideo(BuildContext context) async {
    if (_videoController == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          backgroundColor: Colors.black,
          body: SafeArea(
            child: Stack(
              children: [
                Center(
                  child: Video(controller: _videoController!),
                ),
                Positioned(
                  top: 12,
                  left: 12,
                  child: IconButton.filled(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_fullscreen_rounded),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAudioPlayer(BuildContext context, FsNode node) {
    final p = context.palette;
    final totalMs = _duration.inMilliseconds;
    final posMs = _position.inMilliseconds.clamp(0, totalMs > 0 ? totalMs : 1);

    return Container(
      constraints: const BoxConstraints(maxWidth: 420),
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: p.surfaceContainerLow,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: p.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: p.primaryContainer.withValues(alpha: 0.2),
              shape: BoxShape.circle,
            ),
            child: Icon(Icons.graphic_eq_rounded, size: 38, color: p.primary),
          ),
          const SizedBox(height: 14),
          Text(
            node.name,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 14),
          if (kIsWeb) ...[
            SizedBox(
              height: 56,
              child: buildPlatformWebMediaView(
                uri: _streamUri!,
                isVideo: false,
                playbackRate: _playbackRate,
                onError: (msg) {
                  if (mounted) setState(() => _error = msg);
                },
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: TGramColors.darkError),
              ),
            ],
          ] else ...[
            Row(
              children: [
                Text(
                  Formatters.formatDuration(_position),
                  style: TGramTypography.mono(fontSize: 11),
                ),
                Expanded(
                  child: Slider(
                    value: totalMs > 0 ? posMs.toDouble() : 0.0,
                    max: totalMs > 0 ? totalMs.toDouble() : 1.0,
                    onChanged: totalMs > 0
                        ? (v) =>
                            _player?.seek(Duration(milliseconds: v.round()))
                        : null,
                  ),
                ),
                Text(
                  Formatters.formatDuration(_duration),
                  style: TGramTypography.mono(
                    fontSize: 11,
                    color: p.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                FilledButton(
                  onPressed: () => _player?.playOrPause(),
                  style: FilledButton.styleFrom(
                    backgroundColor: TGramColors.brandSky,
                    foregroundColor: Colors.white,
                    shape: const CircleBorder(),
                    padding: const EdgeInsets.all(14),
                  ),
                  child: Icon(
                    _isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    size: 26,
                  ),
                ),
                const SizedBox(width: 14),
                for (final rate in [1.0, 1.5, 2.0])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text('${rate}x'),
                      selected: _playbackRate == rate,
                      onSelected: (_) {
                        setState(() => _playbackRate = rate);
                        _player?.setRate(rate);
                      },
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _infoPlaceholder(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    final p = context.palette;
    return Container(
      constraints: const BoxConstraints(maxWidth: 420),
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: p.surfaceContainerLow,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: p.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 52, color: p.primary),
          const SizedBox(height: 12),
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: onAction,
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: Text(actionLabel),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildDetailsPanel(BuildContext context) {
    final p = context.palette;
    final node = _node;
    final sender = _senderInfo;
    final senderValue = sender == null
        ? (node.sourceTitle ?? 'Telegram')
        : (sender.username != null
            ? '${sender.displayName} (@${sender.username})'
            : sender.displayName);
    final sourceChat = sender?.chatTitle ?? node.sourceTitle ?? 'My Folders';
    return Container(
      color: p.surfaceContainerLow,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'FILE DETAILS',
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: p.onSurfaceVariant,
                  letterSpacing: 0.8,
                ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: p.surfaceContainer,
              borderRadius: BorderRadius.circular(14),
              border:
                  Border.all(color: p.outlineVariant.withValues(alpha: 0.5)),
            ),
            child: Column(
              children: [
                _metaRow(context, 'Sender', senderValue),
                const SizedBox(height: 8),
                _metaRow(context, 'Source', sourceChat),
                const SizedBox(height: 8),
                _metaRow(
                    context, 'Size', Formatters.formatBytes(node.sizeBytes)),
                const SizedBox(height: 8),
                _metaRow(
                    context,
                    node.isFolder ? 'Modified' : 'Uploaded',
                    Formatters.formatRelativeDate(node.displayTimestampMs)),
                const SizedBox(height: 8),
                _metaRow(
                    context, 'SHA-256', Formatters.shortSha(node.sha256)),
              ],
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () async {
              await ref
                  .read(workspaceProvider.notifier)
                  .toggleOfflinePin(node);
            },
            style: FilledButton.styleFrom(
              backgroundColor: TGramColors.brandSky,
              foregroundColor: Colors.white,
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(vertical: 12),
            ),
            icon: Icon(
              node.isOfflinePinned
                  ? Icons.offline_pin_rounded
                  : Icons.offline_pin_outlined,
              size: 18,
            ),
            label: Text(node.isOfflinePinned
                ? 'Pinned Offline'
                : 'Make Available Offline'),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _shareFile,
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(
                        color: p.outlineVariant.withValues(alpha: 0.6)),
                    shape: const StadiumBorder(),
                  ),
                  icon: const Icon(Icons.share_rounded, size: 16),
                  label: const Text('Share'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _saveAs,
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(
                        color: p.outlineVariant.withValues(alpha: 0.6)),
                    shape: const StadiumBorder(),
                  ),
                  icon: const Icon(Icons.download_rounded, size: 16),
                  label: const Text('Save As'),
                ),
              ),
            ],
          ),
          const Spacer(),
          FilledButton.icon(
            onPressed: _trashCurrent,
            style: FilledButton.styleFrom(
              backgroundColor: TGramColors.darkErrorContainer,
              foregroundColor: TGramColors.darkOnErrorContainer,
              shape: const StadiumBorder(),
              padding: const EdgeInsets.symmetric(vertical: 12),
            ),
            icon: const Icon(Icons.delete_outline_rounded, size: 18),
            label: const Text('Move to Trash'),
          ),
        ],
      ),
    );
  }

  Widget _metaRow(BuildContext context, String label, String value) {
    final p = context.palette;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        Flexible(
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TGramTypography.mono(
              fontSize: 12,
              color: p.primary,
            ),
          ),
        ),
      ],
    );
  }
}

class _DesktopStageArrowButton extends StatelessWidget {
  const _DesktopStageArrowButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
              child: Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: p.surfaceContainerLow.withValues(alpha: 0.8),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: p.outlineVariant.withValues(alpha: 0.55),
                  ),
                ),
                child: Icon(icon, size: 24),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PrevMediaIntent extends Intent {
  const _PrevMediaIntent();
}

class _NextMediaIntent extends Intent {
  const _NextMediaIntent();
}
