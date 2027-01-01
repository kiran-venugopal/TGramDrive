import 'dart:async';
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

    test('deduplicates cross-device auto-indexed files while preserving copyReference and offline pins', () {
      // Device A and Device B independently auto-index the same Telegram message (777001, 9001).
      final fileA = db.upsertTelegramFile(
        sourceChatId: 777001,
        messageId: 9001,
        name: 'Quarterly.pdf',
        mimeType: 'application/pdf',
        sizeBytes: 2048,
        createdAt: 1000,
        bumpSyncRevision: false,
      );
      db.recordCacheEntry(
        nodeId: fileA.id,
        localPath: '/tmp/quarterly.pdf',
        sizeBytes: 2048,
        isPinned: true,
      );

      final dbB = LocalDatabase.openInMemory();
      addTearDown(dbB.close);
      dbB.setMountedSources(db.getMountedSources());
      final fileB = dbB.upsertTelegramFile(
        sourceChatId: 777001,
        messageId: 9001,
        name: 'Quarterly.pdf',
        mimeType: 'application/pdf',
        sizeBytes: 2048,
        createdAt: 1000,
        bumpSyncRevision: false,
      );
      expect(fileB.id, isNot(equals(fileA.id)));

      // Device B organizes its file into a folder and tags it.
      final work = dbB.createFolder(name: 'Work');
      dbB.moveNodes([fileB.id], work.id);
      final tag = dbB.createTag('Finance', '#4D8EFF');
      dbB.toggleNodeTag(fileB.id, tag.id, true);

      // Device B also creates an intentional same-folder Copy and a cross-folder Copy.
      final copySameFolder = dbB.copyReference(fileB.id, work.id);
      final archive = dbB.createFolder(name: 'Archive');
      final copyOtherFolder = dbB.copyReference(fileB.id, archive.id);

      // Device A merges Device B's snapshot:
      // - Wait: fileA (untouched root) must NOT duplicate fileB (in /Work) even though
      //   Device B also created intentional copies (verify exact-match case below too).
      // First test single-file cross-location merge on a second message (777001, 9002).
      final singleA = db.upsertTelegramFile(
        sourceChatId: 777001,
        messageId: 9002,
        name: 'Photo.jpg',
        mimeType: 'image/jpeg',
        sizeBytes: 4096,
        createdAt: 1000,
        bumpSyncRevision: false,
      );
      db.recordCacheEntry(
        nodeId: singleA.id,
        localPath: '/tmp/photo.jpg',
        sizeBytes: 4096,
        isPinned: true,
      );

      final singleB = dbB.upsertTelegramFile(
        sourceChatId: 777001,
        messageId: 9002,
        name: 'Photo.jpg',
        mimeType: 'image/jpeg',
        sizeBytes: 4096,
        createdAt: 1000,
        bumpSyncRevision: false,
      );
      dbB.moveNodes([singleB.id], work.id);
      dbB.toggleNodeTag(singleB.id, tag.id, true);

      // Device A merges snapshot from B:
      // - singleA (untouched root) folds into singleB (in /Work) with offline pin preserved.
      // - fileA (untouched root) folds into fileB (in /Work) with offline pin preserved,
      //   while copySameFolder and copyOtherFolder are also preserved (3 total for 9001).
      db.mergeCompressedSnapshot(dbB.exportCompressedSnapshot());

      final singleMatches = db
          .listNodes(section: VirtualNavSection.allFiles)
          .where((n) => n.backingMessage?.messageId == 9002)
          .toList();
      expect(singleMatches.length, 1);
      expect(singleMatches.first.id, singleB.id);
      expect(singleMatches.first.parentId, work.id);
      expect(singleMatches.first.tags.map((t) => t.name), contains('Finance'));
      expect(
        db.getCacheEntries().where((e) => e.nodeId == singleB.id && e.isPinned).length,
        1,
      );

      final copyMatches = db
          .listNodes(section: VirtualNavSection.allFiles)
          .where((n) => n.backingMessage?.messageId == 9001)
          .toList();
      expect(copyMatches.length, 3);
      expect(
        copyMatches.map((n) => n.id),
        unorderedEquals([fileB.id, copySameFolder.id, copyOtherFolder.id]),
      );
      expect(
        db.getCacheEntries().where((e) => e.nodeId == fileB.id && e.isPinned).length,
        1,
      );

      // Same-folder exact duplicate inside an older snapshot is also collapsed cleanly.
      final dbC = LocalDatabase.openInMemory();
      addTearDown(dbC.close);
      dbC.setMountedSources(db.getMountedSources());
      final dup1 = dbC.upsertTelegramFile(
        sourceChatId: 777001,
        messageId: 9003,
        name: 'Manual.pdf',
        mimeType: 'application/pdf',
        sizeBytes: 1024,
        createdAt: 1000,
      );
      final dup2Id = Formatters.newUuidV7();
      dbC.db.execute(
        '''
        INSERT INTO fs_nodes(
          id, parent_id, source_chat_id, name, is_folder, mime_type,
          size_bytes, is_starred, is_offline_pinned, is_trashed, created_at, updated_at
        ) VALUES (?, NULL, 777001, 'Manual.pdf', 0, 'application/pdf', 1024, 0, 0, 0, 1000, 1000)
        ''',
        [dup2Id],
      );
      dbC.db.execute(
        'INSERT INTO backing_messages(node_id, chat_id, message_id) VALUES (?, 777001, 9003)',
        [dup2Id],
      );
      // Intentional copy with " (Copy)" suffix must survive cleanup.
      final intentionalCopy = dbC.copyReference(dup1.id, null);

      final removed = dbC.deduplicateAutoIndexedFiles(rebuildFts: true);
      expect(removed, 1);
      final manualNodes = dbC
          .listNodes(section: VirtualNavSection.allFiles)
          .where((n) => n.backingMessage?.messageId == 9003)
          .toList();
      expect(manualNodes.length, 2);
      expect(manualNodes.map((n) => n.name), containsAll(['Manual.pdf', intentionalCopy.name]));
    });

    test('mergeCompressedSnapshot converges identical untouched duplicates to one ID and preserves orphaned guard', () {
      // Simulate both devices auto-indexing (777001, 8888) independently at root.
      final dbB = LocalDatabase.openInMemory();
      addTearDown(dbB.close);
      dbB.setMountedSources(db.getMountedSources());

      final nodeA = db.upsertTelegramFile(
        sourceChatId: 777001,
        messageId: 8888,
        name: 'Shared.pdf',
        mimeType: 'application/pdf',
        sizeBytes: 512,
        createdAt: 1000,
        bumpSyncRevision: false,
      );
      final nodeB = dbB.upsertTelegramFile(
        sourceChatId: 777001,
        messageId: 8888,
        name: 'Shared.pdf',
        mimeType: 'application/pdf',
        sizeBytes: 512,
        createdAt: 1000,
        bumpSyncRevision: false,
      );
      final expectedWinnerId =
          nodeA.id.compareTo(nodeB.id) < 0 ? nodeA.id : nodeB.id;

      final snapA = db.exportCompressedSnapshot();
      final snapB = dbB.exportCompressedSnapshot();

      db.mergeCompressedSnapshot(snapB);
      dbB.mergeCompressedSnapshot(snapA);

      final filesA = db.listNodes(section: VirtualNavSection.allFiles);
      final filesB = dbB.listNodes(section: VirtualNavSection.allFiles);
      expect(filesA.length, 1);
      expect(filesB.length, 1);
      expect(filesA.single.id, expectedWinnerId);
      expect(filesB.single.id, expectedWinnerId);

      // Guard against orphaned backing_messages row during upsertTelegramFile
      db.db.execute('PRAGMA foreign_keys = OFF;');
      db.db.execute(
        "INSERT INTO backing_messages(node_id, chat_id, message_id) VALUES ('orphan_id', 777001, 7777)",
      );
      db.db.execute('PRAGMA foreign_keys = ON;');
      final recovered = db.upsertTelegramFile(
        sourceChatId: 777001,
        messageId: 7777,
        name: 'Recovered.pdf',
        mimeType: 'application/pdf',
        sizeBytes: 256,
      );
      expect(recovered.name, 'Recovered.pdf');
    });

    test('mergeCompressedSnapshot preserves tags across chained duplicate remaps', () {
      // Local has L1 (star-less untouched root), while remote snapshot has two
      // exact duplicates R1 (loses to L1 via UUID tie-break or score) and R2
      // (starred, so beats L1), ensuring tags attached to R1 still reach R2.
      final localNode = db.upsertTelegramFile(
        sourceChatId: 777001,
        messageId: 9100,
        name: 'Chained.pdf',
        mimeType: 'application/pdf',
        sizeBytes: 1024,
        createdAt: 1000,
        bumpSyncRevision: false,
      );
      // Force R1 to lose to localNode by giving R1 a lexicographically larger ID
      // with identical untouched metadata, and R2 to win by being starred.
      final r1Id = 'zzzzzzzz-0000-7000-8000-000000000001';
      final r2Id = 'zzzzzzzz-0000-7000-8000-000000000002';
      final tagId = Formatters.newUuidV7();
      final remoteSnapshot = gzip.encode(
        utf8.encode(jsonEncode({
          'format': 'tgramdrive_index.v1',
          'revision': 5,
          'mounted_sources': const [],
          'tags': [
            {'id': tagId, 'name': 'Important', 'color_hex': '#FF0000'},
          ],
          'fs_nodes': [
            {
              'id': r1Id,
              'parent_id': null,
              'source_chat_id': 777001,
              'name': 'Chained.pdf',
              'is_folder': 0,
              'mime_type': 'application/pdf',
              'size_bytes': 1024,
              'is_starred': 0,
              'is_offline_pinned': 0,
              'is_trashed': 0,
              'created_at': 1000,
              'updated_at': 1000,
            },
            {
              'id': r2Id,
              'parent_id': null,
              'source_chat_id': 777001,
              'name': 'Chained.pdf',
              'is_folder': 0,
              'mime_type': 'application/pdf',
              'size_bytes': 1024,
              'is_starred': 1,
              'is_offline_pinned': 0,
              'is_trashed': 0,
              'created_at': 1001,
              'updated_at': 2000,
            },
          ],
          'backing_messages': [
            {'node_id': r1Id, 'chat_id': 777001, 'message_id': 9100},
            {'node_id': r2Id, 'chat_id': 777001, 'message_id': 9100},
          ],
          'node_tags': [
            {'node_id': r1Id, 'tag_id': tagId},
          ],
        })),
      );

      db.mergeCompressedSnapshot(remoteSnapshot);

      final matches = db
          .listNodes(section: VirtualNavSection.allFiles)
          .where((n) => n.backingMessage?.messageId == 9100)
          .toList();
      expect(matches.length, 1);
      expect(matches.single.id, r2Id);
      expect(matches.single.id, isNot(localNode.id));
      expect(matches.single.tags.map((t) => t.name), contains('Important'));
    });

    test('extractFileFromTdlibMessage ignores pending sending_state and sync index', () {
      final pendingDoc = <String, dynamic>{
        'id': 1048577,
        'date': 1700000000,
        'sending_state': {'@type': 'messageSendingStatePending'},
        'content': {
          '@type': 'messageDocument',
          'document': {
            'file_name': 'Uploading.mov',
            'mime_type': 'video/quicktime',
            'document': {'id': 55, 'size': 1024},
          },
        },
      };
      expect(extractFileFromTdlibMessage(777001, pendingDoc), isNull);

      final syncIndexDoc = <String, dynamic>{
        'id': 2097152,
        'date': 1700000000,
        'content': {
          '@type': 'messageDocument',
          'document': {
            'file_name': 'tgramdrive_index.v1.db.gz',
            'mime_type': 'application/gzip',
            'document': {'id': 56, 'size': 512},
          },
        },
      };
      expect(extractFileFromTdlibMessage(777001, syncIndexDoc), isNull);

      final committedDoc = <String, dynamic>{
        'id': 3145728,
        'date': 1700000000,
        'content': {
          '@type': 'messageDocument',
          'document': {
            'file_name': 'Report.pdf',
            'mime_type': 'application/pdf',
            'document': {'id': 57, 'size': 0, 'expected_size': 2048},
          },
        },
      };
      final parsed = extractFileFromTdlibMessage(777001, committedDoc);
      expect(parsed, isNotNull);
      expect(parsed!.messageId, 3145728);
      expect(parsed.sizeBytes, 2048);
    });

    test('TdlibSendCommitTracker resolves server message_id and rejects timeout when required', () async {
      final tracker = TdlibSendCommitTracker();

      // Resolves tempId -> server message id on updateMessageSendSucceeded
      final pendingSent = <String, dynamic>{
        'id': 111,
        'sending_state': {'@type': 'messageSendingStatePending'},
      };
      final future = tracker.awaitCommitted(
        pendingSent,
        timeout: const Duration(seconds: 5),
        requireCommitted: true,
      );
      tracker.onSendSucceeded(111, {'id': 2097152});
      final committed = await future;
      expect(committed['id'], 2097152);

      // Early commit before awaitCommitted still resolves server message id
      tracker.onSendSucceeded(222, {'id': 4194304});
      final earlyCommitted = await tracker.awaitCommitted(
        {
          'id': 222,
          'sending_state': {'@type': 'messageSendingStatePending'},
        },
        requireCommitted: true,
      );
      expect(earlyCommitted['id'], 4194304);

      // Timeout when requireCommitted=true throws instead of leaking tempId
      await expectLater(
        tracker.awaitCommitted(
          {
            'id': 333,
            'sending_state': {'@type': 'messageSendingStatePending'},
          },
          timeout: const Duration(milliseconds: 20),
          requireCommitted: true,
        ),
        throwsA(isA<TimeoutException>()),
      );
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

    test('pull-before-push merges remote edits without clobbering and clears pendingChanges after sync', () async {
      // Device A creates a folder, uploads initial index, then adds another file.
      final syncA = SavedMessagesSync(db: db, gateway: gateway);
      db.createFolder(name: 'DeviceAFolder');
      await syncA.allowAndEnableCloudSync();
      expect(syncA.currentStatus.pendingChanges, 0);
      expect(syncA.currentStatus.dirty, isFalse);

      // Device B starts from Device A's index.
      final dbB = LocalDatabase.openInMemory();
      addTearDown(dbB.close);
      final syncB = SavedMessagesSync(db: dbB, gateway: gateway);
      await syncB.initializeAndVerify(savedMessagesChatId: 777001);
      expect(syncB.currentStatus.pendingChanges, 0);
      expect(syncB.currentStatus.dirty, isFalse);

      // Device A adds a new file and pushes a newer revision to the SAME message ID.
      db.upsertTelegramFile(
        sourceChatId: 777001,
        messageId: 4242,
        name: 'FromDeviceA.pdf',
        mimeType: 'application/pdf',
        sizeBytes: 1024,
      );
      await syncA.pushNow();
      expect(syncA.currentStatus.pendingChanges, 0);
      expect(syncA.currentStatus.dirty, isFalse);
      final revAfterA = db.revision;

      // Device B edits a folder while stale (does not have FromDeviceA.pdf yet).
      dbB.createFolder(name: 'DeviceBFolder');
      expect(dbB.pendingRevisionCount, 1);

      // Device B pushes: MUST pull Device A's snapshot first so FromDeviceA.pdf is preserved.
      var remoteMergedCount = 0;
      final syncB2 = SavedMessagesSync(
        db: dbB,
        gateway: gateway,
        onRemoteMerged: () => remoteMergedCount++,
      );
      await syncB2.pushNow();
      expect(remoteMergedCount, greaterThanOrEqualTo(1));
      expect(syncB2.currentStatus.mode, SyncMode.cloudSynced);
      expect(syncB2.currentStatus.pendingChanges, 0);
      expect(syncB2.currentStatus.dirty, isFalse);
      expect(dbB.revision, greaterThan(revAfterA));

      // Device A pulls back: both folders and FromDeviceA.pdf exist with zero pending changes.
      await syncA.pushNow();
      expect(syncA.currentStatus.pendingChanges, 0);
      expect(syncA.currentStatus.dirty, isFalse);
      final rootFolderNames = db
          .listNodes(section: VirtualNavSection.myFolders)
          .where((n) => n.isFolder)
          .map((n) => n.name)
          .toList();
      expect(rootFolderNames, containsAll(['DeviceAFolder', 'DeviceBFolder']));
      expect(
        db.listNodes(section: VirtualNavSection.allFiles).map((n) => n.name),
        contains('FromDeviceA.pdf'),
      );

      // Re-running pushNow with no changes skips redundant upload.
      final countingGw = _CountingUpsertGateway(gateway);
      final syncNoOp = SavedMessagesSync(db: db, gateway: countingGw);
      await syncNoOp.pushNow();
      expect(countingGw.upsertCalls, 0);
      expect(syncNoOp.currentStatus.pendingChanges, 0);
      expect(syncNoOp.currentStatus.dirty, isFalse);

      syncA.dispose();
      syncB.dispose();
      syncB2.dispose();
      syncNoOp.dispose();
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

    test('unmounting a source hides its files, keeps folders at 0 files, stays unmounted across sync, and relinks from another source without duplicates', () async {
      const sourceA = SourceChannel(
        chatId: 777001,
        accessHash: 0,
        title: 'Saved Messages',
        sourceType: SourceType.savedMessages,
        canPost: true,
        canDelete: true,
      );
      const sourceB = SourceChannel(
        chatId: -1001829301,
        accessHash: 1829301,
        title: 'Design Assets Vault',
        sourceType: SourceType.channel,
        canPost: true,
        canDelete: true,
      );

      db.setMountedSources(const [sourceA, sourceB]);
      final movies = db.createFolder(name: 'Movies');
      final tag = db.createTag('4K', '#4D8EFF');

      final fileA = db.upsertTelegramFile(
        sourceChatId: sourceA.chatId,
        messageId: 101,
        telegramFileId: 'fid_a',
        telegramUniqueId: 'unique_inception',
        name: 'Inception.mp4',
        mimeType: 'video/mp4',
        sizeBytes: 5000000,
      );
      db.moveNodes([fileA.id], movies.id);
      db.toggleNodeTag(fileA.id, tag.id, true);
      db.updateNote(fileA.id, 'Director cut');

      final sync = SavedMessagesSync(db: db, gateway: gateway);
      addTearDown(sync.dispose);
      await sync.allowAndEnableCloudSync();

      // Unmount Source A (keep only Source B)
      db.setMountedSources(const [sourceB]);
      await sync.pushNow();

      // Verify Source A stays unmounted even after pull-before-push & fresh sync
      expect(db.getMountedSources().map((s) => s.chatId), equals([sourceB.chatId]));
      final moviesAfterUnmount = db
          .listNodes(section: VirtualNavSection.myFolders)
          .firstWhere((n) => n.id == movies.id);
      expect(moviesAfterUnmount.childCount, 0);
      expect(moviesAfterUnmount.sizeBytes, 0);
      expect(db.listNodes(section: VirtualNavSection.allFiles), isEmpty);
      expect(db.getLibraryStats().totalFiles, 0);

      // Fresh device pulling snapshot sees Source A unmounted and Movies with 0 files
      final freshDb = LocalDatabase.openInMemory();
      addTearDown(freshDb.close);
      final freshSync = SavedMessagesSync(db: freshDb, gateway: gateway);
      addTearDown(freshSync.dispose);
      await freshSync.initializeAndVerify(savedMessagesChatId: 777001);
      expect(
        freshDb.getMountedSources().map((s) => s.chatId),
        equals([sourceB.chatId]),
      );
      expect(freshDb.listNodes(section: VirtualNavSection.allFiles), isEmpty);

      // Now Source B indexes the exact same file (same telegramUniqueId)
      final gwB = _RelinkSourceGateway();
      addTearDown(gwB.dispose);
      final indexer = ChannelIndexer(db: db, gateway: gwB);
      addTearDown(indexer.dispose);
      await indexer.indexSources(const [sourceB]);

      // Background reference in "Movies" is relinked to Source B with 0 duplicates!
      final inMovies = db.listNodes(
        section: VirtualNavSection.myFolders,
        currentFolderId: movies.id,
      );
      expect(inMovies.length, 1);
      expect(inMovies.first.id, fileA.id);
      expect(inMovies.first.sourceChatId, sourceB.chatId);
      expect(inMovies.first.backingMessage?.messageId, 888);
      expect(inMovies.first.note, 'Director cut');
      expect(inMovies.first.tags.map((t) => t.name), contains('4K'));
      expect(db.listNodes(section: VirtualNavSection.allFiles).length, 1);

      // Re-indexing Source B stays idempotent (no duplicates)
      await indexer.indexSources(const [sourceB]);
      expect(db.listNodes(section: VirtualNavSection.allFiles).length, 1);
    });

    test('ChannelIndexer stops inserting files immediately when cancelled mid-page', () async {
      const sourceA = SourceChannel(
        chatId: -100777888,
        accessHash: 1,
        title: 'Slow Channel',
        sourceType: SourceType.channel,
        canPost: false,
        canDelete: false,
      );
      db.setMountedSources(const [sourceA]);

      final slowGw = _SlowCancellableGateway();
      addTearDown(slowGw.dispose);
      final indexer = ChannelIndexer(db: db, gateway: slowGw);
      addTearDown(indexer.dispose);

      final scanFuture = indexer.indexSources(const [sourceA]);
      await slowGw.pageRequested.future;

      // Unmount Source A and cancel indexer while fetchChannelHistoryPage is in flight
      db.setMountedSources(const []);
      indexer.cancel();
      slowGw.releasePage.complete();
      await scanFuture;

      expect(db.listNodes(section: VirtualNavSection.allFiles), isEmpty);
    });

    test('mergeCompressedSnapshot detects multiple folder and file name conflicts', () {
      db.createFolder(name: 'SharedDocs');
      db.upsertTelegramFile(
        sourceChatId: 777001,
        messageId: 10,
        name: 'Budget.pdf',
        mimeType: 'application/pdf',
        sizeBytes: 1000,
      );

      final dbB = LocalDatabase.openInMemory();
      addTearDown(dbB.close);
      dbB.setMountedSources(db.getMountedSources());
      dbB.createFolder(name: 'SharedDocs');
      dbB.upsertTelegramFile(
        sourceChatId: 777001,
        messageId: 20,
        name: 'Budget.pdf',
        mimeType: 'application/pdf',
        sizeBytes: 2000,
      );

      final conflicts = db.mergeCompressedSnapshot(dbB.exportCompressedSnapshot());
      expect(conflicts.length, 2);
      expect(
        conflicts.map((c) => c.originalName).toList(),
        unorderedEquals(['SharedDocs', 'Budget.pdf']),
      );
      expect(
        conflicts.firstWhere((c) => c.isFolder).resolvedName,
        'SharedDocs (Conflict Copy)',
      );
      expect(
        conflicts.firstWhere((c) => !c.isFolder).resolvedName,
        'Budget (Conflict Copy).pdf',
      );
    });

    test('extractFileFromTdlibMessage extracts remote.unique_id', () {
      final msg = <String, dynamic>{
        'id': 555,
        'date': 1700000000,
        'content': {
          '@type': 'messageDocument',
          'document': {
            'file_name': 'Spec.pdf',
            'mime_type': 'application/pdf',
            'document': {
              'id': 99,
              'size': 4096,
              'remote': {'id': 'BQAC_1', 'unique_id': 'AgAD_UNIQUE_99'},
            },
          },
        },
      };
      final parsed = extractFileFromTdlibMessage(777001, msg);
      expect(parsed, isNotNull);
      expect(parsed!.telegramUniqueId, 'AgAD_UNIQUE_99');
    });

    test('LocalDatabase.openForUser migrates legacy v1 schema without updated_at or telegram_unique_id', () async {
      final legacyDir = await Directory.systemTemp.createTemp('tgramdrive_legacy_db_');
      addTearDown(() async {
        if (await legacyDir.exists()) {
          await legacyDir.delete(recursive: true);
        }
      });

      // Seed a legacy DB file using the pre-migration schema (no updated_at / telegram_unique_id)
      final seedDb = await LocalDatabase.openForUser(
        baseDirPath: legacyDir.path,
        userId: 555001,
      );
      seedDb.db.execute('DROP INDEX IF EXISTS idx_backing_messages_unique;');
      seedDb.db.execute('ALTER TABLE mounted_sources DROP COLUMN updated_at;');
      seedDb.db.execute('ALTER TABLE backing_messages DROP COLUMN telegram_unique_id;');
      seedDb.close();

      // Re-opening must cleanly add updated_at, telegram_unique_id, and index without throwing
      final migratedDb = await LocalDatabase.openForUser(
        baseDirPath: legacyDir.path,
        userId: 555001,
      );
      addTearDown(migratedDb.close);
      expect(migratedDb.getMountedSources(onlyActive: false), isEmpty);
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

class _CountingUpsertGateway extends DemoTelegramGateway {
  _CountingUpsertGateway(this._delegate);

  final DemoTelegramGateway _delegate;
  int upsertCalls = 0;

  @override
  Future<SavedIndexRemoteFile?> findSavedMessagesIndex({
    int? knownMessageId,
  }) =>
      _delegate.findSavedMessagesIndex(knownMessageId: knownMessageId);

  @override
  Future<int> upsertSavedMessagesIndex({
    required List<int> gzipBytes,
    int? existingMessageId,
  }) {
    upsertCalls++;
    return _delegate.upsertSavedMessagesIndex(
      gzipBytes: gzipBytes,
      existingMessageId: existingMessageId,
    );
  }
}

class _RelinkSourceGateway extends DemoTelegramGateway {
  @override
  Future<ChannelHistoryPage> fetchChannelHistoryPage({
    required int chatId,
    int fromMessageId = 0,
    int limit = 100,
    String? searchFilterType,
  }) async {
    if (chatId == -1001829301 && searchFilterType == null && fromMessageId == 0) {
      return const ChannelHistoryPage(
        files: [
          TelegramDiscoveredFile(
            chatId: -1001829301,
            messageId: 888,
            name: 'Inception_Forwarded.mp4',
            mimeType: 'video/mp4',
            sizeBytes: 5000000,
            createdAtMs: 1700000000000,
            telegramFileId: 'fid_b',
            telegramUniqueId: 'unique_inception',
          ),
        ],
        rawCount: 1,
        oldestRawMessageId: 888,
      );
    }
    return const ChannelHistoryPage(files: [], rawCount: 0);
  }
}

class _SlowCancellableGateway extends DemoTelegramGateway {
  final Completer<void> pageRequested = Completer<void>();
  final Completer<void> releasePage = Completer<void>();

  @override
  Future<ChannelHistoryPage> fetchChannelHistoryPage({
    required int chatId,
    int fromMessageId = 0,
    int limit = 100,
    String? searchFilterType,
  }) async {
    if (!pageRequested.isCompleted) {
      pageRequested.complete();
    }
    await releasePage.future;
    return const ChannelHistoryPage(
      files: [
        TelegramDiscoveredFile(
          chatId: -100777888,
          messageId: 700,
          name: 'ShouldNotInsert.pdf',
          mimeType: 'application/pdf',
          sizeBytes: 1024,
          createdAtMs: 1700000000000,
        ),
      ],
      rawCount: 1,
      oldestRawMessageId: 700,
    );
  }
}
