// TGramDrive Service Worker for zero-backend HTTP 206 Partial Content media streaming.
const STREAM_PREFIX = '/tgram_stream/';
const registeredStreams = new Map();

self.addEventListener('install', (event) => {
  self.skipWaiting();
});

self.addEventListener('activate', (event) => {
  event.waitUntil(self.clients.claim());
});

self.addEventListener('message', (event) => {
  const data = event.data;
  if (!data) return;
  if (data.type === 'register_stream') {
    registeredStreams.set(data.nodeId, {
      chatId: data.chatId,
      messageId: data.messageId,
      telegramFileId: data.telegramFileId,
      sizeBytes: data.sizeBytes,
      mimeType: data.mimeType || 'application/octet-stream',
    });
    if (event.ports && event.ports[0]) {
      event.ports[0].postMessage({ ok: true });
    }
  }
});

self.addEventListener('fetch', (event) => {
  const url = new URL(event.request.url);
  const idx = url.pathname.indexOf(STREAM_PREFIX);
  if (idx === -1) return;

  const rawPath = url.pathname.slice(idx + STREAM_PREFIX.length);
  const nodeId = decodeURIComponent(rawPath.split('/')[0]);
  event.respondWith(handleStreamRequest(event.request, nodeId));
});

async function resolveStreamMeta(nodeId) {
  const existing = registeredStreams.get(nodeId);
  if (existing) return existing;

  const allClients = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
  for (const client of allClients) {
    try {
      const meta = await new Promise((resolve) => {
        const channel = new MessageChannel();
        const timer = setTimeout(() => resolve(null), 1500);
        channel.port1.onmessage = (event) => {
          clearTimeout(timer);
          resolve(event.data && event.data.meta ? event.data.meta : null);
        };
        client.postMessage({ type: 'tgram_lookup_stream', nodeId }, [channel.port2]);
      });
      if (meta) {
        const stored = {
          chatId: meta.chatId,
          messageId: meta.messageId,
          telegramFileId: meta.telegramFileId,
          sizeBytes: meta.sizeBytes,
          mimeType: meta.mimeType || 'application/octet-stream',
        };
        registeredStreams.set(nodeId, stored);
        return stored;
      }
    } catch (_) {}
  }
  return null;
}

async function handleStreamRequest(request, nodeId) {
  const meta = await resolveStreamMeta(nodeId);
  if (!meta) {
    return new Response('Stream not registered', { status: 404 });
  }

  let totalSize = meta.sizeBytes || 0;
  const rangeHeader = request.headers.get('range');
  let start = 0;
  let end = totalSize > 0 ? totalSize - 1 : 1024 * 1024 - 1;
  let isPartial = false;

  if (rangeHeader && rangeHeader.startsWith('bytes=')) {
    isPartial = true;
    const spec = rangeHeader.slice(6).split(',')[0].trim();
    const parts = spec.split('-');
    const parsedStart = parts[0] !== '' ? parseInt(parts[0], 10) : NaN;
    const parsedEnd = parts[1] !== '' ? parseInt(parts[1], 10) : NaN;

    if (Number.isNaN(parsedStart) && !Number.isNaN(parsedEnd) && totalSize > 0) {
      start = Math.max(0, totalSize - parsedEnd);
      end = totalSize - 1;
    } else if (!Number.isNaN(parsedStart)) {
      start = Math.max(0, parsedStart);
      if (totalSize > 0 && start >= totalSize) {
        return new Response(null, {
          status: 416,
          headers: { 'Content-Range': `bytes */${totalSize}` },
        });
      }
      if (!Number.isNaN(parsedEnd)) {
        end = Math.min(
          start + 1024 * 1024 - 1,
          totalSize > 0 ? Math.min(parsedEnd, totalSize - 1) : parsedEnd
        );
      } else {
        end = totalSize > 0
          ? Math.min(start + 1024 * 1024 - 1, totalSize - 1)
          : start + 1024 * 1024 - 1;
      }
    }
  } else {
    end = totalSize > 0 ? Math.min(1024 * 1024 - 1, totalSize - 1) : 1024 * 1024 - 1;
  }

  const count = Math.max(1, end - start + 1);

  if (request.method === 'HEAD') {
    const headers = {
      'Accept-Ranges': 'bytes',
      'Content-Type': meta.mimeType,
    };
    if (totalSize > 0) {
      headers['Content-Length'] = String(totalSize);
    }
    return new Response(null, { status: 200, headers });
  }

  try {
    const result = await requestChunkFromClient(meta, start, count);
    const chunk = result.bytes;
    if (!chunk || chunk.byteLength === 0) {
      return new Response('Empty media chunk', { status: 500 });
    }
    if (result.totalSize && result.totalSize > totalSize) {
      totalSize = result.totalSize;
      meta.sizeBytes = totalSize;
    }
    const actualEnd = start + chunk.byteLength - 1;
    const effectiveTotal = totalSize > 0 ? Math.max(totalSize, actualEnd + 1) : actualEnd + 1;
    const headers = {
      'Accept-Ranges': 'bytes',
      'Content-Type': meta.mimeType,
      'Content-Length': String(chunk.byteLength),
      'Cache-Control': 'no-store',
    };
    if (isPartial) {
      headers['Content-Range'] = `bytes ${start}-${actualEnd}/${effectiveTotal}`;
    }
    return new Response(chunk, {
      status: isPartial ? 206 : 200,
      headers,
    });
  } catch (err) {
    const msg = String(err);
    const status = msg.includes('WEB_WASM_MEMORY_LIMIT') ? 413 : 500;
    return new Response(msg, { status });
  }
}

async function requestChunkFromClient(meta, offset, count) {
  const allClients = await self.clients.matchAll({ type: 'window', includeUncontrolled: true });
  if (!allClients || allClients.length === 0) {
    throw new Error('No active TGramDrive client window for streaming.');
  }
  const client = allClients[0];
  return new Promise((resolve, reject) => {
    const channel = new MessageChannel();
    const timer = setTimeout(() => reject(new Error('Chunk read timed out')), 30000);
    channel.port1.onmessage = (event) => {
      clearTimeout(timer);
      if (event.data && event.data.error) {
        reject(new Error(event.data.error));
      } else {
        resolve({
          bytes: event.data.bytes,
          totalSize: event.data.totalSize || 0,
        });
      }
    };
    client.postMessage(
      {
        type: 'tgram_read_chunk',
        chatId: meta.chatId,
        messageId: meta.messageId,
        telegramFileId: meta.telegramFileId,
        offset,
        count,
      },
      [channel.port2]
    );
  });
}
