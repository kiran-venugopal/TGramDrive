import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Locale;

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tgramdrive/core/config/telegram_config.dart';
import 'package:tgramdrive/core/security/secure_store.dart';
import 'package:tgramdrive/core/utils/app_logger.dart';
import 'package:tgramdrive/core/utils/countries.dart';
import 'package:tgramdrive/core/utils/flood_wait.dart';
import 'package:tgramdrive/core/utils/formatters.dart';
import 'package:tgramdrive/data/db/local_database.dart';
import 'package:tgramdrive/data/models/fs_node.dart';
import 'package:tgramdrive/data/models/source_channel.dart';
import 'package:tgramdrive/data/models/sync_status.dart';
import 'package:tgramdrive/data/streaming/cache_manager.dart';
import 'package:tgramdrive/data/streaming/range_stream_server.dart';
import 'package:tgramdrive/data/sync/channel_indexer.dart';
import 'package:tgramdrive/data/sync/saved_messages_sync.dart';
import 'package:tgramdrive/data/tdlib/demo_telegram_gateway.dart';
import 'package:tgramdrive/data/tdlib/tdlib_media_selector.dart';
import 'package:tgramdrive/data/tdlib/telegram_gateway.dart';

void main() {
  group('Formatters & FloodWait', () {
    test('parses FLOOD_WAIT_X and retry after X', () {
      expect(FloodWaitException.parseSeconds('FLOOD_WAIT_42'), 42);
      expect(
        FloodWaitException.parseSeconds('Too Many Requests: retry after 17'),
        17,
      );
      expect(FloodWaitException.parseSeconds('PHONE_CODE_INVALID'), isNull);
    });

    test('detects country from locale and timezone fallback', () {
      final fromLocale = detectDefaultCountry(locale: const Locale('en', 'IN'));
      expect(fromLocale.isoCode, 'IN');
      expect(fromLocale.name, 'India');
      expect(fromLocale.dialCode, '+91');

      final fromTz = detectDefaultCountry(
        locale: const Locale('en'),
        timeZoneName: 'IST',
        timeZoneOffsetMinutes: 330,
      );
      expect(fromTz.isoCode, 'IN');

      final fromGbTz = detectDefaultCountry(
        locale: const Locale('en'),
        timeZoneName: 'Europe/London',
        timeZoneOffsetMinutes: 0,
      );
      expect(fromGbTz.isoCode, 'GB');
      expect(fromGbTz.dialCode, '+44');

      final americanSamoa = findCountryByIso('AS')!;
      expect(americanSamoa.cleanDialCode, '+1684');
    });

    test('selectTdlibMediaPreview selects medium-clarity preview vs small thumbnail', () {
      final photoMsg = {
        'content': {
          '@type': 'messagePhoto',
          'photo': {
            'minithumbnail': {'data': 'bWluaQ=='},
            'sizes': [
              {'type': 's', 'width': 100, 'height': 75, 'photo': {'id': 11}},
              {'type': 'm', 'width': 320, 'height': 240, 'photo': {'id': 12}},
              {'type': 'x', 'width': 800, 'height': 600, 'photo': {'id': 13}},
              {'type': 'y', 'width': 1280, 'height': 960, 'photo': {'id': 14}},
              {'type': 'w', 'width': 2560, 'height': 1920, 'photo': {'id': 15}},
            ],
          },
        },
      };

      final thumb = selectTdlibMediaPreview(photoMsg, variant: TdlibMediaVariant.thumbnail);
      expect(thumb.fileId, 12);
      expect(thumb.minithumbnailBase64, 'bWluaQ==');

      final preview = selectTdlibMediaPreview(photoMsg, variant: TdlibMediaVariant.preview);
      expect(preview.fileId, 14); // 1280px medium-large clarity, not 100px/320px or 2560px raw
      expect(preview.minithumbnailBase64, isNull);

      final smallDocMsg = {
        'content': {
          '@type': 'messageDocument',
          'document': {
            'minithumbnail': {'data': 'bWluaQ=='},
            'thumbnail': {'width': 120, 'height': 90, 'file': {'id': 21}},
          },
        },
      };
      expect(
        selectTdlibMediaPreview(smallDocMsg, variant: TdlibMediaVariant.preview).fileId,
        isNull,
      );

      final clearDocMsg = {
        'content': {
          '@type': 'messageDocument',
          'document': {
            'minithumbnail': {'data': 'bWluaQ=='},
            'thumbnail': {'width': 320, 'height': 240, 'file': {'id': 22}},
          },
        },
      };
      expect(
        selectTdlibMediaPreview(clearDocMsg, variant: TdlibMediaVariant.preview).fileId,
        22,
      );
    });

    test('validates node names and categorizes extensions', () {
      expect(Formatters.isValidNodeName('Tax 2026'), isTrue);
      expect(Formatters.isValidNodeName('bad/name'), isFalse);
      expect(Formatters.isValidNodeName('..'), isFalse);
      expect(
        Formatters.categorize('Q4_Tax_Summary.pdf', 'application/pdf'),
        FileCategory.document,
      );
      expect(
        Formatters.categorize('Keynote_Demo_4K.mov', 'video/quicktime'),
        FileCategory.video,
      );
      expect(
        Formatters.categorize('Server_Logs_Dec04.json', 'application/json'),
        FileCategory.code,
      );
    });
  });

  group('LocalDatabase SQLite WAL + FTS5 + Virtual FS', () {
    late LocalDatabase db;

    setUp(() {
      db = LocalDatabase.openInMemory();
      db.setMountedSources(const [
        SourceChannel(
          chatId: 777001,
          accessHash: 0,
          title: 'Saved Messages',
          sourceType: SourceType.savedMessages,
          canPost: true,
          canDelete: true,
        ),
        SourceChannel(
          chatId: -1002948102,
          accessHash: 2948102,
          title: 'Linux ISO Mirrors',
          sourceType: SourceType.channel,
          canPost: false,
          canDelete: false,
        ),
      ]);
    });

    tearDown(() {
      db.close();
    });

    test('creates nested folders, moves files O(1), and searches with FTS5', () {
      final work = db.createFolder(name: 'Work');
      final clients = db.createFolder(parentId: work.id, name: 'Clients');
      final file = db.upsertTelegramFile(
        sourceChatId: 777001,
        messageId: 101,
        name: 'Q4_Tax_Summary.pdf',
        mimeType: 'application/pdf',
        sizeBytes: 18400000,
      );

      db.moveNodes([file.id], clients.id);
      final inClients = db.listNodes(
        section: VirtualNavSection.myFolders,
        currentFolderId: clients.id,
      );
      expect(inClients.map((e) => e.id), contains(file.id));

      final tag = db.createTag('Tax', '#4D8EFF');
      db.toggleNodeTag(file.id, tag.id, true);
      db.updateNote(file.id, 'Annual filing receipt');

      final byName = db.searchNodes(const SearchFilterQuery(text: 'Tax_Sum'));
      expect(byName.length, 1);
      expect(byName.first.id, file.id);

      final byNote = db.searchNodes(const SearchFilterQuery(text: 'filing'));
      expect(byNote.length, 1);

      final byTag = db.searchNodes(SearchFilterQuery(tagId: tag.id));
      expect(byTag.length, 1);
    });

    test('soft deletes to Trash, restores, and copies virtual references', () {
      final folder = db.createFolder(name: 'Archive');
      final file = db.upsertTelegramFile(
        sourceChatId: 777001,
        messageId: 500,
        name: 'Deck.pptx',
        mimeType: 'application/vnd.ms-powerpoint',
        sizeBytes: 4200000,
      );
      db.moveNodes([file.id], folder.id);

      final copy = db.copyReference(file.id, folder.id);
      expect(copy.name, 'Deck (Copy).pptx');
      expect(copy.backingMessage?.messageId, 500);

      db.trashNodes([folder.id]);
      expect(
        db.listNodes(section: VirtualNavSection.trash).length,
        3, // folder + original file + copied reference
      );

      db.restoreNodes([folder.id]);
      expect(db.listNodes(section: VirtualNavSection.trash), isEmpty);
      expect(
        db.listNodes(
          section: VirtualNavSection.myFolders,
          currentFolderId: folder.id,
        ).length,
        2,
      );
    });

    test('snapshot export & diverged conflict merge preserves folders', () {
      db.createFolder(name: 'SharedFolder');
      db.setMeta('base_revision', db.revision.toString());

      // Device B snapshot with diverged folder using same name
      final dbB = LocalDatabase.openInMemory();
      dbB.setMountedSources(db.getMountedSources());
      dbB.createFolder(name: 'SharedFolder');
      final snapshot = dbB.exportCompressedSnapshot();
      dbB.close();

      // Local device A also makes an offline edit so revisions diverge
      db.createFolder(name: 'LocalOnlyFolder');
      db.mergeCompressedSnapshot(snapshot);

      final rootNames = db
          .listNodes(section: VirtualNavSection.myFolders)
          .map((n) => n.name)
          .toList();
      expect(rootNames, contains('SharedFolder'));
      expect(rootNames, contains('SharedFolder (Conflict Copy)'));
      expect(rootNames, contains('LocalOnlyFolder'));
    });

    test('Formatters rejects backslashes/control chars and sanitizes filenames', () {
      expect(Formatters.isValidNodeName(r'bad\name'), isFalse);
      expect(Formatters.isValidNodeName('bad\r\nname'), isFalse);
      expect(Formatters.isValidNodeName('bad\x00name'), isFalse);
      expect(Formatters.isValidNodeName('.'), isFalse);
      expect(Formatters.isValidNodeName('..'), isFalse);
      expect(Formatters.sanitizeFileName('../../etc/passwd'), 'passwd');
      expect(Formatters.sanitizeFileName(r'C:\Windows\foo:bar.txt'), 'foo_bar.txt');
      expect(Formatters.sanitizeFileName('..', fallback: 'safe'), 'safe');
      expect(Formatters.sanitizeFileName('bad\r\nname.pdf'), 'bad__name.pdf');
    });

    test('mergeCompressedSnapshot validates format, sanitizes node names, and prevents self-parent cycles', () {
      // Invalid format must be rejected
      final badPayload = const GZipEncoder().encode(
        utf8.encode(jsonEncode({'format': 'unexpected.v9', 'fs_nodes': []})),
      );
      expect(() => db.mergeCompressedSnapshot(badPayload), throwsFormatException);

      // Oversized gzip decompression must be rejected before exhausting memory
      final bigZeroes = List<int>.filled(
        LocalDatabase.maxSnapshotDecompressedBytes + 1024,
        0,
      );
      final gzipBomb = const GZipEncoder().encode(bigZeroes);
      expect(() => db.mergeCompressedSnapshot(gzipBomb), throwsA(anything));

      // Tampered snapshot with traversal node name and self-parenting ID is sanitized
      final tampered = const GZipEncoder().encode(
        utf8.encode(jsonEncode({
          'format': 'tgramdrive_index.v1',
          'revision': 5,
          'mounted_sources': [],
          'tags': [],
          'fs_nodes': [
            {
              'id': 'self_loop_1',
              'parent_id': 'self_loop_1',
              'name': '../../evil\r\nfolder',
              'is_folder': 1,
              'size_bytes': 0,
              'created_at': 1000,
              'updated_at': 1000,
            }
          ],
          'backing_messages': [],
          'node_tags': [],
        })),
      );
      db.mergeCompressedSnapshot(tampered);
      final node = db.getNodeById('self_loop_1');
      expect(node, isNotNull);
      expect(node!.parentId, isNull);
      expect(node.name, isNot(contains('..')));
      expect(node.name, isNot(contains('/')));
      expect(node.name, isNot(contains('\r')));
      expect(node.name, isNot(contains('\n')));
    });
  });

  group('SavedMessagesSync, ChannelIndexer, RangeStreamServer & CacheManager', () {
    late LocalDatabase db;
    late DemoTelegramGateway gateway;
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('tgramdrive_test_');
      db = LocalDatabase.openInMemory();
      db.setMountedSources(const [
        SourceChannel(
          chatId: 777001,
          accessHash: 0,
          title: 'Saved Messages',
          sourceType: SourceType.savedMessages,
          canPost: true,
          canDelete: true,
        ),
      ]);
      gateway = DemoTelegramGateway();
      await gateway.initialize(TelegramConfig.defaults);
      await gateway.submitPhoneNumber('+15552348910');
      await gateway.submitVerificationCode('12345');
    });

    tearDown(() async {
      db.close();
      await gateway.dispose();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('permission-gated Saved Messages sync & missing index resilience', () async {
      final sync = SavedMessagesSync(
        db: db,
        gateway: gateway,
        debounceDuration: const Duration(milliseconds: 50),
      );
      db.createFolder(name: 'Contracts');
      await sync.allowAndEnableCloudSync();

      expect(sync.currentStatus.mode, SyncMode.cloudSynced);
      final msgId = db.savedMsgIndexId;
      expect(msgId, isNotNull);

      // Simulate user deleting index file from Saved Messages in Telegram
      await gateway.deleteMessages(chatId: 777001, messageIds: [msgId!]);
      // Reset cached remote file in demo gateway by calling initialize again
      final sync2 = SavedMessagesSync(db: db, gateway: gateway);
      await sync2.initializeAndVerify(savedMessagesChatId: 777001);

      // Local folders remain intact!
      expect(
        db.listNodes(section: VirtualNavSection.myFolders).map((n) => n.name),
        contains('Contracts'),
      );

      // Restore re-uploads index cleanly
      await sync2.restoreToSavedMessages();
      expect(sync2.currentStatus.mode, SyncMode.cloudSynced);

      // Even if local saved_msg_index_id is stale/temporary, initializeAndVerify recovers
      // the actual index message in Saved Messages instead of flagging missingRemoteIndex.
      final realMsgId = db.savedMsgIndexId!;
      db.setMeta('saved_msg_index_id', '99999999');
      await sync2.initializeAndVerify(savedMessagesChatId: 777001);
      expect(sync2.currentStatus.mode, SyncMode.cloudSynced);
      expect(db.savedMsgIndexId, realMsgId);

      // Errors keep cloud sync toggle enabled and expose statusMessage
      final failingGw = _FailingUpsertGateway();
      await failingGw.initialize(TelegramConfig.defaults);
      final sync3 = SavedMessagesSync(db: db, gateway: failingGw);
      await sync3.pushNow(createIfMissing: true);
      expect(sync3.currentStatus.mode, SyncMode.error);
      expect(sync3.currentStatus.isCloudSyncEnabled, isTrue);
      expect(sync3.currentStatus.statusMessage, contains('upload failed'));

      failingGw.shouldFailUpsert = false;
      await sync3.pushNow(createIfMissing: true);
      expect(sync3.currentStatus.mode, SyncMode.cloudSynced);
      expect(sync3.currentStatus.statusMessage, isNull);

      sync.dispose();
      sync2.dispose();
      sync3.dispose();
      await failingGw.dispose();
    });

    test('ChannelIndexer scans mounted sources into local SQLite', () async {
      final sources = await gateway.fetchAvailableChannels();
      db.setMountedSources(sources.take(2).toList());
      final indexer = ChannelIndexer(db: db, gateway: gateway);
      await indexer.indexSources(db.getMountedSources());

      final all = db.listNodes(section: VirtualNavSection.allFiles);
      expect(all.length, greaterThanOrEqualTo(5));
      indexer.dispose();
    });

    test('ChannelIndexer continues past 1-message cache & uses media search filters', () async {
      final pagedGw = _PagedChannelGateway();
      const ch = SourceChannel(
        chatId: -100555555,
        accessHash: 1,
        title: 'Mixed Text & Media',
        sourceType: SourceType.channel,
        canPost: false,
        canDelete: false,
      );
      db.setMountedSources([ch]);
      final indexer = ChannelIndexer(db: db, gateway: pagedGw);
      await indexer.indexSources([ch]);

      final names = db
          .listNodes(
            section: VirtualNavSection.sources,
            sourceChatIdFilter: -100555555,
          )
          .map((n) => n.name)
          .toList();
      expect(names, containsAll(['Newest_Image.jpg', 'Deep_Archive.zip', 'Deep_Movie.mp4']));
      indexer.dispose();
      await pagedGw.dispose();
    });

    test('RangeStreamServer serves 206 Partial Content byte ranges', () async {
      final file = db.upsertTelegramFile(
        sourceChatId: 777001,
        messageId: 103,
        name: 'Architecture_Notes.md',
        mimeType: 'text/markdown',
        sizeBytes: 120,
      );
      final server = RangeStreamServer(gateway);
      await server.start();
      final uri = server.registerAndGetStreamUri(file);

      final client = HttpClient();
      final req = await client.getUrl(uri);
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-15');
      final res = await req.close();

      expect(res.statusCode, HttpStatus.partialContent);
      expect(res.headers.value(HttpHeaders.acceptRangesHeader), 'bytes');
      expect(res.headers.value(HttpHeaders.contentRangeHeader), 'bytes 0-15/120');
      expect(res.headers.value('x-content-type-options'), 'nosniff');
      expect(res.headers.value('content-security-policy'), 'sandbox');
      expect(res.headers.value(HttpHeaders.contentTypeHeader), 'application/octet-stream');
      expect(res.headers.value('content-disposition'), startsWith('attachment;'));
      final body = await res.fold<List<int>>([], (a, b) => a..addAll(b));
      expect(body.length, 16);

      // Missing/invalid token must be rejected with 403
      final badTokenReq = await client.getUrl(
        Uri.parse('http://127.0.0.1:${server.port}/stream/wrongtoken/${file.id}/file.md'),
      );
      final badTokenRes = await badTokenReq.close();
      expect(badTokenRes.statusCode, HttpStatus.forbidden);
      await badTokenRes.drain<void>();

      // Untrusted Host header (DNS rebinding) must be rejected with 403
      final badHostReq = await client.getUrl(uri);
      badHostReq.headers.set(HttpHeaders.hostHeader, 'evil.example.com');
      final badHostRes = await badHostReq.close();
      expect(badHostRes.statusCode, HttpStatus.forbidden);
      await badHostRes.drain<void>();

      // Out-of-bounds range must return 416
      final oobReq = await client.getUrl(uri);
      oobReq.headers.set(HttpHeaders.rangeHeader, 'bytes=500-600');
      final oobRes = await oobReq.close();
      expect(oobRes.statusCode, HttpStatus.requestedRangeNotSatisfiable);
      expect(oobRes.headers.value(HttpHeaders.contentRangeHeader), 'bytes */120');
      await oobRes.drain<void>();

      // Suffix range returns trailing bytes
      final suffixReq = await client.getUrl(uri);
      suffixReq.headers.set(HttpHeaders.rangeHeader, 'bytes=-10');
      final suffixRes = await suffixReq.close();
      expect(suffixRes.statusCode, HttpStatus.partialContent);
      expect(suffixRes.headers.value(HttpHeaders.contentRangeHeader), 'bytes 110-119/120');
      final suffixBody = await suffixRes.fold<List<int>>([], (a, b) => a..addAll(b));
      expect(suffixBody.length, 10);

      client.close(force: true);
      await server.stop();

      // Re-registering after stop before restart must fail
      expect(() => server.registerAndGetStreamUri(file), throwsStateError);
    });

    test('RangeStreamServer downgrades active HTML/SVG MIME types and sanitizes filenames', () async {
      final htmlFile = db.upsertTelegramFile(
        sourceChatId: 777001,
        messageId: 104,
        name: 'evil"\r\nX-Injected;name.html',
        mimeType: 'text/html',
        sizeBytes: 64,
      );
      final svgFile = db.upsertTelegramFile(
        sourceChatId: 777001,
        messageId: 105,
        name: 'vector.svg',
        mimeType: 'image/svg+xml',
        sizeBytes: 64,
      );
      final server = RangeStreamServer(gateway);
      await server.start();
      final client = HttpClient();

      for (final node in [htmlFile, svgFile]) {
        final uri = server.registerAndGetStreamUri(node);
        final req = await client.headUrl(uri);
        final res = await req.close();
        expect(res.statusCode, HttpStatus.ok);
        expect(res.headers.value(HttpHeaders.contentTypeHeader), 'application/octet-stream');
        expect(res.headers.value('content-disposition'), startsWith('attachment; filename="'));
        expect(res.headers.value('content-disposition'), isNot(contains('\r')));
        expect(res.headers.value('content-disposition'), isNot(contains('\n')));
        expect(res.headers.value('x-content-type-options'), 'nosniff');
        expect(res.headers.value('content-security-policy'), 'sandbox');
        await res.drain<void>();
      }

      client.close(force: true);
      await server.stop();
    });

    test('RangeStreamServer returns 502 without Content-Range and logs chunk errors', () async {
      final video = db.upsertTelegramFile(
        sourceChatId: 777001,
        messageId: 106,
        name: 'VID_test.mp4',
        mimeType: 'video/mp4',
        sizeBytes: 1024,
      );
      final chunkGw = _ChunkTestGateway()
        ..handler = (_, _, _) async =>
            throw Exception('File download has failed or was canceled');
      final server = RangeStreamServer(chunkGw);
      await server.start();
      final uri = server.registerAndGetStreamUri(video);
      final client = HttpClient();

      final beforeCount = AppLogger.instance.entries.length;
      final req = await client.getUrl(uri);
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-');
      final res = await req.close();
      await res.drain<void>();

      expect(res.statusCode, HttpStatus.badGateway);
      expect(res.headers.value(HttpHeaders.contentRangeHeader), isNull);
      expect(res.contentLength, 0);
      final newLogs = AppLogger.instance.entries.sublist(beforeCount);
      expect(
        newLogs.any((e) =>
            e.tag == 'StreamServer' &&
            e.message.contains('VID_test.mp4') &&
            e.message.contains('File download has failed or was canceled')),
        isTrue,
      );

      client.close(force: true);
      await server.stop();
      await chunkGw.dispose();
    });

    test('RangeStreamServer returns 502 on empty initial chunk for non-empty file', () async {
      final video = db.upsertTelegramFile(
        sourceChatId: 777001,
        messageId: 107,
        name: 'VID_empty.mp4',
        mimeType: 'video/mp4',
        sizeBytes: 1024,
      );
      final chunkGw = _ChunkTestGateway()..handler = (_, _, _) async => const [];
      final server = RangeStreamServer(chunkGw);
      await server.start();
      final uri = server.registerAndGetStreamUri(video);
      final client = HttpClient();

      final req = await client.getUrl(uri);
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-127');
      final res = await req.close();
      await res.drain<void>();

      expect(res.statusCode, HttpStatus.badGateway);
      expect(res.headers.value(HttpHeaders.contentRangeHeader), isNull);
      expect(res.contentLength, 0);

      client.close(force: true);
      await server.stop();
      await chunkGw.dispose();
    });

    test('RangeStreamServer streams unknown-size files with 200 chunked response', () async {
      final video = db.upsertTelegramFile(
        sourceChatId: 777001,
        messageId: 108,
        name: 'VID_unknown_size.mp4',
        mimeType: 'video/mp4',
        sizeBytes: 0,
      );
      final payload = List<int>.generate(64, (i) => i);
      final chunkGw = _ChunkTestGateway()
        ..handler = (_, offset, _) async => offset == 0 ? payload : const [];
      final server = RangeStreamServer(chunkGw);
      await server.start();
      final uri = server.registerAndGetStreamUri(video);
      final client = HttpClient();

      final req = await client.getUrl(uri);
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-');
      final res = await req.close();
      final body = await res.fold<List<int>>([], (a, b) => a..addAll(b));

      expect(res.statusCode, HttpStatus.ok);
      expect(body, payload);

      client.close(force: true);
      await server.stop();
      await chunkGw.dispose();
    });

    test('CacheManager evicts unpinned LRU entries while preserving offline pins', () async {
      final cm = CacheManager(
        db: db,
        gateway: gateway,
        cacheDir: tempDir,
        maxCacheBytes: 40, // tiny limit to force LRU eviction
      );
      final pinnedNode = db.upsertTelegramFile(
        sourceChatId: 777001,
        messageId: 103,
        name: 'Pinned.md',
        mimeType: 'text/markdown',
        sizeBytes: 100,
      );
      final unpinnedNode = db.upsertTelegramFile(
        sourceChatId: 777001,
        messageId: 102,
        name: 'Temp.json',
        mimeType: 'application/json',
        sizeBytes: 100,
      );

      final pinnedPath = await cm.ensureCached(pinnedNode, pinOffline: true);
      final unpinnedPath = await cm.ensureCached(unpinnedNode, pinOffline: false);

      expect(await File(pinnedPath).exists(), isTrue);
      expect(await File(unpinnedPath).exists(), isFalse); // evicted by LRU

      await cm.clearUnpinnedCache();
      expect(await File(pinnedPath).exists(), isTrue);
    });

    test('SecureStore isolates accounts and configs', () async {
      final store = SecureStore(MemorySecretStore());
      await store.upsertAccount(const SecureAccountRecord(
        userId: 1001,
        displayName: 'User One',
        phoneNumber: '+15550001111',
        isPremium: true,
        dcId: 2,
      ));
      expect(await store.getActiveUserId(), 1001);
      await store.saveSessionSecret(1001, 'secret_abc');
      expect(await store.readSessionSecret(1001), 'secret_abc');
      await store.removeAccount(1001);
      expect(await store.readSessionSecret(1001), isNull);
      expect(TelegramConfig.defaults.isValid, isFalse);
    });

    test('FlutterKeyValueSecretStore falls back when Keychain throws -34018', () async {
      final fallback = MemorySecretStore();
      final store = SecureStore(
        FlutterKeyValueSecretStore(_FailingFlutterSecureStorage(), fallback),
      );
      await store.upsertAccount(const SecureAccountRecord(
        userId: 2002,
        displayName: 'macOS User',
        phoneNumber: '+15550002222',
        isPremium: false,
        dcId: 2,
      ));
      expect(await store.getActiveUserId(), 2002);
      final accounts = await store.loadAccounts();
      expect(accounts.single.userId, 2002);
      await store.removeAccount(2002);
      expect(await store.getActiveUserId(), isNull);
    });

    test('Formatters categorizes and resolves MIME types for all video formats', () {
      const videoFiles = [
        ('movie.mp4', 'video/mp4'),
        ('episode.mkv', 'video/x-matroska'),
        ('clip.avi', 'video/x-msvideo'),
        ('stream.ts', 'video/mp2t'),
        ('bluray.m2ts', 'video/mp2t'),
        ('flash.flv', 'video/x-flv'),
        ('legacy.wmv', 'video/x-ms-wmv'),
        ('mobile.3gp', 'video/3gpp'),
        ('dvd.vob', 'video/mpeg'),
        ('real.rmvb', 'application/vnd.rn-realmedia-vbr'),
        ('web.webm', 'video/webm'),
        ('apple.mov', 'video/quicktime'),
      ];
      for (final (name, expectedMime) in videoFiles) {
        expect(
          Formatters.categorize(name, 'application/octet-stream'),
          FileCategory.video,
          reason: '$name should categorize as video',
        );
        expect(
          Formatters.resolveMediaMimeType(name, 'application/octet-stream'),
          expectedMime,
          reason: '$name should resolve MIME type',
        );
      }
    });

    test('fetchAvailableSourcesFromTdlib supports users, bots, groups, supergroups, channels, and Saved Messages', () async {
      final sources = await fetchAvailableSourcesFromTdlib(
        myUserId: 1001,
        send: (req) async {
          switch (req['@type']) {
            case 'loadChats':
              throw StateError('404 all loaded');
            case 'getChats':
              final listType = (req['chat_list'] as Map)['@type'];
              if (listType == 'chatListArchive') {
                return {'chat_ids': <int>[2002]};
              }
              return {'chat_ids': <int>[1001, 2001, 3001, -1004001, -1005001]};
            case 'getChat':
              final cid = req['chat_id'] as int;
              return switch (cid) {
                1001 => {
                    'id': 1001,
                    'title': 'Saved Messages',
                    'type': {'@type': 'chatTypePrivate', 'user_id': 1001},
                  },
                2001 => {
                    'id': 2001,
                    'title': 'Jordan Lee',
                    'type': {'@type': 'chatTypePrivate', 'user_id': 2001},
                    'permissions': {'can_send_documents': true},
                  },
                2002 => {
                    'id': 2002,
                    'title': 'ArchiveHelperBot',
                    'type': {'@type': 'chatTypePrivate', 'user_id': 2002},
                    'permissions': {'can_send_messages': true},
                  },
                3001 => {
                    'id': 3001,
                    'title': 'Family Chat',
                    'type': {'@type': 'chatTypeBasicGroup', 'basic_group_id': 31},
                    'permissions': {'can_send_documents': true},
                  },
                -1004001 => {
                    'id': -1004001,
                    'title': 'Movies Vault',
                    'type': {
                      '@type': 'chatTypeSupergroup',
                      'supergroup_id': 41,
                      'is_channel': true,
                    },
                  },
                _ => {
                    'id': -1005001,
                    'title': 'Design Team',
                    'type': {
                      '@type': 'chatTypeSupergroup',
                      'supergroup_id': 51,
                      'is_channel': false,
                    },
                    'permissions': {'can_send_messages': true},
                  },
              };
            case 'getUser':
              final uid = req['user_id'] as int;
              return {
                'id': uid,
                'first_name': uid == 2002 ? 'ArchiveHelperBot' : 'Jordan',
                'type': {
                  '@type': uid == 2002 ? 'userTypeBot' : 'userTypeRegular',
                },
              };
            case 'getBasicGroup':
              return {'id': 31, 'member_count': 6};
            case 'getSupergroup':
              final sgId = req['supergroup_id'] as int;
              return {
                'id': sgId,
                'member_count': sgId == 41 ? 1200 : 25,
                'status': {'@type': 'chatMemberStatusMember'},
              };
          }
          return const {};
        },
      );

      expect(sources.map((s) => s.sourceType).toList(), [
        SourceType.savedMessages,
        SourceType.privateChat,
        SourceType.group,
        SourceType.channel,
        SourceType.supergroup,
        SourceType.bot,
      ]);
      expect(sources.firstWhere((s) => s.chatId == 2002).title, 'ArchiveHelperBot');
      expect(sources.firstWhere((s) => s.chatId == 2001).canPost, isTrue);
    });

    test('upsertTelegramFile, displayTimestampMs, Recent, and date sort use actual Telegram upload date', () {
      final db = LocalDatabase.openInMemory();
      addTearDown(db.close);

      const source = SourceChannel(
        chatId: 777001,
        accessHash: 0,
        title: 'Saved Messages',
        sourceType: SourceType.savedMessages,
        canPost: true,
        canDelete: true,
      );
      db.setMountedSources([source]);

      final now = DateTime.now().millisecondsSinceEpoch;
      final sixtyDaysAgo = DateTime.now()
          .subtract(const Duration(days: 60))
          .millisecondsSinceEpoch;
      final twoDaysAgo = DateTime.now()
          .subtract(const Duration(days: 2))
          .millisecondsSinceEpoch;

      final oldFile = db.upsertTelegramFile(
        sourceChatId: 777001,
        messageId: 10,
        name: 'OldUpload.pdf',
        mimeType: 'application/pdf',
        sizeBytes: 1024,
        createdAt: sixtyDaysAgo,
      );
      final recentFile = db.upsertTelegramFile(
        sourceChatId: 777001,
        messageId: 11,
        name: 'RecentUpload.pdf',
        mimeType: 'application/pdf',
        sizeBytes: 1024,
        createdAt: twoDaysAgo,
      );

      expect(oldFile.createdAt, sixtyDaysAgo);
      expect(oldFile.updatedAt, sixtyDaysAgo);
      expect(oldFile.displayTimestampMs, sixtyDaysAgo);

      // Even if a file's updated_at is mutated (e.g. starred or legacy scan stamp),
      // displayTimestampMs, Recent, and date ordering still respect original upload time.
      db.db.execute(
        'UPDATE fs_nodes SET updated_at = ? WHERE id = ?',
        [now, oldFile.id],
      );
      final refreshedOld = db.getNodeById(oldFile.id)!;
      expect(refreshedOld.displayTimestampMs, sixtyDaysAgo);

      final recent = db.listNodes(section: VirtualNavSection.recent);
      expect(recent.map((n) => n.name), equals([recentFile.name]));

      final allByDate = db.listNodes(
        section: VirtualNavSection.allFiles,
        sortBy: FileSortField.updated,
        ascending: false,
      );
      expect(
        allByDate.map((n) => n.name).toList(),
        equals(['RecentUpload.pdf', 'OldUpload.pdf']),
      );
    });
  });
}

