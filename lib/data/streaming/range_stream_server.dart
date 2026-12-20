import 'dart:async';
import 'dart:io';
import 'dart:math';

import '../../core/utils/formatters.dart';
import '../models/fs_node.dart';
import '../tdlib/telegram_gateway.dart';

/// Lightweight local loopback HTTP server (`127.0.0.1:<ephemeral_port>`) that
/// translates `Range: bytes=start-end` requests into MTProto chunk reads,
/// enabling instant video/audio scrubbing across all container formats (MP4,
/// MKV, AVI, MOV, WebM, TS, FLV, WMV, etc.) without downloading full files first (FR-6.2).
class RangeStreamServer {
  RangeStreamServer(this._gateway, {this.onMissingMessage});

  final TelegramGateway _gateway;
  final void Function(String nodeId)? onMissingMessage;

  HttpServer? _server;
  final Map<String, FsNode> _registeredNodes = {};

  int? get port => _server?.port;
  bool get isRunning => _server != null;

  Future<void> start() async {
    if (_server != null) return;
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen(_handleRequest);
  }

  Uri registerAndGetStreamUri(FsNode node) {
    if (_server == null) {
      throw StateError(
          'RangeStreamServer must be started before registering nodes.');
    }
    _registeredNodes[node.id] = node;
    final encodedName = Uri.encodeComponent(node.name);
    return Uri.parse(
        'http://127.0.0.1:${_server!.port}/stream/${node.id}/$encodedName');
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final segments = request.uri.pathSegments;
    if (segments.length < 2 || segments.length > 3 || segments[0] != 'stream') {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    final nodeId = segments[1];
    final node = _registeredNodes[nodeId];
    if (node == null || node.backingMessage == null) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    final mime = Formatters.resolveMediaMimeType(node.name, node.mimeType);

    try {
      // Fast path if file is already pinned/cached locally on disk
      if (node.localCachedPath != null) {
        final localFile = File(node.localCachedPath!);
        if (await localFile.exists()) {
          await _serveLocalFile(request, localFile, mime, node.name);
          return;
        }
      }

      final totalSize = node.sizeBytes;
      final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);

      int start = 0;
      int end = max(0, totalSize - 1);
      bool isPartial = false;

      if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
        isPartial = true;
        final spec = rangeHeader.substring(6).split(',').first.trim();
        final parts = spec.split('-');
        final parsedStart = int.tryParse(parts[0]);
        final parsedEnd = parts.length > 1 ? int.tryParse(parts[1]) : null;
        if (parsedStart != null) {
          start = parsedStart.clamp(0, max(0, totalSize - 1));
          end = (parsedEnd ?? (totalSize - 1))
              .clamp(start, max(0, totalSize - 1));
        }
      }

      final contentLength = totalSize == 0 ? 0 : (end - start + 1);
      final resp = request.response;
      resp.bufferOutput = false;
      resp.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      resp.headers.set(HttpHeaders.contentTypeHeader, mime);
      resp.headers.set(
        'Content-Disposition',
        'inline; filename="${node.name.replaceAll('"', '_')}"',
      );
      resp.headers.contentLength = contentLength;

      if (isPartial) {
        resp.statusCode = HttpStatus.partialContent;
        resp.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$end/$totalSize',
        );
      } else {
        resp.statusCode = HttpStatus.ok;
      }

      if (request.method == 'HEAD' || contentLength == 0) {
        await resp.close();
        return;
      }

      var clientClosed = false;
      unawaited(resp.done.then(
        (_) => clientClosed = true,
        onError: (_) => clientClosed = true,
      ));

      const chunkSize = 512 * 1024; // 512 KB streaming chunks
      var cursor = start;
      final bm = node.backingMessage!;
      while (cursor <= end && !clientClosed) {
        final toRead = min(chunkSize, end - cursor + 1);
        final chunk = await _gateway.readFileChunk(
          chatId: bm.chatId,
          messageId: bm.messageId,
          offset: cursor,
          count: toRead,
          telegramFileId: bm.telegramFileId,
        );
        if (chunk.isEmpty || clientClosed) break;
        resp.add(chunk);
        await resp.flush();
        cursor += chunk.length;
      }
      if (!clientClosed) {
        await resp.close();
      }
    } on MissingTelegramMessageException {
      onMissingMessage?.call(nodeId);
      try {
        request.response.statusCode = HttpStatus.gone;
        await request.response.close();
      } catch (_) {}
    } on SocketException {
      // Client (e.g. mpv during seek/probe) closed connection early — expected.
    } on HttpException {
      // Client closed connection early — expected during seeking.
    } catch (_) {
      try {
        request.response.statusCode = HttpStatus.internalServerError;
        await request.response.close();
      } catch (_) {}
    }
  }

  Future<void> _serveLocalFile(
    HttpRequest request,
    File file,
    String mimeType,
    String fileName,
  ) async {
    final total = await file.length();
    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
    int start = 0;
    int end = max(0, total - 1);
    bool isPartial = false;

    if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
      isPartial = true;
      final parts = rangeHeader.substring(6).split('-');
      start = (int.tryParse(parts[0]) ?? 0).clamp(0, max(0, total - 1));
      end = (parts.length > 1 ? int.tryParse(parts[1]) ?? end : end)
          .clamp(start, max(0, total - 1));
    }

    final resp = request.response;
    resp.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    resp.headers.set(HttpHeaders.contentTypeHeader, mimeType);
    resp.headers.set(
      'Content-Disposition',
      'inline; filename="${fileName.replaceAll('"', '_')}"',
    );
    resp.headers.contentLength = total == 0 ? 0 : (end - start + 1);
    if (isPartial) {
      resp.statusCode = HttpStatus.partialContent;
      resp.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$total');
    } else {
      resp.statusCode = HttpStatus.ok;
    }

    if (request.method == 'HEAD' || total == 0) {
      await resp.close();
      return;
    }
    await resp.addStream(file.openRead(start, end + 1));
    await resp.close();
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
  }
}
