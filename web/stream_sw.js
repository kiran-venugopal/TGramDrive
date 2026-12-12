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
  }
});

self.addEventListener('fetch', (event) => {
  const url = new URL(event.request.url);
  const idx = url.pathname.indexOf(STREAM_PREFIX);
  if (idx === -1) return;

  const nodeId = decodeURIComponent(url.pathname.slice(idx + STREAM_PREFIX.length));
  event.respondWith(handleStreamRequest(event.request, nodeId));
});

async function handleStreamRequest(request, nodeId) {
  const meta = registeredStreams.get(nodeId);
  if (!meta) {
    return new Response('Stream not registered', { status: 404 });
  }

  const totalSize = meta.sizeBytes || 0;
  const rangeHeader = request.headers.get('range');
  let start = 0;
  let end = Math.max(0, totalSize - 1);
  let isPartial = false;

  if (rangeHeader && rangeHeader.startsWith('bytes=')) {
    isPartial = true;
    const spec = rangeHeader.slice(6).split(',')[0].trim();
    const parts = spec.split('-');
    const parsedStart = parseInt(parts[0], 10);
    const parsedEnd = parts[1] ? parseInt(parts[1], 10) : NaN;
    if (!Number.isNaN(parsedStart)) {
      start = Math.max(0, Math.min(parsedStart, Math.max(0, totalSize - 1)));
    }
    if (!Number.isNaN(parsedEnd)) {
      end = Math.min(
        start + 1024 * 1024 - 1,
        Math.max(start, Math.min(parsedEnd, Math.max(0, totalSize - 1)))
      );
    } else {
      // Cap single range fetch to 1 MB for responsive video scrubbing
      end = Math.min(start + 1024 * 1024 - 1, Math.max(0, totalSize - 1));
    }
  } else {
    end = Math.min(1024 * 1024 - 1, Math.max(0, totalSize - 1));
  }

  const count = totalSize === 0 ? 0 : end - start + 1;
  const headers = {
    'Accept-Ranges': 'bytes',
    'Content-Type': meta.mimeType,
    'Content-Length': String(count),
  };
  if (isPartial) {
    headers['Content-Range'] = `bytes ${start}-${end}/${totalSize}`;
  }

  if (request.method === 'HEAD' || count === 0) {
    return new Response(null, { status: isPartial ? 206 : 200, headers });
  }

  try {
    const chunk = await requestChunkFromClient(meta, start, count);
    return new Response(chunk, {
      status: isPartial ? 206 : 200,
      headers: {
        ...headers,
        'Content-Length': String(chunk.byteLength),
      },
    });
  } catch (err) {
    return new Response(String(err), { status: 500 });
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
        resolve(event.data.bytes);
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
