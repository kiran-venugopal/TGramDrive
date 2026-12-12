// TGramDrive Web Bridge: tdweb WASM client, Service Worker chunk bridge,
// IndexedDB cache store, and browser Blob download helpers.
(function () {
  const clients = new Map();
  const pendingMessageSends = new Map(); // clientId -> Map<tempMsgId, {resolve, reject, timer}>
  const pendingFileDownloads = new Map(); // clientId -> Map<fileId, Set<{resolve, reject, timer}>>
  let nextClientId = 1;

  // Register Service Worker for zero-backend 206 Partial Content streaming
  if ('serviceWorker' in navigator) {
    navigator.serviceWorker.register('stream_sw.js').catch(() => {});
    navigator.serviceWorker.addEventListener('message', async (event) => {
      const msg = event.data;
      if (!msg || msg.type !== 'tgram_read_chunk') return;
      const port = event.ports && event.ports[0];
      if (!port) return;
      try {
        const client = clients.values().next().value;
        if (!client) throw new Error('TDLib web client not initialized');
        const bytes = await readChunkViaTdweb(
          client,
          msg.chatId,
          msg.messageId,
          msg.telegramFileId,
          msg.offset,
          msg.count
        );
        port.postMessage({ bytes }, [bytes.buffer]);
      } catch (err) {
        port.postMessage({ error: toReadableError(err).message });
      }
    });
  }

  function handleBridgeUpdate(clientId, update) {
    if (!update || typeof update !== 'object') return;

    if (update['@type'] === 'updateMessageSendSucceeded') {
      const map = pendingMessageSends.get(clientId);
      const oldId = update.old_message_id;
      if (map && map.has(oldId)) {
        const entry = map.get(oldId);
        map.delete(oldId);
        clearTimeout(entry.timer);
        entry.resolve(update.message);
      }
    } else if (update['@type'] === 'updateMessageSendFailed') {
      const map = pendingMessageSends.get(clientId);
      const oldId = update.old_message_id;
      if (map && map.has(oldId)) {
        const entry = map.get(oldId);
        map.delete(oldId);
        clearTimeout(entry.timer);
        entry.reject(
          new Error(update.error_message || `Send failed (${update.error_code || 500})`)
        );
      }
    } else if (update['@type'] === 'updateFile' && update.file) {
      const file = update.file;
      const map = pendingFileDownloads.get(clientId);
      if (map && map.has(file.id) && file.local && file.local.is_downloading_completed) {
        const waiters = map.get(file.id);
        map.delete(file.id);
        for (const w of waiters) {
          clearTimeout(w.timer);
          w.resolve(file);
        }
      }
    }
  }

  function awaitCommittedMessage(clientId, sentMsg, timeoutMs = 60000) {
    if (!sentMsg || !sentMsg.sending_state) {
      return Promise.resolve(sentMsg);
    }
    let map = pendingMessageSends.get(clientId);
    if (!map) {
      map = new Map();
      pendingMessageSends.set(clientId, map);
    }
    return new Promise((resolve, reject) => {
      const tempId = sentMsg.id;
      const timer = setTimeout(() => {
        map.delete(tempId);
        resolve(sentMsg);
      }, timeoutMs);
      map.set(tempId, { resolve, reject, timer });
    });
  }

  function waitForFileCompleted(clientId, fileId, timeoutMs = 45000) {
    let map = pendingFileDownloads.get(clientId);
    if (!map) {
      map = new Map();
      pendingFileDownloads.set(clientId, map);
    }
    let waiters = map.get(fileId);
    if (!waiters) {
      waiters = new Set();
      map.set(fileId, waiters);
    }
    return new Promise((resolve, reject) => {
      const entry = {
        resolve,
        reject,
        timer: setTimeout(() => {
          waiters.delete(entry);
          reject(new Error('File download timed out'));
        }, timeoutMs),
      };
      waiters.add(entry);
    });
  }

  async function extractBytesFromTdData(data) {
    if (!data) return new Uint8Array(0);
    if (data instanceof Uint8Array) return data;
    if (data instanceof ArrayBuffer) return new Uint8Array(data);
    if (data instanceof Blob || typeof data.arrayBuffer === 'function') {
      return new Uint8Array(await data.arrayBuffer());
    }
    if (ArrayBuffer.isView(data)) {
      return new Uint8Array(data.buffer, data.byteOffset, data.byteLength);
    }
    return new Uint8Array(0);
  }

  async function resolveTdFileId(client, chatId, messageId, knownFileId, forceRefresh = false) {
    if (!client._sessionFileIds) {
      client._sessionFileIds = new Map();
    }
    const cacheKey = `${chatId}:${messageId}`;
    if (!forceRefresh) {
      const cached = client._sessionFileIds.get(cacheKey);
      if (cached && cached > 0) return cached;
      const parsed = parseInt(knownFileId, 10);
      if (!Number.isNaN(parsed) && parsed > 0) {
        client._sessionFileIds.set(cacheKey, parsed);
        return parsed;
      }
    } else {
      client._sessionFileIds.delete(cacheKey);
    }

    const msg = await client.send({
      '@type': 'getMessage',
      chat_id: chatId,
      message_id: messageId,
    });
    const content = msg && msg.content ? msg.content : {};
    const sizes = content.photo && Array.isArray(content.photo.sizes) ? content.photo.sizes : [];
    let largestPhoto = sizes.length > 0 ? sizes[sizes.length - 1] : null;
    let maxPixels = -1;
    for (const s of sizes) {
      const pixels = ((s && s.width) || 0) * ((s && s.height) || 0);
      if (pixels >= maxPixels) {
        maxPixels = pixels;
        largestPhoto = s;
      }
    }
    const id =
      (content.document && content.document.document && content.document.document.id) ||
      (content.video && content.video.video && content.video.video.id) ||
      (content.audio && content.audio.audio && content.audio.audio.id) ||
      (content.animation && content.animation.animation && content.animation.animation.id) ||
      (content.voice_note && content.voice_note.voice && content.voice_note.voice.id) ||
      (content.video_note && content.video_note.video && content.video_note.video.id) ||
      (largestPhoto && largestPhoto.photo && largestPhoto.photo.id);
    if (!id) throw new Error('MESSAGE_ID_INVALID');
    client._sessionFileIds.set(cacheKey, id);
    return id;
  }

  async function ensureFileDownloaded(client, clientId, fileId, offset = 0, limit = 0) {
    const fileObj = await client.send({
      '@type': 'downloadFile',
      file_id: fileId,
      priority: 32,
      offset,
      limit,
      synchronous: true,
    });
    if (limit === 0 && fileObj && fileObj.local && !fileObj.local.is_downloading_completed) {
      await waitForFileCompleted(clientId, fileId).catch(() => fileObj);
    }
    return fileObj;
  }

  async function readChunkViaTdweb(client, chatId, messageId, knownFileId, offset, count) {
    const clientEntry = Array.from(clients.entries()).find(([, c]) => c === client);
    const clientId = clientEntry ? clientEntry[0] : 0;

    let fileId = await resolveTdFileId(client, chatId, messageId, knownFileId);
    const block = 4096;
    const alignedOffset = Math.floor(offset / block) * block;
    const delta = offset - alignedOffset;
    const alignedCount = Math.min(1024 * 1024, Math.ceil((delta + count) / block) * block);

    try {
      await ensureFileDownloaded(client, clientId, fileId, alignedOffset, alignedCount);
    } catch (_) {
      fileId = await resolveTdFileId(client, chatId, messageId, '', true);
      await ensureFileDownloaded(client, clientId, fileId, alignedOffset, alignedCount);
    }

    let part;
    try {
      part = await client.send({
        '@type': 'readFile',
        file_id: fileId,
        offset,
        count,
      });
    } catch (_) {
      fileId = await resolveTdFileId(client, chatId, messageId, '', true);
      await ensureFileDownloaded(client, clientId, fileId, alignedOffset, alignedCount);
      part = await client.send({
        '@type': 'readFile',
        file_id: fileId,
        offset,
        count,
      });
    }
    return await extractBytesFromTdData(part && part.data);
  }

  function toReadableError(err) {
    if (err instanceof Error) return err;
    if (err && typeof err === 'object') {
      const msg = err.message || err.error || JSON.stringify(err);
      const code = err.code ? ` (${err.code})` : '';
      return new Error(`${msg}${code}`);
    }
    return new Error(String(err));
  }

  function openCacheDb() {
    return new Promise((resolve, reject) => {
      const req = indexedDB.open('tgramdrive_web_cache', 1);
      req.onupgradeneeded = () => {
        const db = req.result;
        if (!db.objectStoreNames.contains('blobs')) {
          db.createObjectStore('blobs');
        }
      };
      req.onsuccess = () => resolve(req.result);
      req.onerror = () => reject(req.error);
    });
  }

  async function waitForSwController(timeoutMs = 800) {
    if (!('serviceWorker' in navigator)) return false;
    if (navigator.serviceWorker.controller) return true;
    try {
      await navigator.serviceWorker.ready;
    } catch (_) {
      return false;
    }
    if (navigator.serviceWorker.controller) return true;
    return new Promise((resolve) => {
      const timer = setTimeout(() => {
        navigator.serviceWorker.removeEventListener('controllerchange', onChange);
        resolve(Boolean(navigator.serviceWorker.controller));
      }, timeoutMs);
      function onChange() {
        clearTimeout(timer);
        navigator.serviceWorker.removeEventListener('controllerchange', onChange);
        resolve(Boolean(navigator.serviceWorker.controller));
      }
      navigator.serviceWorker.addEventListener('controllerchange', onChange);
    });
  }

  function triggerBestEffortSync(client) {
    try {
      if (client && typeof client.send === 'function') {
        client.send({ '@type': 'syncDb' }).catch(() => {});
      }
    } catch (_) {}
  }

  function closeChannelsOnUnload() {
    for (const [id, client] of clients.entries()) {
      clients.delete(id);
      pendingMessageSends.delete(id);
      pendingFileDownloads.delete(id);
      try {
        // Close BroadcastChannel synchronously without starting an async IDBFS sync
        // during page teardown (which can truncate td.binlog mid-write).
        if (client.channel && typeof client.channel.close === 'function') {
          client.channel.close();
        }
      } catch (_) {}
    }
  }

  function teardownInPageClients() {
    for (const [id, client] of clients.entries()) {
      clients.delete(id);
      pendingMessageSends.delete(id);
      pendingFileDownloads.delete(id);
      try {
        if (client.channel && typeof client.channel.close === 'function') {
          client.channel.close();
        }
        if (client.worker && typeof client.worker.terminate === 'function') {
          client.worker.terminate();
        }
      } catch (_) {}
    }
  }

  function deleteIndexedDb(name) {
    return new Promise((resolve) => {
      try {
        const timer = setTimeout(resolve, 2000);
        const req = indexedDB.deleteDatabase(name);
        req.onsuccess = () => { clearTimeout(timer); resolve(); };
        req.onerror = () => { clearTimeout(timer); resolve(); };
        req.onblocked = () => { clearTimeout(timer); resolve(); };
      } catch (_) {
        resolve();
      }
    });
  }

  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'hidden') {
      for (const client of clients.values()) {
        triggerBestEffortSync(client);
      }
    }
  });
  window.addEventListener('pagehide', closeChannelsOnUnload);
  window.addEventListener('beforeunload', closeChannelsOnUnload);

  window.TGramWebBridge = {
    createTdClient(onUpdateJson) {
      const TdClient =
        (window.tdweb && (window.tdweb.default || window.tdweb.TdClient)) ||
        window.tdweb;
      if (typeof TdClient !== 'function') {
        throw new Error('tdweb.js is not loaded.');
      }
      teardownInPageClients();
      const id = nextClientId++;
      const instance = new TdClient({
        instanceName: 'tgramdrive_tdlib',
        jsLogVerbosityLevel: 'warning',
        logVerbosityLevel: 1,
        useDatabase: true,
        onUpdate: (update) => {
          handleBridgeUpdate(id, update);
          try {
            let payload = update;
            if (update && update['@type'] === 'updateFatalError') {
              const rawErr = update.error;
              const errStr =
                typeof rawErr === 'string'
                  ? rawErr
                  : toReadableError(rawErr).message;
              console.error('[TGramBridge] updateFatalError:', errStr);
              payload = { '@type': 'updateFatalError', error: errStr };
            }
            onUpdateJson(JSON.stringify(payload));
          } catch (_) {}
        },
      });
      clients.set(id, instance);
      return id;
    },

    async sendTdRequest(clientId, requestJson) {
      const client = clients.get(clientId);
      if (!client) {
        return JSON.stringify({
          '@type': 'error',
          code: 500,
          message: 'TDLib web client not found',
        });
      }
      const req = JSON.parse(requestJson);
      try {
        const res = await client.send(req);
        return JSON.stringify(res || {});
      } catch (err) {
        if (err && typeof err === 'object' && err['@type'] === 'error') {
          return JSON.stringify(err);
        }
        const readable = toReadableError(err);
        return JSON.stringify({
          '@type': 'error',
          code: (err && err.code) || 500,
          message: readable.message || String(err),
        });
      }
    },

    async uploadBlobDocument(clientId, chatId, fileName, caption, uint8Bytes) {
      const client = clients.get(clientId);
      if (!client) throw new Error('TDLib web client not found');
      const blob = new Blob([uint8Bytes]);
      try {
        const sent = await client.send({
          '@type': 'sendMessage',
          chat_id: chatId,
          options: {
            '@type': 'messageSendOptions',
            disable_notification: true,
          },
          input_message_content: {
            '@type': 'inputMessageDocument',
            document: {
              '@type': 'inputFileBlob',
              data: blob,
              name: fileName,
            },
            disable_content_type_detection: true,
            caption: {
              '@type': 'formattedText',
              text: caption || fileName,
            },
          },
        });
        const committed = await awaitCommittedMessage(clientId, sent);
        return JSON.stringify(committed || sent || {});
      } catch (err) {
        if (err && typeof err === 'object' && err['@type'] === 'error') {
          return JSON.stringify(err);
        }
        throw toReadableError(err);
      }
    },

    async upsertIndexBlob(clientId, chatId, existingMessageId, uint8Bytes) {
      const client = clients.get(clientId);
      if (!client) throw new Error('TDLib web client not found');
      const blob = new Blob([uint8Bytes], { type: 'application/gzip' });
      const content = {
        '@type': 'inputMessageDocument',
        document: {
          '@type': 'inputFileBlob',
          data: blob,
          name: 'tgramdrive_index.v1.db.gz',
        },
        disable_content_type_detection: true,
        caption: {
          '@type': 'formattedText',
          text: '#tgramdrive_index v1 (do not delete to keep cross-device folder sync)',
        },
      };

      if (existingMessageId && existingMessageId > 0) {
        try {
          const edited = await client.send({
            '@type': 'editMessageMedia',
            chat_id: chatId,
            message_id: existingMessageId,
            input_message_content: content,
          });
          const committedEdit = await awaitCommittedMessage(clientId, edited);
          return (committedEdit && committedEdit.id) || edited.id;
        } catch (_) {}
      }

      try {
        const sent = await client.send({
          '@type': 'sendMessage',
          chat_id: chatId,
          options: {
            '@type': 'messageSendOptions',
            disable_notification: true,
          },
          input_message_content: content,
        });
        const committedSent = await awaitCommittedMessage(clientId, sent);
        return (committedSent && committedSent.id) || sent.id;
      } catch (err) {
        throw toReadableError(err);
      }
    },

    async downloadFileBytes(clientId, fileId) {
      const client = clients.get(clientId);
      if (!client) throw new Error('TDLib web client not found');
      try {
        const fileObj = await ensureFileDownloaded(client, clientId, fileId, 0, 0);

        // First try tdweb's FileManager.readFile (supports IndexedDB blobs & MEMFS seamlessly)
        try {
          const full = await client.send({
            '@type': 'readFile',
            file_id: fileId,
          });
          const bytes = await extractBytesFromTdData(full && full.data);
          if (bytes.byteLength > 0) {
            return bytes;
          }
        } catch (_) {}

        const total =
          (fileObj &&
            (fileObj.size ||
              fileObj.expected_size ||
              (fileObj.local && fileObj.local.downloaded_size))) ||
          0;
        if (total <= 0) return new Uint8Array(0);

        const out = new Uint8Array(total);
        let cursor = 0;
        const chunk = 512 * 1024;
        while (cursor < total) {
          const count = Math.min(chunk, total - cursor);
          const part = await client.send({
            '@type': 'readFile',
            file_id: fileId,
            offset: cursor,
            count,
          });
          const buf = await extractBytesFromTdData(part && part.data);
          if (buf.byteLength === 0) break;
          out.set(buf.subarray(0, total - cursor), cursor);
          cursor += buf.byteLength;
        }
        return cursor === total ? out : out.subarray(0, cursor);
      } catch (err) {
        throw toReadableError(err);
      }
    },

    async readChunkBytes(clientId, chatId, messageId, knownFileId, offset, count) {
      const client = clients.get(clientId);
      if (!client) throw new Error('TDLib web client not found');
      try {
        return await readChunkViaTdweb(client, chatId, messageId, knownFileId, offset, count);
      } catch (err) {
        throw toReadableError(err);
      }
    },

    async syncTdDatabase(clientId) {
      const client = clients.get(clientId);
      if (!client) return false;
      try {
        await client.send({ '@type': 'syncDb' });
        return true;
      } catch (_) {
        return false;
      }
    },

    async destroyTdClient(clientId) {
      const client = clients.get(clientId);
      clients.delete(clientId);
      pendingMessageSends.delete(clientId);
      pendingFileDownloads.delete(clientId);
      if (client) {
        try {
          await Promise.race([
            client.send({ '@type': 'close' }),
            new Promise((resolve) => setTimeout(resolve, 2000)),
          ]);
        } catch (_) {}
        try {
          if (client.channel && typeof client.channel.close === 'function') {
            client.channel.close();
          }
          if (client.worker && typeof client.worker.terminate === 'function') {
            client.worker.terminate();
          }
        } catch (_) {}
      }
    },

    async resetTdDatabase() {
      for (const [id, client] of clients.entries()) {
        clients.delete(id);
        pendingMessageSends.delete(id);
        pendingFileDownloads.delete(id);
        try {
          if (client.channel && typeof client.channel.close === 'function') {
            client.channel.close();
          }
          if (client.worker && typeof client.worker.terminate === 'function') {
            client.worker.terminate();
          }
        } catch (_) {}
      }
      await Promise.all([
        deleteIndexedDb('/tgramdrive_tdlib/dbfs'),
        deleteIndexedDb('tgramdrive_tdlib'),
      ]);
      if (typeof indexedDB.databases === 'function') {
        try {
          const dbs = await indexedDB.databases();
          const targets = dbs
            .map((d) => d && d.name)
            .filter((n) => typeof n === 'string' && n.includes('tgramdrive_tdlib'));
          await Promise.all(targets.map(deleteIndexedDb));
        } catch (_) {}
      }
    },

    async registerStream(nodeId, chatId, messageId, telegramFileId, sizeBytes, mimeType) {
      const hasController = await waitForSwController();
      if (!hasController) return false;
      try {
        const reg = await navigator.serviceWorker.ready;
        const worker = navigator.serviceWorker.controller || (reg && reg.active);
        if (worker) {
          worker.postMessage({
            type: 'register_stream',
            nodeId,
            chatId,
            messageId,
            telegramFileId,
            sizeBytes,
            mimeType,
          });
          return true;
        }
      } catch (_) {}
      return false;
    },

    async putCacheBlob(key, uint8Bytes) {
      const db = await openCacheDb();
      return new Promise((resolve, reject) => {
        const tx = db.transaction('blobs', 'readwrite');
        tx.objectStore('blobs').put(uint8Bytes, key);
        tx.oncomplete = () => resolve(true);
        tx.onerror = () => reject(tx.error);
      });
    },

    async getCacheBlob(key) {
      const db = await openCacheDb();
      return new Promise((resolve, reject) => {
        const tx = db.transaction('blobs', 'readonly');
        const req = tx.objectStore('blobs').get(key);
        req.onsuccess = () => resolve(req.result || null);
        req.onerror = () => reject(req.error);
      });
    },

    async deleteCacheBlob(key) {
      const db = await openCacheDb();
      return new Promise((resolve, reject) => {
        const tx = db.transaction('blobs', 'readwrite');
        tx.objectStore('blobs').delete(key);
        tx.oncomplete = () => resolve(true);
        tx.onerror = () => reject(tx.error);
      });
    },

    createBlobUrl(uint8Bytes, mimeType) {
      const blob = new Blob([uint8Bytes], { type: mimeType || 'application/octet-stream' });
      return URL.createObjectURL(blob);
    },

    triggerBrowserDownload(fileName, uint8Bytes, mimeType) {
      const url = this.createBlobUrl(uint8Bytes, mimeType);
      const a = document.createElement('a');
      a.href = url;
      a.download = fileName || 'download';
      a.style.display = 'none';
      document.body.appendChild(a);
      a.click();
      setTimeout(() => {
        document.body.removeChild(a);
        URL.revokeObjectURL(url);
      }, 1000);
    },
  };
})();
