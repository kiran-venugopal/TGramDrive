import 'dart:js_interop';

import 'package:flutter/material.dart';
import 'package:web/web.dart' as web;

Widget buildPlatformWebMediaView({
  required Uri uri,
  required bool isVideo,
  required double playbackRate,
  void Function(String message)? onError,
}) {
  return _WebHtmlMediaPlayer(
    key: ValueKey('${uri.toString()}:$isVideo'),
    uri: uri,
    isVideo: isVideo,
    playbackRate: playbackRate,
    onError: onError,
  );
}

class _WebHtmlMediaPlayer extends StatefulWidget {
  const _WebHtmlMediaPlayer({
    super.key,
    required this.uri,
    required this.isVideo,
    required this.playbackRate,
    this.onError,
  });

  final Uri uri;
  final bool isVideo;
  final double playbackRate;
  final void Function(String message)? onError;

  @override
  State<_WebHtmlMediaPlayer> createState() => _WebHtmlMediaPlayerState();
}

class _WebHtmlMediaPlayerState extends State<_WebHtmlMediaPlayer> {
  web.HTMLMediaElement? _mediaEl;

  @override
  void didUpdateWidget(covariant _WebHtmlMediaPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playbackRate != widget.playbackRate && _mediaEl != null) {
      _mediaEl!.playbackRate = widget.playbackRate;
    }
  }

  @override
  void dispose() {
    final el = _mediaEl;
    if (el != null) {
      el.pause();
      el.removeAttribute('src');
      el.load();
      _mediaEl = null;
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tag = widget.isVideo ? 'video' : 'audio';
    return HtmlElementView.fromTagName(
      tagName: tag,
      onElementCreated: (Object element) {
        final media = element as web.HTMLMediaElement;
        _mediaEl = media;
        media.controls = true;
        media.preload = 'metadata';
        media.playbackRate = widget.playbackRate;
        media.style
          ..width = '100%'
          ..height = widget.isVideo ? '100%' : '54px'
          ..borderRadius = '16px'
          ..backgroundColor = '#0B0E15'
          ..objectFit = 'contain';
        if (widget.isVideo) {
          (media as web.HTMLVideoElement).playsInline = true;
        }
        media.addEventListener(
          'error',
          ((web.Event _) {
            final err = media.error;
            final detail = err?.message.isNotEmpty == true
                ? err!.message
                : 'This browser cannot decode this container/codec natively. Use native desktop/mobile app or Save As to play in VLC/TMPlayer.';
            widget.onError?.call(detail);
          }).toJS,
        );
        media.src = widget.uri.toString();
      },
    );
  }
}