class _PagedChannelGateway extends DemoTelegramGateway {
  @override
  Future<ChannelHistoryPage> fetchChannelHistoryPage({
    required int chatId,
    int fromMessageId = 0,
    int limit = 100,
    String? searchFilterType,
  }) async {
    if (searchFilterType == null) {
      if (fromMessageId == 0) {
        return const ChannelHistoryPage(
          files: [],
          rawCount: 1,
          oldestRawMessageId: 5000,
        );
      }
      if (fromMessageId == 5000) {
        return const ChannelHistoryPage(
          files: [
            TelegramDiscoveredFile(
              chatId: -100555555,
              messageId: 4900,
              name: 'Newest_Image.jpg',
              mimeType: 'image/jpeg',
              sizeBytes: 120000,
              createdAtMs: 1700000000000,
            ),
          ],
          rawCount: 50,
          oldestRawMessageId: 4900,
        );
      }
      return const ChannelHistoryPage(files: [], rawCount: 0);
    }

    if (searchFilterType == 'searchMessagesFilterDocument' &&
        fromMessageId == 0) {
      return const ChannelHistoryPage(
        files: [
          TelegramDiscoveredFile(
            chatId: -100555555,
            messageId: 100,
            name: 'Deep_Archive.zip',
            mimeType: 'application/zip',
            sizeBytes: 4200000,
            createdAtMs: 1690000000000,
          ),
        ],
        rawCount: 1,
        oldestRawMessageId: 100,
      );
    }

    if (searchFilterType == 'searchMessagesFilterPhotoAndVideo' &&
        fromMessageId == 0) {
      return const ChannelHistoryPage(
        files: [
          TelegramDiscoveredFile(
            chatId: -100555555,
            messageId: 50,
            name: 'Deep_Movie.mp4',
            mimeType: 'video/mp4',
            sizeBytes: 98000000,
            createdAtMs: 1680000000000,
          ),
        ],
        rawCount: 1,
        oldestRawMessageId: 50,
      );
    }

    return const ChannelHistoryPage(files: [], rawCount: 0);
  }
}

