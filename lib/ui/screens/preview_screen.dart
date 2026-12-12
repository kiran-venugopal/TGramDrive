import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../app/router/app_providers.dart';
import '../../app/theme/tgram_colors.dart';
import '../../app/theme/tgram_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/fs_node.dart';
import '../../data/models/transfer_task.dart';
import '../widgets/file_icon_tile.dart';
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
  bool _loadingOriginal = false;
  int _loadToken = 0;
  String? _error;
  final Set<String> _clearedMissingIds = {};

  Player? _player;
  VideoController? _videoController;
  StreamSubscription<String>? _playerErrorSub;
  double _playbackRate = 1.0;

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
    _playerErrorSub = null;
    _player?.dispose();
    _player = null;
    _videoController = null;
  }

  Future<void> _loadCurrent({bool forceOriginal = false}) async {
    final token = ++_loadToken;
    _disposePlayer();
    setState(() {
      if (forceOriginal && _fileBytes != null) {
        _loadingOriginal = true;
      } else {
        _loading = true;
        _fileBytes = null;
        _textContent = null;
        _streamUri = null;
        _pdfStreamUri = null;
        _isPreviewVariant = false;
      }
      _error = null;
    });

    final node = _node;
    final ctrl = ref.read(workspaceProvider.notifier);
    final isPdf = Formatters.extensionOf(node.name) == 'pdf';

    try {
      if (node.category == FileCategory.video ||
          node.category == FileCategory.audio) {
        final server = ctrl.streamServer;
        if (server != null) {
          final uri = await server.registerAndGetStreamUri(node);
          if (!mounted || token != _loadToken) return;
          _streamUri = uri;
          if (!kIsWeb) {
            try {
              final player = Player();
              final videoCtrl = VideoController(player);
              _playerErrorSub = player.stream.error.listen((msg) {
                if (!mounted || token != _loadToken || msg.trim().isEmpty) {
                  return;
                }
                setState(() => _error = msg);
              });
              await player.open(Media(uri.toString()));
              if (!mounted || token != _loadToken) {
                await _playerErrorSub?.cancel();
                _playerErrorSub = null;
                player.dispose();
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
            _loadingOriginal = false;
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
              _loadingOriginal = false;
            });
            return;
          }
        }

        if (!forceOriginal && node.sizeBytes > 512 * 1024) {
          final preview = await ctrl.loadPreviewBytes(node);
          if (!mounted || token != _loadToken) return;
          if (preview != null && preview.isNotEmpty) {
            setState(() {
              _fileBytes = preview;
              _isPreviewVariant = true;
              _loading = false;
              _loadingOriginal = false;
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
              _loadingOriginal = false;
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
            _loadingOriginal = false;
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
              _loadingOriginal = false;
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
              _loadingOriginal = false;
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
        _loadingOriginal = false;
      });
    }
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

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDesktop = MediaQuery.sizeOf(context).width >= 900;
    final transfers =
        ref.watch(workspaceProvider.select((s) => s.transfers));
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

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _buildTopBar(context, activeDownload: activeDownload),
            if (activeDownload != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                child: ActiveTransferBar(transfers: [activeDownload]),
              ),
            Expanded(
              child: isDesktop
                  ? Row(
                      children: [
                        Expanded(child: _buildStage(context)),
                        VerticalDivider(width: 1, color: p.outlineVariant),
                        SizedBox(
                          width: 320,
                          child: _buildDetailsPanel(context),
                        ),
                      ],
                    )
                  : Column(
                      children: [
                        Expanded(child: _buildStage(context)),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: p.surfaceContainerLow,
                            border: Border(
                                top: BorderSide(color: p.outlineVariant)),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${Formatters.formatBytes(_node.sizeBytes)} • ${_node.sourceTitle ?? 'My Folders'}',
                                  style: TGramTypography.mono(
                                    fontSize: 12,
                                    color: p.onSurfaceVariant,
                                  ),
                                ),
                              ),
                              IconButton(
                                onPressed: _shareFile,
                                icon: const Icon(Icons.share_rounded),
                              ),
                              FilledButton.icon(
                                onPressed:
                                    activeDownload != null ? null : _saveAs,
                                style: FilledButton.styleFrom(
                                  backgroundColor: TGramColors.darkPrimary,
                                  foregroundColor: Colors.white,
                                  shape: const StadiumBorder(),
                                ),
                                icon: activeDownload != null
                                    ? const SizedBox(
                                        width: 16,
                                        height: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const Icon(Icons.download_rounded,
                                        size: 18),
                                label: Text(
                                  activeDownload != null
                                      ? (activeDownload.totalBytes > 0
                                          ? '${activeDownload.percent}%'
                                          : 'Saving...')
                                      : 'Save As',
                                ),
                              ),
                            ],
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

  Widget _buildTopBar(
    BuildContext context, {
    TransferTask? activeDownload,
  }) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: p.surfaceContainerLowest,
        border: Border(bottom: BorderSide(color: p.outlineVariant)),
      ),
      child: Row(
        children: [
          OutlinedButton.icon(
            onPressed: () => Navigator.of(context).pop(),
            style: OutlinedButton.styleFrom(
              side: BorderSide(color: p.outlineVariant),
              shape: const StadiumBorder(),
            ),
            icon: const Icon(Icons.arrow_back_rounded, size: 18),
            label: const Text('Back to Files'),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                FileIconTile(node: _node, size: 28),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    _node.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          FilledButton.icon(
            onPressed: activeDownload != null ? null : _saveAs,
            style: FilledButton.styleFrom(
              backgroundColor: TGramColors.darkPrimary,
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
          ),
        ],
      ),
    );
  }

  Widget _buildStage(BuildContext context) {
    final p = context.palette;
    return Container(
      color: p.surfaceDim,
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          Expanded(
            child: Center(
              child: _loading
                  ? const CircularProgressIndicator()
                  : _buildPreviewContent(context),
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: p.surfaceContainer,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: p.outlineVariant),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      onPressed: _index > 0
                          ? () {
                              _index--;
                              _loadCurrent();
                            }
                          : null,
                      icon: const Icon(Icons.chevron_left_rounded),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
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
                          ? () {
                              _index++;
                              _loadCurrent();
                            }
                          : null,
                      icon: const Icon(Icons.chevron_right_rounded),
                    ),
                  ],
                ),
              ),
              if (!_loading && _isPreviewVariant && _pdfStreamUri == null)
                OutlinedButton.icon(
                  onPressed: _loadingOriginal
                      ? null
                      : () => _loadCurrent(forceOriginal: true),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: p.outlineVariant),
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                  ),
                  icon: _loadingOriginal
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.hd_outlined, size: 16),
                  label: Text(
                    _loadingOriginal
                        ? 'Loading original...'
                        : 'Load Original (${Formatters.formatBytes(_node.sizeBytes)})',
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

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
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: kIsWeb
                    ? buildPlatformWebMediaView(
                        uri: _streamUri!,
                        isVideo: true,
                        playbackRate: _playbackRate,
                        onError: (msg) {
                          if (mounted) setState(() => _error = msg);
                        },
                      )
                    : Video(controller: _videoController!),
              ),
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
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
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
            ],
          ),
        ],
      );
    }

    if (node.category == FileCategory.audio &&
        (kIsWeb ? _streamUri != null : _player != null)) {
      return Container(
        constraints: const BoxConstraints(maxWidth: 420),
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: p.surfaceContainer,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: p.outlineVariant),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.graphic_eq_rounded,
                size: 56, color: TGramColors.brandBlue),
            const SizedBox(height: 12),
            Text(node.name, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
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
              Text(
                'Streaming via $_streamUri',
                style: TGramTypography.mono(
                    fontSize: 11, color: p.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconButton.filled(
                    onPressed: () => _player?.playOrPause(),
                    icon: const Icon(Icons.play_arrow_rounded),
                  ),
                  const SizedBox(width: 12),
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

    if (node.category == FileCategory.image && _fileBytes != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: InteractiveViewer(
          minScale: 0.5,
          maxScale: 5.0,
          child: Image.memory(
            _fileBytes!,
            fit: BoxFit.contain,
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
      );
    }

    if (Formatters.extensionOf(node.name) == 'pdf') {
      if (_pdfStreamUri != null) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: PdfViewer.uri(
            _pdfStreamUri!,
            preferRangeAccess: true,
          ),
        );
      }
      if (_fileBytes != null) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(12),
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
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: p.outlineVariant),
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
        color: p.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.outlineVariant),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 52, color: TGramColors.brandBlue),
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
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: p.outlineVariant),
            ),
            child: Column(
              children: [
                _metaRow(context, 'Size', Formatters.formatBytes(node.sizeBytes)),
                const SizedBox(height: 8),
                _metaRow(context, 'Source', node.sourceTitle ?? 'My Folders'),
                const SizedBox(height: 8),
                _metaRow(context, 'Modified',
                    Formatters.formatRelativeDate(node.updatedAt)),
                const SizedBox(height: 8),
                _metaRow(context, 'SHA-256', Formatters.shortSha(node.sha256)),
              ],
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () async {
              await ref.read(workspaceProvider.notifier).toggleOfflinePin(node);
            },
            style: FilledButton.styleFrom(
              backgroundColor: TGramColors.darkPrimary,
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
            label: Text(
                node.isOfflinePinned ? 'Pinned Offline' : 'Make Available Offline'),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _shareFile,
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: p.outlineVariant),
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
                    side: BorderSide(color: p.outlineVariant),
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
            onPressed: () {
              ref.read(workspaceProvider.notifier).trashNodes([node.id]);
              Navigator.of(context).pop();
            },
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
              color: p.brandBlue,
            ),
          ),
        ),
      ],
    );
  }
}
