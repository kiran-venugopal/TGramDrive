import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../../core/utils/app_logger.dart';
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
  String? _accessToken;
  final Map<String, FsNode> _registeredNodes = {};

  int? get port => _server?.port;
  bool get isRunning => _server != null;

  static final Random _secureRandom = Random.secure();

  static String _generateAccessToken() {
    final bytes = List<int>.generate(24, (_) => _secureRandom.nextInt(256));
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  static bool _constantTimeEquals(String a, String b) {
    final aBytes = utf8.encode(a);
    final bBytes = utf8.encode(b);
    if (aBytes.length != bBytes.length) return false;
    var diff = 0;
    for (var i = 0; i < aBytes.length; i++) {
      diff |= aBytes[i] ^ bBytes[i];
    }
    return diff == 0;
  }

  static bool _isSafeInlineMimeType(String mimeType) {
    final base = mimeType.split(';').first.trim().toLowerCase();
    if (base.isEmpty) return false;
    if (base == 'image/svg+xml') return false;
    return base.startsWith('video/') ||
        base.startsWith('audio/') ||
        base.startsWith('image/') ||
        base == 'application/pdf' ||
        base == 'application/vnd.rn-realmedia-vbr' ||
        base == 'application/mxf';
  }

  static String _sanitizeDispositionFileName(String raw) {
    final cleaned = raw
        .replaceAll(RegExp(r'[\x00-\x1F\x7F"\\;/]'), '_')
        .trim();
    return cleaned.isEmpty ? 'file' : cleaned;
  }

  bool _isAllowedHost(HttpRequest request) {
    final hostHeader = request.headers.value(HttpHeaders.hostHeader);
    if (hostHeader == null || hostHeader.isEmpty) return false;
    final lower = hostHeader.trim().toLowerCase();
    final activePort = _server?.port;
    return lower == '127.0.0.1:$activePort' ||
        lower == 'localhost:$activePort' ||
        lower == '127.0.0.1' ||
        lower == 'localhost';
  }

  void _applyCommonHeaders(
    HttpResponse resp, {
    required String rawMimeType,
    required String fileName,
  }) {
    final safeInline = _isSafeInlineMimeType(rawMimeType);
    final effectiveMime =
        safeInline ? rawMimeType.split(';').first.trim() : 'application/octet-stream';
    final dispositionType = safeInline ? 'inline' : 'attachment';
    final safeName = _sanitizeDispositionFileName(fileName);

    resp.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    resp.headers.set(HttpHeaders.contentTypeHeader, effectiveMime);
    resp.headers.set(
      'Content-Disposition',
      '$dispositionType; filename="$safeName"',
    );
    resp.headers.set('X-Content-Type-Options', 'nosniff');
    resp.headers.set('Content-Security-Policy', 'sandbox');
    resp.headers.set('Referrer-Policy', 'no-referrer');
    resp.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
  }

  ({int start, int end, bool isPartial, bool unsatisfiable}) _parseRangeHeader(
    String? rangeHeader,
    int totalSize,
  ) {
    if (rangeHeader == null || !rangeHeader.startsWith('bytes=')) {
      return (
        start: 0,
        end: max(0, totalSize - 1),
        isPartial: false,
        unsatisfiable: false,
      );
    }
    if (totalSize <= 0) {
      return (start: 0, end: 0, isPartial: true, unsatisfiable: true);
    }
    final spec = rangeHeader.substring(6).split(',').first.trim();
    final parts = spec.split('-');
    if (parts.length != 2) {
      return (start: 0, end: 0, isPartial: true, unsatisfiable: true);
    }
    final startStr = parts[0].trim();
    final endStr = parts[1].trim();
    final parsedStart = startStr.isEmpty ? null : int.tryParse(startStr);
    final parsedEnd = endStr.isEmpty ? null : int.tryParse(endStr);

    if (startStr.isEmpty && parsedEnd != null && parsedEnd > 0) {
      final start = max(0, totalSize - parsedEnd);
      return (
        start: start,
        end: totalSize - 1,
        isPartial: true,
        unsatisfiable: false,
      );
    }
    if (parsedStart == null || parsedStart < 0 || parsedStart >= totalSize) {
      return (start: 0, end: 0, isPartial: true, unsatisfiable: true);
    }
    if (endStr.isNotEmpty && (parsedEnd == null || parsedEnd < parsedStart)) {
      return (start: 0, end: 0, isPartial: true, unsatisfiable: true);
    }
    final end = (parsedEnd ?? (totalSize - 1)).clamp(parsedStart, totalSize - 1);
    return (
      start: parsedStart,
      end: end,
      isPartial: true,
      unsatisfiable: false,
    );
  }

  Future<void> start() async {
    if (_server != null) return;
    _accessToken = _generateAccessToken();
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen(_handleRequest);
  }

  Uri registerAndGetStreamUri(FsNode node) {
    if (_server == null || _accessToken == null) {
      throw StateError(
          'RangeStreamServer must be started before registering nodes.');
    }
    _registeredNodes[node.id] = node;
    final encodedName = Uri.encodeComponent(node.name);
    return Uri.parse(
        'http://127.0.0.1:${_server!.port}/stream/$_accessToken/${Uri.encodeComponent(node.id)}/$encodedName');
  }

  Future<void> _handleRequest(HttpRequest request) async {
    if (!_isAllowedHost(request)) {
      request.response.statusCode = HttpStatus.forbidden;
      await request.response.close();
      return;
    }

    if (request.method != 'GET' && request.method != 'HEAD') {
      request.response.statusCode = HttpStatus.methodNotAllowed;
      await request.response.close();
      return;
    }

    final segments = request.uri.pathSegments;
    if (segments.length < 3 || segments.length > 4 || segments[0] != 'stream') {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    final expectedToken = _accessToken;
    if (expectedToken == null ||
        !_constantTimeEquals(segments[1], expectedToken)) {
      request.response.statusCode = HttpStatus.forbidden;
      await request.response.close();
      return;
    }

    final nodeId = segments[2];
    final node = _registeredNodes[nodeId];
    if (node == null || node.backingMessage == null) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    final mime = Formatters.resolveMediaMimeType(node.name, node.mimeType);
    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
    var headersSent = false;
    var cursor = 0;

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
      final resp = request.response;
      final unknownSizeOpenRequest = totalSize <= 0 &&
          (rangeHeader == null || rangeHeader.trim() == 'bytes=0-');

      int start = 0;
      int end = 0;
      bool isPartial = false;
      int contentLength = 0;

      if (!unknownSizeOpenRequest) {
        final range = _parseRangeHeader(rangeHeader, totalSize);
        if (range.unsatisfiable) {
          resp.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          resp.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$totalSize');
          await resp.close();
          return;
        }
        start = range.start;
        end = range.end;
        isPartial = range.isPartial;
        contentLength = totalSize == 0 ? 0 : (end - start + 1);
      }

      resp.bufferOutput = false;
      _applyCommonHeaders(resp, rawMimeType: mime, fileName: node.name);
      if (unknownSizeOpenRequest) {
        resp.statusCode = HttpStatus.ok;
      } else {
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
      }

      if (request.method == 'HEAD' || (!unknownSizeOpenRequest && contentLength == 0)) {
        headersSent = true;
        await resp.close();
        return;
      }

      var clientClosed = false;
      unawaited(resp.done.then(
        (_) => clientClosed = true,
        onError: (_) => clientClosed = true,
      ));

      const chunkSize = 512 * 1024; // 512 KB streaming chunks
      cursor = start;
      final bm = node.backingMessage!;
      while ((unknownSizeOpenRequest || cursor <= end) && !clientClosed) {
        final toRead = unknownSizeOpenRequest
            ? chunkSize
            : min(chunkSize, end - cursor + 1);
        final chunk = await _gateway.readFileChunk(
          chatId: bm.chatId,
          messageId: bm.messageId,
          offset: cursor,
          count: toRead,
          telegramFileId: bm.telegramFileId,
        );
        if (clientClosed) break;
        if (chunk.isEmpty) {
          if (!headersSent && !unknownSizeOpenRequest && contentLength > 0) {
            AppLogger.instance.warn(
              'StreamServer',
              'Empty initial chunk for "${node.name}" (offset=$cursor, totalSize=$totalSize, range=${rangeHeader ?? "none"})',
            );
            resp.statusCode = HttpStatus.badGateway;
            resp.headers.removeAll(HttpHeaders.contentRangeHeader);
            resp.headers.contentLength = 0;
            headersSent = true;
            await resp.close();
            return;
          }
          break;
        }
        headersSent = true;
        resp.add(chunk);
        await resp.flush();
        cursor += chunk.length;
      }
      if (!clientClosed) {
        headersSent = true;
        await resp.close();
      }
    } on MissingTelegramMessageException {
      onMissingMessage?.call(nodeId);
      AppLogger.instance.warn(
        'StreamServer',
        'Backing Telegram message missing for "${node.name}" (nodeId=$nodeId)',
      );
      if (!headersSent) {
        try {
          request.response.statusCode = HttpStatus.gone;
          request.response.headers.removeAll(HttpHeaders.contentRangeHeader);
          request.response.headers.contentLength = 0;
          await request.response.close();
        } catch (_) {}
      }
    } on SocketException {
      // Client (e.g. mpv during seek/probe) closed connection early — expected.
    } on HttpException {
      // Client closed connection early — expected during seeking.
    } catch (e, st) {
      AppLogger.instance.error(
        'StreamServer',
        'Stream failed for "${node.name}" (offset=$cursor, range=${rangeHeader ?? "none"}): $e',
        st,
      );
      if (!headersSent) {
        try {
          request.response.statusCode = HttpStatus.badGateway;
          request.response.headers.removeAll(HttpHeaders.contentRangeHeader);
          request.response.headers.contentLength = 0;
          await request.response.close();
        } catch (_) {}
      } else {
        try {
          await request.response.close();
        } catch (_) {}
      }
    }
  }

  Future<void> _serveLocalFile(
    HttpRequest request,
    File file,
    String mimeType,
    String fileName,
  ) async {
    final total = await file.length();
    final range = _parseRangeHeader(
      request.headers.value(HttpHeaders.rangeHeader),
      total,
    );
    final resp = request.response;

    if (range.unsatisfiable) {
      resp.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      resp.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$total');
      await resp.close();
      return;
    }

    final start = range.start;
    final end = range.end;
    final isPartial = range.isPartial;

    _applyCommonHeaders(resp, rawMimeType: mimeType, fileName: fileName);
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
    _registeredNodes.clear();
    _accessToken = null;
    await _server?.close(force: true);
    _server = null;
  }
}