class _FailingFlutterSecureStorage extends FlutterSecureStorage {
  const _FailingFlutterSecureStorage();

  Never _throwEntitlementError() => throw PlatformException(
        code: 'Unexpected security result code',
        message: 'Code: -34018, Message: A required entitlement isn\'t present.',
      );

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      _throwEntitlementError();

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      _throwEntitlementError();

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async =>
      _throwEntitlementError();
}

class _FailingUpsertGateway extends DemoTelegramGateway {
  bool shouldFailUpsert = true;

  @override
  Future<int> upsertSavedMessagesIndex({
    required List<int> gzipBytes,
    int? existingMessageId,
  }) async {
    if (shouldFailUpsert) {
      throw Exception('upload failed');
    }
    return super.upsertSavedMessagesIndex(
      gzipBytes: gzipBytes,
      existingMessageId: existingMessageId,
    );
  }
}

class _ChunkTestGateway extends DemoTelegramGateway {
  Future<List<int>> Function(int messageId, int offset, int count)? handler;

  @override
  Future<List<int>> readFileChunk({
    required int chatId,
    required int messageId,
    required int offset,
    required int count,
    String? telegramFileId,
  }) async {
    if (handler != null) {
      return await handler!(messageId, offset, count);
    }
    return super.readFileChunk(
      chatId: chatId,
      messageId: messageId,
      offset: offset,
      count: count,
      telegramFileId: telegramFileId,
    );
  }
}
