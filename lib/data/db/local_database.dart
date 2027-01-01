import 'dart:convert';
import 'package:archive/archive.dart';
import 'package:sqlite3/common.dart';

import '../../core/utils/formatters.dart';
import '../models/fs_node.dart';
import '../models/source_channel.dart';
import '../models/tag_item.dart';
import 'db_opener.dart';
import 'schema.dart';

class SyncNameConflict {
  const SyncNameConflict({
    required this.nodeId,
    required this.originalName,
    required this.resolvedName,
    required this.parentId,
    required this.locationPath,
    required this.isFolder,
  });

  final String nodeId;
  final String originalName;
  final String resolvedName;
  final String? parentId;
  final String locationPath;
  final bool isFolder;
}

/// Local-first SQLite store using WAL mode (native) or IndexedDB Wasm VFS (web),
/// 5000ms busy timeout, and FTS5 full-text search. Isolated per Telegram `user_id`.
class LocalDatabase {
  LocalDatabase._(this.db, this._enableWal);

  final CommonDatabase db;
  final bool _enableWal;

  static const _effectiveDateExpr =
      'CASE WHEN n.is_folder = 1 THEN n.updated_at ELSE COALESCE(NULLIF(n.created_at, 0), n.updated_at) END';

  static const _activeSourceClause =
      '(n.is_folder = 1 OR n.source_chat_id IS NULL OR COALESCE(s.is_active, 0) = 1)';

  static Future<LocalDatabase> openForUser({
    String? baseDirPath,
    required int userId,
  }) async {
    final opened = await openPlatformDatabaseForUser(
      userId,
      overrideBaseDir: baseDirPath,
    );
    final instance = LocalDatabase._(opened.db, opened.enableWal);
    instance._configureAndMigrate();
    return instance;
  }

  static LocalDatabase openInMemory() {
    final db = openPlatformInMemoryDatabase();
    final instance = LocalDatabase._(db, false);
    instance._configureAndMigrate();
    return instance;
  }

  void _configureAndMigrate() {
    if (_enableWal) {
      db.execute('PRAGMA journal_mode = WAL;');
    }
    db.execute('PRAGMA foreign_keys = ON;');
    db.execute('PRAGMA busy_timeout = 5000;');
    db.execute(DbSchema.createTablesSql);
    _ensureColumn('mounted_sources', 'updated_at', 'INTEGER NOT NULL DEFAULT 0');
    _ensureColumn('backing_messages', 'telegram_unique_id', 'TEXT');
    db.execute(
      'CREATE INDEX IF NOT EXISTS idx_backing_messages_unique ON backing_messages(telegram_unique_id);',
    );
    db.execute(DbSchema.createFtsSql);

    if (getMeta('schema_version') == null) {
      setMeta('schema_version', DbSchema.currentSchemaVersion.toString());
    }
    if (getMeta('revision') == null) {
      setMeta('revision', '0');
    }
    if (getMeta('base_revision') == null) {
      setMeta('base_revision', '0');
    }
    if (getMeta('device_id') == null) {
      setMeta('device_id', Formatters.newUuidV7());
    }
    deduplicateAutoIndexedFiles(rebuildFts: true);
  }

  void _ensureColumn(String table, String column, String definition) {
    final cols = db.select('PRAGMA table_info($table)');
    final has = cols.any((r) => r['name'] == column);
    if (!has) {
      db.execute('ALTER TABLE $table ADD COLUMN $column $definition;');
    }
  }

  void close() {
    db.close();
  }

  T _inTransaction<T>(T Function() action) {
    db.execute('BEGIN IMMEDIATE;');
    try {
      final result = action();
      db.execute('COMMIT;');
      return result;
    } catch (e) {
      try {
        db.execute('ROLLBACK;');
      } catch (_) {}
      rethrow;
    }
  }

  // ---------------------------------------------------------------------------
  // Sync Meta
  // ---------------------------------------------------------------------------

  String? getMeta(String key) {
    final rows = db.select('SELECT value FROM sync_meta WHERE key = ?', [key]);
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  void setMeta(String key, String value) {
    db.execute(
      '''
      INSERT INTO sync_meta(key, value) VALUES(?, ?)
      ON CONFLICT(key) DO UPDATE SET value = excluded.value
      ''',
      [key, value],
    );
  }

  void deleteMeta(String key) {
    db.execute('DELETE FROM sync_meta WHERE key = ?', [key]);
  }

  int get revision => int.tryParse(getMeta('revision') ?? '0') ?? 0;
  int get baseRevision => int.tryParse(getMeta('base_revision') ?? '0') ?? 0;
  int get pendingRevisionCount {
    final diff = revision - baseRevision;
    return diff > 0 ? diff : 0;
  }

  bool get isCloudSyncEnabled => getMeta('cloud_sync_enabled') == 'true';
  bool get hasCompletedOnboarding =>
      getMeta('onboarding_completed') == 'true';

  int? get savedMsgIndexId =>
      int.tryParse(getMeta('saved_msg_index_id') ?? '');

  void bumpRevision() {
    final next = revision + 1;
    setMeta('revision', next.toString());
    setMeta('updated_at', DateTime.now().millisecondsSinceEpoch.toString());
  }

  // ---------------------------------------------------------------------------
  // Mounted Source Channels
  // ---------------------------------------------------------------------------

  List<SourceChannel> getMountedSources({bool onlyActive = true}) {
    final sql = onlyActive
        ? "SELECT * FROM mounted_sources WHERE is_active = 1 ORDER BY source_type = 'saved_messages' DESC, title COLLATE NOCASE"
        : "SELECT * FROM mounted_sources ORDER BY source_type = 'saved_messages' DESC, title COLLATE NOCASE";
    final rows = db.select(sql);
    return rows.map(_rowToSource).toList();
  }

  SourceChannel? getSource(int chatId) {
    final rows = db.select('SELECT * FROM mounted_sources WHERE chat_id = ?', [chatId]);
    if (rows.isEmpty) return null;
    return _rowToSource(rows.first);
  }

  void setMountedSources(List<SourceChannel> selected) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final selectedIds = selected.map((s) => s.chatId).toSet();
    _inTransaction(() {
      // Deactivate previously mounted channels that were unchecked while keeping
      // background file references (parent folders, tags, notes) intact so
      // re-mounting or discovering the same file in another source preserves placement.
      final existing = getMountedSources(onlyActive: false);
      for (final old in existing) {
        if (!selectedIds.contains(old.chatId) && old.isActive) {
          db.execute(
            'UPDATE mounted_sources SET is_active = 0, updated_at = ? WHERE chat_id = ?',
            [now, old.chatId],
          );
        }
      }
      for (final ch in selected) {
        db.execute(
          '''
          INSERT INTO mounted_sources(
            chat_id, access_hash, title, source_type, can_post, can_delete,
            member_count, file_count_hint, last_indexed_msg_id, is_active, added_at, updated_at
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 1, ?, ?)
          ON CONFLICT(chat_id) DO UPDATE SET
            access_hash = excluded.access_hash,
            title = excluded.title,
            source_type = excluded.source_type,
            can_post = excluded.can_post,
            can_delete = excluded.can_delete,
            member_count = excluded.member_count,
            file_count_hint = excluded.file_count_hint,
            is_active = 1,
            updated_at = excluded.updated_at
          ''',
          [
            ch.chatId,
            ch.accessHash,
            ch.title,
            ch.sourceType.dbValue,
            ch.canPost ? 1 : 0,
            ch.canDelete ? 1 : 0,
            ch.memberCount,
            ch.fileCountHint,
            ch.lastIndexedMsgId,
            ch.addedAt > 0 ? ch.addedAt : now,
            now,
          ],
        );
      }
      bumpRevision();
    });
    rebuildFtsIndex();
  }

  void updateLastIndexedMessageId(int chatId, int messageId) {
    db.execute(
      'UPDATE mounted_sources SET last_indexed_msg_id = ? WHERE chat_id = ? AND last_indexed_msg_id < ?',
      [messageId, chatId, messageId],
    );
  }

  SourceChannel _rowToSource(Row r) {
    return SourceChannel(
      chatId: r['chat_id'] as int,
      accessHash: r['access_hash'] as int,
      title: r['title'] as String,
      sourceType: SourceType.fromDb(r['source_type'] as String),
      canPost: (r['can_post'] as int) == 1,
      canDelete: (r['can_delete'] as int) == 1,
      memberCount: (r['member_count'] as int?) ?? 0,
      fileCountHint: (r['file_count_hint'] as int?) ?? 0,
      lastIndexedMsgId: (r['last_indexed_msg_id'] as int?) ?? 0,
      isActive: (r['is_active'] as int) == 1,
      addedAt: r['added_at'] as int,
    );
  }

  // ---------------------------------------------------------------------------
  // Filesystem CRUD (FR-4.1 through FR-4.5)
  // ---------------------------------------------------------------------------

  bool siblingNameExists({
    required String? parentId,
    required String name,
    String? excludeNodeId,
    bool onlyActiveSources = true,
  }) {
    return _findCollidingSibling(
          parentId: parentId,
          name: name,
          excludeNodeId: excludeNodeId,
          onlyActiveSources: onlyActiveSources,
        ) !=
        null;
  }

  ({String id, bool isFolder})? _findCollidingSibling({
    required String? parentId,
    required String name,
    String? excludeNodeId,
    bool onlyActiveSources = true,
  }) {
    final trimmed = name.trim();
    final rows = db.select(
      '''
      SELECT n.id, n.is_folder FROM fs_nodes n
      LEFT JOIN mounted_sources s ON n.source_chat_id = s.chat_id
      WHERE n.is_trashed = 0
        AND ${parentId == null ? 'n.parent_id IS NULL' : 'n.parent_id = ?'}
        AND LOWER(n.name) = LOWER(?)
        ${excludeNodeId != null ? 'AND n.id != ?' : ''}
        ${onlyActiveSources ? 'AND $_activeSourceClause' : ''}
      LIMIT 1
      ''',
      [
        ?parentId,
        trimmed,
        ?excludeNodeId,
      ],
    );
    if (rows.isEmpty) return null;
    return (
      id: rows.first['id'] as String,
      isFolder: (rows.first['is_folder'] as int? ?? 0) == 1,
    );
  }

  List<String> getSiblingNames({
    required String? parentId,
    Set<String> excludeNodeIds = const {},
  }) {
    final rows = db.select(
      '''
      SELECT n.id, n.name FROM fs_nodes n
      LEFT JOIN mounted_sources s ON n.source_chat_id = s.chat_id
      WHERE n.is_trashed = 0
        AND ${parentId == null ? 'n.parent_id IS NULL' : 'n.parent_id = ?'}
        AND $_activeSourceClause
      ''',
      [?parentId],
    );
    return [
      for (final r in rows)
        if (!excludeNodeIds.contains(r['id'] as String)) r['name'] as String,
    ];
  }

  String suggestNonConflictingName({
    required String? parentId,
    required String desiredName,
    required bool isFolder,
    String suffixLabel = 'Conflict Copy',
    Set<String> extraTakenLowerNames = const {},
    Set<String> excludeNodeIds = const {},
    bool numbered = false,
  }) {
    final taken = <String>{
      for (final existing in getSiblingNames(
        parentId: parentId,
        excludeNodeIds: excludeNodeIds,
      ))
        existing.toLowerCase(),
      ...extraTakenLowerNames,
    };
    final trimmed = desiredName.trim();
    if (!taken.contains(trimmed.toLowerCase())) return trimmed;

    final ext = isFolder ? '' : Formatters.extensionOf(trimmed);
    final base = ext.isEmpty
        ? trimmed
        : trimmed.substring(0, trimmed.length - ext.length - 1);

    var attempt = 1;
    while (true) {
      final suffix = numbered
          ? ' (${attempt + 1})'
          : (attempt == 1 ? ' ($suffixLabel)' : ' ($suffixLabel $attempt)');
      final candidate = ext.isEmpty ? '$base$suffix' : '$base$suffix.$ext';
      if (!taken.contains(candidate.toLowerCase())) return candidate;
      attempt++;
    }
  }

  FsNode createFolder({
    String? parentId,
    required String name,
    int? sourceChatId,
    String? note,
  }) {
    final trimmed = name.trim();
    if (!Formatters.isValidNodeName(trimmed)) {
      throw ArgumentError('Invalid folder name: "$name"');
    }
    if (siblingNameExists(parentId: parentId, name: trimmed)) {
      throw StateError('A folder or file named "$trimmed" already exists here.');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = Formatters.newUuidV7();
    _inTransaction(() {
      db.execute(
        '''
        INSERT INTO fs_nodes(
          id, parent_id, source_chat_id, name, is_folder, size_bytes,
          is_starred, is_offline_pinned, is_trashed, note, created_at, updated_at
        ) VALUES (?, ?, ?, ?, 1, 0, 0, 0, 0, ?, ?, ?)
        ''',
        [id, parentId, sourceChatId, trimmed, note, now, now],
      );
      _upsertFtsRow(id);
      bumpRevision();
    });
    return getNodeById(id)!;
  }

  /// Inserts or updates a file discovered by channel indexing or added by user.
  ///
  /// When [relinkUnmounted] is true (e.g. channel indexing or root uploads),
  /// checks for archived background file references from unmounted sources
  /// matching [telegramUniqueId], [sha256], or `(name, sizeBytes)` and relinks
  /// them in-place to the new source so their folder placement, tags, and notes
  /// are restored without creating duplicates.
  FsNode upsertTelegramFile({
    String? existingNodeId,
    String? parentId,
    required int sourceChatId,
    required int messageId,
    String? telegramFileId,
    String? telegramUniqueId,
    required String name,
    String? mimeType,
    required int sizeBytes,
    String? sha256,
    String? note,
    int? createdAt,
    bool bumpSyncRevision = true,
    bool relinkUnmounted = false,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final cleanUniqueId =
        telegramUniqueId != null && telegramUniqueId.trim().isNotEmpty
            ? telegramUniqueId.trim()
            : null;
    final cleanSha =
        sha256 != null && sha256.trim().isNotEmpty ? sha256.trim() : null;

    // Check if backing message already indexed to stay idempotent
    final existing = db.select(
      'SELECT node_id FROM backing_messages WHERE chat_id = ? AND message_id = ? LIMIT 1',
      [sourceChatId, messageId],
    );
    if (existing.isNotEmpty && existingNodeId == null) {
      final nodeId = existing.first['node_id'] as String;
      final existingNode = getNodeById(nodeId);
      if (existingNode != null) {
        if (cleanUniqueId != null &&
            existingNode.backingMessage?.telegramUniqueId == null) {
          db.execute(
            '''
            UPDATE backing_messages
            SET telegram_unique_id = COALESCE(telegram_unique_id, ?)
            WHERE node_id = ?
            ''',
            [cleanUniqueId, nodeId],
          );
        }
        return existingNode;
      }
      db.execute('DELETE FROM backing_messages WHERE node_id = ?', [nodeId]);
    }

    final safeName = Formatters.isValidNodeName(name)
        ? name.trim()
        : 'file_${messageId}_$now';

    if (existingNodeId == null && relinkUnmounted) {
      final relinked = _tryRelinkUnmountedReferences(
        newSourceChatId: sourceChatId,
        newMessageId: messageId,
        newFileId: telegramFileId,
        newUniqueId: cleanUniqueId,
        newSha256: cleanSha,
        newName: safeName,
        newSizeBytes: sizeBytes,
      );
      if (relinked != null) {
        return relinked;
      }
    }

    final id = existingNodeId ?? Formatters.newUuidV7();

    _inTransaction(() {
      db.execute(
        '''
        INSERT INTO fs_nodes(
          id, parent_id, source_chat_id, name, is_folder, mime_type,
          size_bytes, sha256, note, created_at, updated_at
        ) VALUES (?, ?, ?, ?, 0, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
          name = excluded.name,
          mime_type = excluded.mime_type,
          size_bytes = excluded.size_bytes,
          sha256 = COALESCE(excluded.sha256, fs_nodes.sha256),
          updated_at = excluded.updated_at
        ''',
        [
          id,
          parentId,
          sourceChatId,
          safeName,
          mimeType,
          sizeBytes,
          cleanSha,
          note,
          createdAt ?? now,
          createdAt ?? now,
        ],
      );
      db.execute(
        '''
        INSERT INTO backing_messages(
          node_id, chat_id, message_id, telegram_file_id, telegram_unique_id
        ) VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(node_id) DO UPDATE SET
          chat_id = excluded.chat_id,
          message_id = excluded.message_id,
          telegram_file_id = COALESCE(excluded.telegram_file_id, backing_messages.telegram_file_id),
          telegram_unique_id = COALESCE(excluded.telegram_unique_id, backing_messages.telegram_unique_id)
        ''',
        [id, sourceChatId, messageId, telegramFileId, cleanUniqueId],
      );
      _upsertFtsRow(id);
      if (bumpSyncRevision) {
        bumpRevision();
      }
    });
    return getNodeById(id)!;
  }

  FsNode? _tryRelinkUnmountedReferences({
    required int newSourceChatId,
    required int newMessageId,
    required String? newFileId,
    required String? newUniqueId,
    required String? newSha256,
    required String newName,
    required int newSizeBytes,
  }) {
    List<Row> matches = const [];

    const baseSelect = '''
      SELECT n.id, b.chat_id AS old_chat_id, b.message_id AS old_message_id
      FROM fs_nodes n
      INNER JOIN backing_messages b ON b.node_id = n.id
      LEFT JOIN mounted_sources s ON n.source_chat_id = s.chat_id
      WHERE n.is_folder = 0
        AND n.is_trashed = 0
        AND n.source_chat_id IS NOT NULL
        AND COALESCE(s.is_active, 0) = 0
    ''';

    if (newUniqueId != null) {
      matches = db.select(
        '''
        $baseSelect
          AND b.telegram_unique_id = ?
        ORDER BY (n.parent_id IS NOT NULL) DESC, n.updated_at DESC
        ''',
        [newUniqueId],
      );
    }

    if (matches.isEmpty && newSha256 != null) {
      matches = db.select(
        '''
        $baseSelect
          AND n.sha256 = ?
        ORDER BY (n.parent_id IS NOT NULL) DESC, n.updated_at DESC
        ''',
        [newSha256],
      );
    }

    if (matches.isEmpty && newSizeBytes > 0) {
      matches = db.select(
        '''
        $baseSelect
          AND LOWER(n.name) = LOWER(?)
          AND n.size_bytes = ?
        ORDER BY (n.parent_id IS NOT NULL) DESC, n.updated_at DESC
        ''',
        [newName, newSizeBytes],
      );
    }

    if (matches.isEmpty) return null;

    // Relink all unmounted references that shared the first matched old backing message
    // (preserving any copyReference entries across folders).
    final first = matches.first;
    final oldChatId = first['old_chat_id'] as int;
    final oldMsgId = first['old_message_id'] as int;
    final nodeIdsToRelink = <String>[
      for (final r in matches)
        if (r['old_chat_id'] == oldChatId && r['old_message_id'] == oldMsgId)
          r['id'] as String,
    ];
    if (nodeIdsToRelink.isEmpty) return null;

    final now = DateTime.now().millisecondsSinceEpoch;
    _inTransaction(() {
      for (final nodeId in nodeIdsToRelink) {
        db.execute(
          '''
          UPDATE fs_nodes
          SET source_chat_id = ?,
              sha256 = COALESCE(sha256, ?),
              is_missing_on_telegram = 0,
              updated_at = ?
          WHERE id = ?
          ''',
          [newSourceChatId, newSha256, now, nodeId],
        );
        db.execute(
          '''
          UPDATE backing_messages
          SET chat_id = ?,
              message_id = ?,
              telegram_file_id = COALESCE(?, telegram_file_id),
              telegram_unique_id = COALESCE(?, telegram_unique_id)
          WHERE node_id = ?
          ''',
          [newSourceChatId, newMessageId, newFileId, newUniqueId, nodeId],
        );
        _upsertFtsRow(nodeId);
      }
      bumpRevision();
    });
    return getNodeById(nodeIdsToRelink.first);
  }

  void renameNode(String nodeId, String newName) {
    final trimmed = newName.trim();
    if (!Formatters.isValidNodeName(trimmed)) {
      throw ArgumentError('Invalid name: "$newName"');
    }
    final node = getNodeById(nodeId);
    if (node == null) return;
    if (siblingNameExists(
      parentId: node.parentId,
      name: trimmed,
      excludeNodeId: nodeId,
    )) {
      throw StateError('An item named "$trimmed" already exists in this folder.');
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    _inTransaction(() {
      db.execute(
        'UPDATE fs_nodes SET name = ?, updated_at = ? WHERE id = ?',
        [trimmed, now, nodeId],
      );
      _upsertFtsRow(nodeId);
      bumpRevision();
    });
  }

  /// O(1) batch move inside a single atomic SQLite transaction (FR-4.3).
  void moveNodes(
    List<String> nodeIds,
    String? destinationFolderId, {
    Map<String, String>? renamedNames,
  }) {
    if (nodeIds.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    _inTransaction(() {
      for (final id in nodeIds) {
        if (id == destinationFolderId) continue;
        if (destinationFolderId != null && _isDescendant(destinationFolderId, id)) {
          throw StateError('Cannot move a folder into its own subfolder.');
        }
        final customName = renamedNames?[id]?.trim();
        if (customName != null && customName.isNotEmpty) {
          if (!Formatters.isValidNodeName(customName)) {
            throw ArgumentError('Invalid name: "$customName"');
          }
          db.execute(
            'UPDATE fs_nodes SET parent_id = ?, name = ?, updated_at = ? WHERE id = ?',
            [destinationFolderId, customName, now, id],
          );
          _upsertFtsRow(id);
        } else {
          db.execute(
            'UPDATE fs_nodes SET parent_id = ?, updated_at = ? WHERE id = ?',
            [destinationFolderId, now, id],
          );
        }
      }
      bumpRevision();
    });
  }

  bool _isDescendant(String candidateId, String ancestorId) {
    String? current = candidateId;
    var depth = 0;
    while (current != null && depth < 128) {
      if (current == ancestorId) return true;
      final rows = db.select(
        'SELECT parent_id FROM fs_nodes WHERE id = ?',
        [current],
      );
      if (rows.isEmpty) break;
      current = rows.first['parent_id'] as String?;
      depth++;
    }
    return false;
  }

  /// Copy / Reference: duplicates a virtual file entry pointing to the same Telegram message (FR-4.4).
  FsNode copyReference(String nodeId, String? destinationFolderId) {
    final original = getNodeById(nodeId);
    if (original == null || original.isFolder) {
      throw StateError('Only files can be referenced via Copy.');
    }
    var targetName = original.name;
    var attempt = 1;
    while (siblingNameExists(parentId: destinationFolderId, name: targetName)) {
      final ext = Formatters.extensionOf(original.name);
      final base = ext.isEmpty
          ? original.name
          : original.name.substring(0, original.name.length - ext.length - 1);
      final suffix = attempt == 1 ? ' (Copy)' : ' (Copy $attempt)';
      targetName = ext.isEmpty ? '$base$suffix' : '$base$suffix.$ext';
      attempt++;
    }

    final newId = Formatters.newUuidV7();
    final now = DateTime.now().millisecondsSinceEpoch;
    _inTransaction(() {
      db.execute(
        '''
        INSERT INTO fs_nodes(
          id, parent_id, source_chat_id, name, is_folder, mime_type,
          size_bytes, sha256, is_starred, is_offline_pinned, is_trashed,
          note, created_at, updated_at
        ) VALUES (?, ?, ?, ?, 0, ?, ?, ?, 0, 0, 0, ?, ?, ?)
        ''',
        [
          newId,
          destinationFolderId,
          original.sourceChatId,
          targetName,
          original.mimeType,
          original.sizeBytes,
          original.sha256,
          original.note,
          now,
          now,
        ],
      );
      if (original.backingMessage != null) {
        db.execute(
          '''
          INSERT INTO backing_messages(
            node_id, chat_id, message_id, telegram_file_id, telegram_unique_id
          ) VALUES (?, ?, ?, ?, ?)
          ''',
          [
            newId,
            original.backingMessage!.chatId,
            original.backingMessage!.messageId,
            original.backingMessage!.telegramFileId,
            original.backingMessage!.telegramUniqueId,
          ],
        );
      }
      _upsertFtsRow(newId);
      bumpRevision();
    });
    return getNodeById(newId)!;
  }

  void setStarred(String nodeId, bool starred) {
    final now = DateTime.now().millisecondsSinceEpoch;
    _inTransaction(() {
      db.execute(
        'UPDATE fs_nodes SET is_starred = ?, updated_at = ? WHERE id = ?',
        [starred ? 1 : 0, now, nodeId],
      );
      bumpRevision();
    });
  }

  void setOfflinePinned(String nodeId, bool pinned) {
    final now = DateTime.now().millisecondsSinceEpoch;
    _inTransaction(() {
      db.execute(
        'UPDATE fs_nodes SET is_offline_pinned = ?, updated_at = ? WHERE id = ?',
        [pinned ? 1 : 0, now, nodeId],
      );
      db.execute(
        'UPDATE local_cache_entries SET is_pinned = ? WHERE node_id = ?',
        [pinned ? 1 : 0, nodeId],
      );
      bumpRevision();
    });
  }

  void updateNote(String nodeId, String? note) {
    final now = DateTime.now().millisecondsSinceEpoch;
    _inTransaction(() {
      db.execute(
        'UPDATE fs_nodes SET note = ?, updated_at = ? WHERE id = ?',
        [note?.trim().isEmpty == true ? null : note?.trim(), now, nodeId],
      );
      _upsertFtsRow(nodeId);
      bumpRevision();
    });
  }

  void markMissingOnTelegram(String nodeId, bool missing) {
    _inTransaction(() {
      db.execute(
        'UPDATE fs_nodes SET is_missing_on_telegram = ? WHERE id = ?',
        [missing ? 1 : 0, nodeId],
      );
    });
  }

  void trashNodes(List<String> nodeIds) {
    if (nodeIds.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    _inTransaction(() {
      for (final id in nodeIds) {
        _trashSubtree(id, now);
      }
      bumpRevision();
    });
  }

  void _trashSubtree(String nodeId, int now) {
    db.execute(
      'UPDATE fs_nodes SET is_trashed = 1, trashed_at = ?, updated_at = ? WHERE id = ?',
      [now, now, nodeId],
    );
    final children = db.select(
      'SELECT id FROM fs_nodes WHERE parent_id = ?',
      [nodeId],
    );
    for (final row in children) {
      _trashSubtree(row['id'] as String, now);
    }
  }

  void restoreNodes(List<String> nodeIds) {
    if (nodeIds.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    _inTransaction(() {
      for (final id in nodeIds) {
        final node = getNodeById(id);
        if (node == null) continue;
        // Restore to original parent_id, or root if parent was purged or trashed
        String? targetParent = node.parentId;
        if (targetParent != null) {
          final parent = getNodeById(targetParent);
          if (parent == null || parent.isTrashed) {
            targetParent = null;
          }
        }
        db.execute(
          'UPDATE fs_nodes SET is_trashed = 0, trashed_at = NULL, parent_id = ?, updated_at = ? WHERE id = ?',
          [targetParent, now, id],
        );
        final children = db.select(
          'SELECT id FROM fs_nodes WHERE parent_id = ?',
          [id],
        );
        for (final child in children) {
          _restoreSubtree(child['id'] as String, now);
        }
      }
      bumpRevision();
    });
  }

  void _restoreSubtree(String nodeId, int now) {
    db.execute(
      'UPDATE fs_nodes SET is_trashed = 0, trashed_at = NULL, updated_at = ? WHERE id = ?',
      [now, nodeId],
    );
    final children = db.select(
      'SELECT id FROM fs_nodes WHERE parent_id = ?',
      [nodeId],
    );
    for (final child in children) {
      _restoreSubtree(child['id'] as String, now);
    }
  }

  void deleteForever(List<String> nodeIds) {
    if (nodeIds.isEmpty) return;
    _inTransaction(() {
      for (final id in nodeIds) {
        db.execute('DELETE FROM fs_nodes WHERE id = ?', [id]);
        db.execute('DELETE FROM fs_nodes_fts WHERE node_id = ?', [id]);
      }
      bumpRevision();
    });
  }

  void emptyTrash() {
    _inTransaction(() {
      final trashed = db.select('SELECT id FROM fs_nodes WHERE is_trashed = 1');
      for (final row in trashed) {
        db.execute(
          'DELETE FROM fs_nodes_fts WHERE node_id = ?',
          [row['id'] as String],
        );
      }
      db.execute('DELETE FROM fs_nodes WHERE is_trashed = 1');
      bumpRevision();
    });
  }

  // ---------------------------------------------------------------------------
  // Tags (FR-5.3)
  // ---------------------------------------------------------------------------

  List<TagItem> getAllTags() {
    final rows = db.select('SELECT * FROM tags ORDER BY name COLLATE NOCASE');
    return rows
        .map((r) => TagItem(
              id: r['id'] as String,
              name: r['name'] as String,
              colorHex: r['color_hex'] as String,
            ))
        .toList();
  }

  TagItem createTag(String name, String colorHex) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) throw ArgumentError('Tag name cannot be empty.');
    final id = Formatters.newUuidV7();
    _inTransaction(() {
      db.execute(
        'INSERT INTO tags(id, name, color_hex) VALUES (?, ?, ?)',
        [id, trimmed, colorHex],
      );
      bumpRevision();
    });
    return TagItem(id: id, name: trimmed, colorHex: colorHex);
  }

  void updateTag(String tagId, String name, String colorHex) {
    _inTransaction(() {
      db.execute(
        'UPDATE tags SET name = ?, color_hex = ? WHERE id = ?',
        [name.trim(), colorHex, tagId],
      );
      final affected = db.select(
        'SELECT node_id FROM node_tags WHERE tag_id = ?',
        [tagId],
      );
      for (final row in affected) {
        _upsertFtsRow(row['node_id'] as String);
      }
      bumpRevision();
    });
  }

  void deleteTag(String tagId) {
    _inTransaction(() {
      final affected = db.select(
        'SELECT node_id FROM node_tags WHERE tag_id = ?',
        [tagId],
      );
      db.execute('DELETE FROM tags WHERE id = ?', [tagId]);
      for (final row in affected) {
        _upsertFtsRow(row['node_id'] as String);
      }
      bumpRevision();
    });
  }

  void toggleNodeTag(String nodeId, String tagId, bool attach) {
    _inTransaction(() {
      if (attach) {
        db.execute(
          'INSERT OR IGNORE INTO node_tags(node_id, tag_id) VALUES (?, ?)',
          [nodeId, tagId],
        );
      } else {
        db.execute(
          'DELETE FROM node_tags WHERE node_id = ? AND tag_id = ?',
          [nodeId, tagId],
        );
      }
      _upsertFtsRow(nodeId);
      bumpRevision();
    });
  }

  // ---------------------------------------------------------------------------
  // Queries, FTS5 Search & Faceted Filtering (FR-5.1, FR-5.2)
  // ---------------------------------------------------------------------------

  FsNode? getNodeById(String id) {
    final rows = db.select(
      '''
      SELECT n.*, s.title AS source_title,
             b.chat_id AS bm_chat_id, b.message_id AS bm_message_id,
             b.telegram_file_id AS bm_file_id, b.telegram_unique_id AS bm_unique_id,
             c.local_path AS cache_path
      FROM fs_nodes n
      LEFT JOIN mounted_sources s ON n.source_chat_id = s.chat_id
      LEFT JOIN backing_messages b ON n.id = b.node_id
      LEFT JOIN local_cache_entries c ON n.id = c.node_id
      WHERE n.id = ?
      ''',
      [id],
    );
    if (rows.isEmpty) return null;
    return _hydrateNodes(rows).first;
  }

  List<FsNode> getBreadcrumbs(String? folderId) {
    final crumbs = <FsNode>[];
    var current = folderId;
    var guard = 0;
    while (current != null && guard < 64) {
      final node = getNodeById(current);
      if (node == null) break;
      crumbs.insert(0, node);
      current = node.parentId;
      guard++;
    }
    return crumbs;
  }

  String computeVirtualPath(String? parentId) {
    if (parentId == null) return '/';
    final crumbs = getBreadcrumbs(parentId);
    if (crumbs.isEmpty) return '/';
    return '/${crumbs.map((c) => c.name).join('/')}';
  }

  List<FsNode> listNodes({
    required VirtualNavSection section,
    String? currentFolderId,
    int? sourceChatIdFilter,
    FileSortField sortBy = FileSortField.updated,
    bool ascending = false,
    SearchFilterQuery? filter,
  }) {
    if (filter != null && filter.hasAnyFilter) {
      final results = searchNodes(filter, sortBy: sortBy, ascending: ascending);
      if (section == VirtualNavSection.media) {
        return results
            .where((n) =>
                !n.isFolder &&
                (n.category == FileCategory.image ||
                    n.category == FileCategory.video))
            .toList();
      }
      return results;
    }

    final where = <String>[_activeSourceClause];
    final args = <Object?>[];

    switch (section) {
      case VirtualNavSection.myFolders:
        where.add('n.is_trashed = 0');
        if (currentFolderId == null) {
          where.add('n.parent_id IS NULL');
        } else {
          where.add('n.parent_id = ?');
          args.add(currentFolderId);
        }
      case VirtualNavSection.media:
      case VirtualNavSection.allFiles:
      case VirtualNavSection.search:
        where.add('n.is_trashed = 0');
        where.add('n.is_folder = 0');
      case VirtualNavSection.sources:
        where.add('n.is_trashed = 0');
        where.add('n.is_folder = 0');
        if (sourceChatIdFilter != null) {
          where.add('n.source_chat_id = ?');
          args.add(sourceChatIdFilter);
        }
      case VirtualNavSection.starred:
        where.add('n.is_trashed = 0');
        where.add('n.is_starred = 1');
      case VirtualNavSection.recent:
        where.add('n.is_trashed = 0');
        where.add('n.is_folder = 0');
        final cutoff = DateTime.now()
            .subtract(const Duration(days: 30))
            .millisecondsSinceEpoch;
        where.add('$_effectiveDateExpr >= ?');
        args.add(cutoff);
      case VirtualNavSection.offline:
        where.add('n.is_trashed = 0');
        where.add('n.is_offline_pinned = 1');
      case VirtualNavSection.trash:
        where.add('n.is_trashed = 1');
      case VirtualNavSection.channels:
      case VirtualNavSection.settings:
        where.add('1 = 0');
    }

    final orderSql = _orderClause(sortBy, ascending);
    final rows = db.select(
      '''
      SELECT n.*, s.title AS source_title,
             b.chat_id AS bm_chat_id, b.message_id AS bm_message_id,
             b.telegram_file_id AS bm_file_id, b.telegram_unique_id AS bm_unique_id,
             c.local_path AS cache_path
      FROM fs_nodes n
      LEFT JOIN mounted_sources s ON n.source_chat_id = s.chat_id
      LEFT JOIN backing_messages b ON n.id = b.node_id
      LEFT JOIN local_cache_entries c ON n.id = c.node_id
      WHERE ${where.join(' AND ')}
      ORDER BY n.is_folder DESC, $orderSql
      ''',
      args,
    );
    final hydrated = _hydrateNodes(rows);
    if (section == VirtualNavSection.media) {
      return hydrated
          .where((n) =>
              n.category == FileCategory.image ||
              n.category == FileCategory.video)
          .toList();
    }
    return hydrated;
  }

  /// Sub-100ms FTS5 full-text search combined with multi-faceted filters (FR-5.1, FR-5.2).
  List<FsNode> searchNodes(
    SearchFilterQuery query, {
    FileSortField sortBy = FileSortField.updated,
    bool ascending = false,
  }) {
    final where = <String>['n.is_trashed = 0', _activeSourceClause];
    final args = <Object?>[];
    String joinFts = '';

    final trimmed = query.text.trim();
    if (trimmed.isNotEmpty) {
      final ftsTerm = _toFtsPrefixQuery(trimmed);
      if (ftsTerm.isNotEmpty) {
        joinFts = 'INNER JOIN fs_nodes_fts fts ON fts.node_id = n.id';
        where.add('fs_nodes_fts MATCH ?');
        args.add(ftsTerm);
      }
    }

    if (query.sourceChatIds.isNotEmpty) {
      final placeholders = List.filled(query.sourceChatIds.length, '?').join(',');
      where.add('n.source_chat_id IN ($placeholders)');
      args.addAll(query.sourceChatIds);
    }

    if (query.onlyOffline) {
      where.add('n.is_offline_pinned = 1');
    }
    if (query.onlyStarred) {
      where.add('n.is_starred = 1');
    }

    switch (query.sizeRange) {
      case SizeRangeFilter.any:
        break;
      case SizeRangeFilter.under10Mb:
        where.add('n.size_bytes < ?');
        args.add(10 * 1024 * 1024);
      case SizeRangeFilter.mb10To100:
        where.add('n.size_bytes >= ? AND n.size_bytes <= ?');
        args.addAll([10 * 1024 * 1024, 100 * 1024 * 1024]);
      case SizeRangeFilter.mb100To1Gb:
        where.add('n.size_bytes > ? AND n.size_bytes <= ?');
        args.addAll([100 * 1024 * 1024, 1024 * 1024 * 1024]);
      case SizeRangeFilter.over1Gb:
        where.add('n.size_bytes > ?');
        args.add(1024 * 1024 * 1024);
    }

    if (query.afterEpochMs != null) {
      where.add('$_effectiveDateExpr >= ?');
      args.add(query.afterEpochMs);
    }
    if (query.beforeEpochMs != null) {
      where.add('$_effectiveDateExpr <= ?');
      args.add(query.beforeEpochMs);
    }

    String joinTag = '';
    if (query.tagId != null) {
      joinTag = 'INNER JOIN node_tags nt_filter ON nt_filter.node_id = n.id';
      where.add('nt_filter.tag_id = ?');
      args.add(query.tagId);
    }

    final rows = db.select(
      '''
      SELECT n.*, s.title AS source_title,
             b.chat_id AS bm_chat_id, b.message_id AS bm_message_id,
             b.telegram_file_id AS bm_file_id, b.telegram_unique_id AS bm_unique_id,
             c.local_path AS cache_path
      FROM fs_nodes n
      $joinFts
      $joinTag
      LEFT JOIN mounted_sources s ON n.source_chat_id = s.chat_id
      LEFT JOIN backing_messages b ON n.id = b.node_id
      LEFT JOIN local_cache_entries c ON n.id = c.node_id
      WHERE ${where.join(' AND ')}
      ORDER BY n.is_folder DESC, ${_orderClause(sortBy, ascending)}
      LIMIT 500
      ''',
      args,
    );

    var nodes = _hydrateNodes(rows);
    if (query.categories.isNotEmpty) {
      nodes = nodes
          .where((n) => query.categories.contains(n.category))
          .toList();
    }
    return nodes;
  }

  String _toFtsPrefixQuery(String raw) {
    final tokens = raw
        .replaceAll('"', ' ')
        .split(RegExp(r'[\s._\-/]+'))
        .where((t) => t.isNotEmpty)
        .map((t) => '"${t.replaceAll('*', '')}"*')
        .toList();
    return tokens.join(' ');
  }

  String _orderClause(FileSortField sortBy, bool ascending) {
    final dir = ascending ? 'ASC' : 'DESC';
    return switch (sortBy) {
      FileSortField.name => 'n.name COLLATE NOCASE $dir',
      FileSortField.size => 'n.size_bytes $dir, n.name COLLATE NOCASE ASC',
      FileSortField.updated =>
        '$_effectiveDateExpr $dir, n.name COLLATE NOCASE ASC',
    };
  }

  List<FsNode> _hydrateNodes(ResultSet rows) {
    if (rows.isEmpty) return [];
    final ids = rows.map((r) => r['id'] as String).toList();
    final placeholders = List.filled(ids.length, '?').join(',');

    final tagRows = db.select(
      '''
      SELECT nt.node_id, t.id, t.name, t.color_hex
      FROM node_tags nt
      INNER JOIN tags t ON t.id = nt.tag_id
      WHERE nt.node_id IN ($placeholders)
      ''',
      ids,
    );
    final tagsByNode = <String, List<TagItem>>{};
    for (final tr in tagRows) {
      final nid = tr['node_id'] as String;
      tagsByNode.putIfAbsent(nid, () => []).add(
            TagItem(
              id: tr['id'] as String,
              name: tr['name'] as String,
              colorHex: tr['color_hex'] as String,
            ),
          );
    }

    final folderIds = rows
        .where((r) => (r['is_folder'] as int) == 1)
        .map((r) => r['id'] as String)
        .toList();
    final folderStats = <String, ({int count, int size})>{};
    if (folderIds.isNotEmpty) {
      final fPlaceholders = List.filled(folderIds.length, '?').join(',');
      final countRows = db.select(
        '''
        SELECT c.parent_id, COUNT(*) AS cnt, COALESCE(SUM(c.size_bytes), 0) AS total_size
        FROM fs_nodes c
        LEFT JOIN mounted_sources s ON c.source_chat_id = s.chat_id
        WHERE c.parent_id IN ($fPlaceholders)
          AND c.is_trashed = 0
          AND (c.is_folder = 1 OR c.source_chat_id IS NULL OR COALESCE(s.is_active, 0) = 1)
        GROUP BY c.parent_id
        ''',
        folderIds,
      );
      for (final cr in countRows) {
        final pid = cr['parent_id'] as String;
        folderStats[pid] = (
          count: (cr['cnt'] as int?) ?? 0,
          size: (cr['total_size'] as int?) ?? 0,
        );
      }
    }

    return rows.map((r) {
      final id = r['id'] as String;
      final isFolder = (r['is_folder'] as int) == 1;
      final bmChat = r['bm_chat_id'] as int?;
      final bmMsg = r['bm_message_id'] as int?;
      final fStat = folderStats[id];
      return FsNode(
        id: id,
        parentId: r['parent_id'] as String?,
        sourceChatId: r['source_chat_id'] as int?,
        name: r['name'] as String,
        isFolder: isFolder,
        mimeType: r['mime_type'] as String?,
        sizeBytes: isFolder ? (fStat?.size ?? 0) : (r['size_bytes'] as int),
        sha256: r['sha256'] as String?,
        isStarred: (r['is_starred'] as int) == 1,
        isOfflinePinned: (r['is_offline_pinned'] as int) == 1,
        isTrashed: (r['is_trashed'] as int) == 1,
        trashedAt: r['trashed_at'] as int?,
        isMissingOnTelegram: (r['is_missing_on_telegram'] as int? ?? 0) == 1,
        note: r['note'] as String?,
        createdAt: r['created_at'] as int,
        updatedAt: r['updated_at'] as int,
        sourceTitle: r['source_title'] as String?,
        backingMessage: (bmChat != null && bmMsg != null)
            ? BackingMessage(
                nodeId: id,
                chatId: bmChat,
                messageId: bmMsg,
                telegramFileId: r['bm_file_id'] as String?,
                telegramUniqueId: r['bm_unique_id'] as String?,
              )
            : null,
        tags: tagsByNode[id] ?? const [],
        childCount: fStat?.count ?? 0,
        localCachedPath: r['cache_path'] as String?,
      );
    }).toList();
  }

  void _upsertFtsRow(String nodeId) {
    db.execute('DELETE FROM fs_nodes_fts WHERE node_id = ?', [nodeId]);
    final rows = db.select(
      '''
      SELECT n.id, n.name, COALESCE(n.note, '') AS note,
             COALESCE((
               SELECT GROUP_CONCAT(t.name, ' ')
               FROM node_tags nt
               INNER JOIN tags t ON t.id = nt.tag_id
               WHERE nt.node_id = n.id
             ), '') AS tags_text
      FROM fs_nodes n
      WHERE n.id = ?
      ''',
      [nodeId],
    );
    if (rows.isEmpty) return;
    final r = rows.first;
    db.execute(
      'INSERT INTO fs_nodes_fts(node_id, name, note, tags_text) VALUES (?, ?, ?, ?)',
      [r['id'], r['name'], r['note'], r['tags_text']],
    );
  }

  void rebuildFtsIndex() {
    _inTransaction(() {
      db.execute('DELETE FROM fs_nodes_fts;');
      db.execute('''
        INSERT INTO fs_nodes_fts(node_id, name, note, tags_text)
        SELECT n.id, n.name, COALESCE(n.note, ''),
               COALESCE((
                 SELECT GROUP_CONCAT(t.name, ' ')
                 FROM node_tags nt
                 INNER JOIN tags t ON t.id = nt.tag_id
                 WHERE nt.node_id = n.id
               ), '')
        FROM fs_nodes n;
      ''');
    });
  }

  // ---------------------------------------------------------------------------
  // Stats & Cache Tracking
  // ---------------------------------------------------------------------------

  ({int totalFiles, int totalFolders, int totalBytes}) getLibraryStats() {
    final row = db.select('''
      SELECT
        SUM(CASE WHEN n.is_folder = 0 AND n.is_trashed = 0 AND (n.source_chat_id IS NULL OR COALESCE(s.is_active, 0) = 1) THEN 1 ELSE 0 END) AS files,
        SUM(CASE WHEN n.is_folder = 1 AND n.is_trashed = 0 THEN 1 ELSE 0 END) AS folders,
        COALESCE(SUM(CASE WHEN n.is_folder = 0 AND n.is_trashed = 0 AND (n.source_chat_id IS NULL OR COALESCE(s.is_active, 0) = 1) THEN n.size_bytes ELSE 0 END), 0) AS bytes
      FROM fs_nodes n
      LEFT JOIN mounted_sources s ON n.source_chat_id = s.chat_id
    ''').first;
    return (
      totalFiles: (row['files'] as int?) ?? 0,
      totalFolders: (row['folders'] as int?) ?? 0,
      totalBytes: (row['bytes'] as int?) ?? 0,
    );
  }

  int getSourceFileCount(int chatId) {
    final row = db.select(
      'SELECT COUNT(*) AS cnt FROM fs_nodes WHERE source_chat_id = ? AND is_folder = 0 AND is_trashed = 0',
      [chatId],
    ).first;
    return (row['cnt'] as int?) ?? 0;
  }

  void recordCacheEntry({
    required String nodeId,
    required String localPath,
    required int sizeBytes,
    required bool isPinned,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    db.execute(
      '''
      INSERT INTO local_cache_entries(node_id, local_path, size_bytes, last_accessed_at, is_pinned)
      VALUES (?, ?, ?, ?, ?)
      ON CONFLICT(node_id) DO UPDATE SET
        local_path = excluded.local_path,
        size_bytes = excluded.size_bytes,
        last_accessed_at = excluded.last_accessed_at,
        is_pinned = excluded.is_pinned
      ''',
      [nodeId, localPath, sizeBytes, now, isPinned ? 1 : 0],
    );
  }

  void touchCacheEntry(String nodeId) {
    db.execute(
      'UPDATE local_cache_entries SET last_accessed_at = ? WHERE node_id = ?',
      [DateTime.now().millisecondsSinceEpoch, nodeId],
    );
  }

  List<({String nodeId, String localPath, int sizeBytes, int lastAccessedAt, bool isPinned})>
      getCacheEntries() {
    final rows = db.select(
      'SELECT * FROM local_cache_entries ORDER BY last_accessed_at ASC',
    );
    return rows
        .map((r) => (
              nodeId: r['node_id'] as String,
              localPath: r['local_path'] as String,
              sizeBytes: r['size_bytes'] as int,
              lastAccessedAt: r['last_accessed_at'] as int,
              isPinned: (r['is_pinned'] as int) == 1,
            ))
        .toList();
  }

  void removeCacheEntry(String nodeId) {
    db.execute('DELETE FROM local_cache_entries WHERE node_id = ?', [nodeId]);
  }

  // ---------------------------------------------------------------------------
  // Saved Messages Snapshot Export & Conflict-Safe Merge (FR-3.3, FR-3.4)
  // ---------------------------------------------------------------------------

  /// Serializes the index tables into a compact gzip-compressed snapshot (`tgramdrive_index.v1.db.gz`).
  List<int> exportCompressedSnapshot() {
    final payload = {
      'format': 'tgramdrive_index.v1',
      'schema_version': DbSchema.currentSchemaVersion,
      'revision': revision,
      'updated_at': DateTime.now().millisecondsSinceEpoch,
      'device_id': getMeta('device_id') ?? '',
      'mounted_sources': db
          .select('SELECT * FROM mounted_sources')
          .map((r) => Map<String, Object?>.from(r))
          .toList(),
      'fs_nodes': db
          .select('SELECT * FROM fs_nodes')
          .map((r) => Map<String, Object?>.from(r))
          .toList(),
      'backing_messages': db
          .select('SELECT * FROM backing_messages')
          .map((r) => Map<String, Object?>.from(r))
          .toList(),
      'tags': db
          .select('SELECT * FROM tags')
          .map((r) => Map<String, Object?>.from(r))
          .toList(),
      'node_tags': db
          .select('SELECT * FROM node_tags')
          .map((r) => Map<String, Object?>.from(r))
          .toList(),
    };
    final utf8Bytes = utf8.encode(jsonEncode(payload));
    return const GZipEncoder().encode(utf8Bytes);
  }

  /// Maximum allowed decompressed size (64 MB) for `tgramdrive_index.v1.db.gz`
  /// snapshots to defend against gzip-bomb memory exhaustion.
  static const int maxSnapshotDecompressedBytes = 64 * 1024 * 1024;

  /// Removes exact auto-indexed duplicate file nodes sharing the same
  /// `(chat_id, message_id, parent_id, LOWER(name), is_trashed)` tuple.
  /// Intentional `copyReference` entries are preserved because same-folder
  /// copies carry a ` (Copy)` suffix and cross-folder copies have a different
  /// `parent_id`.
  int deduplicateAutoIndexedFiles({bool rebuildFts = false}) {
    final removed = _inTransaction(_deduplicateAutoIndexedFilesInTx);
    if (removed > 0 && rebuildFts) {
      rebuildFtsIndex();
    }
    return removed;
  }

  int _deduplicateAutoIndexedFilesInTx() {
    final groups = db.select('''
      SELECT b.chat_id, b.message_id, COALESCE(n.parent_id, '') AS p_key,
             LOWER(n.name) AS n_key, n.is_trashed, COUNT(*) AS cnt
      FROM fs_nodes n
      INNER JOIN backing_messages b ON b.node_id = n.id
      WHERE n.is_folder = 0
      GROUP BY b.chat_id, b.message_id, COALESCE(n.parent_id, ''), LOWER(n.name), n.is_trashed
      HAVING COUNT(*) > 1
    ''');
    if (groups.isEmpty) return 0;

    var removed = 0;
    for (final g in groups) {
      final rows = db.select(
        '''
        SELECT n.id, n.parent_id, n.name, n.is_trashed, n.is_starred,
               n.is_offline_pinned, n.note, n.created_at, n.updated_at,
               (SELECT COUNT(*) FROM node_tags nt WHERE nt.node_id = n.id) AS tag_count,
               EXISTS(SELECT 1 FROM local_cache_entries c WHERE c.node_id = n.id) AS has_cache
        FROM fs_nodes n
        INNER JOIN backing_messages b ON b.node_id = n.id
        WHERE n.is_folder = 0
          AND b.chat_id = ?
          AND b.message_id = ?
          AND COALESCE(n.parent_id, '') = ?
          AND LOWER(n.name) = ?
          AND n.is_trashed = ?
        ''',
        [
          g['chat_id'],
          g['message_id'],
          g['p_key'],
          g['n_key'],
          g['is_trashed'],
        ],
      );
      if (rows.length < 2) continue;

      final candidates = rows.map(_rowToDedupCandidate).toList();
      var winner = candidates.first;
      for (var i = 1; i < candidates.length; i++) {
        if (_shouldPreferFileCandidate(candidates[i], winner)) {
          winner = candidates[i];
        }
      }

      for (final c in candidates) {
        if (c.id == winner.id) continue;
        _migrateAndDeleteNodeInTx(c.id, winner.id);
        removed++;
      }
    }
    return removed;
  }

  _DedupFileCandidate _rowToDedupCandidate(Row r) {
    final note = r['note'] as String?;
    return _DedupFileCandidate(
      id: r['id'] as String,
      parentId: r['parent_id'] as String?,
      name: r['name'] as String,
      isTrashed: (r['is_trashed'] as int? ?? 0) == 1,
      isStarred: (r['is_starred'] as int? ?? 0) == 1,
      isOfflinePinned: (r['is_offline_pinned'] as int? ?? 0) == 1,
      hasNote: note != null && note.trim().isNotEmpty,
      createdAt: (r['created_at'] as num?)?.toInt() ?? 0,
      updatedAt: (r['updated_at'] as num?)?.toInt() ?? 0,
      tagCount: (r['tag_count'] as num?)?.toInt() ?? 0,
      hasCache: (r['has_cache'] as num?)?.toInt() == 1,
    );
  }

  bool _isUntouchedAutoIndex(_DedupFileCandidate c) {
    return c.parentId == null &&
        !c.isTrashed &&
        !c.isStarred &&
        !c.isOfflinePinned &&
        c.createdAt == c.updatedAt &&
        c.tagCount == 0;
  }

  bool _shouldPreferFileCandidate(
    _DedupFileCandidate candidate,
    _DedupFileCandidate current,
  ) {
    final candUntouched = _isUntouchedAutoIndex(candidate);
    final currUntouched = _isUntouchedAutoIndex(current);
    if (candUntouched != currUntouched) {
      return !candUntouched;
    }
    if (candidate.updatedAt != current.updatedAt) {
      return candidate.updatedAt > current.updatedAt;
    }
    if (candidate.isStarred != current.isStarred) {
      return candidate.isStarred;
    }
    if (candidate.isOfflinePinned != current.isOfflinePinned) {
      return candidate.isOfflinePinned;
    }
    if (candidate.hasNote != current.hasNote) {
      return candidate.hasNote;
    }
    if (candidate.tagCount != current.tagCount) {
      return candidate.tagCount > current.tagCount;
    }
    if (candidate.hasCache != current.hasCache) {
      return candidate.hasCache;
    }
    return candidate.id.compareTo(current.id) < 0;
  }

  void _migrateAndDeleteNodeInTx(String fromId, String toId) {
    // Preserve tags attached to the loser node.
    db.execute(
      '''
      INSERT OR IGNORE INTO node_tags(node_id, tag_id)
      SELECT ?, tag_id FROM node_tags WHERE node_id = ?
      ''',
      [toId, fromId],
    );
    db.execute('DELETE FROM node_tags WHERE node_id = ?', [fromId]);

    // Preserve local cache entries and never drop an offline pin (invariant #8).
    final fromCache = db.select(
      'SELECT is_pinned FROM local_cache_entries WHERE node_id = ? LIMIT 1',
      [fromId],
    );
    if (fromCache.isNotEmpty) {
      final fromPinned = (fromCache.first['is_pinned'] as int? ?? 0) == 1;
      final toCache = db.select(
        'SELECT 1 FROM local_cache_entries WHERE node_id = ? LIMIT 1',
        [toId],
      );
      if (toCache.isEmpty) {
        db.execute(
          'UPDATE local_cache_entries SET node_id = ? WHERE node_id = ?',
          [toId, fromId],
        );
      } else {
        if (fromPinned) {
          db.execute(
            'UPDATE local_cache_entries SET is_pinned = 1 WHERE node_id = ?',
            [toId],
          );
        }
        db.execute('DELETE FROM local_cache_entries WHERE node_id = ?', [fromId]);
      }
    }

    db.execute('DELETE FROM backing_messages WHERE node_id = ?', [fromId]);
    db.execute('DELETE FROM fs_nodes_fts WHERE node_id = ?', [fromId]);
    db.execute('DELETE FROM fs_nodes WHERE id = ?', [fromId]);
  }

  /// Hydrates or merges a downloaded `tgramdrive_index.v1.db.gz` snapshot using
  /// revision comparison, cross-device auto-index deduplication, and
  /// Last-Write-Wins per node UUID with `(Conflict Copy)` preservation on folder
  /// and file naming collisions (PRD FR-3.4 Scenario C).
  ///
  /// Returns any naming conflicts detected during merge so the UI can let the
  /// user review and choose final names.
  List<SyncNameConflict> mergeCompressedSnapshot(List<int> gzipBytes) {
    final decodedBytes = const GZipDecoder().decodeBytes(
      gzipBytes,
      verify: true,
      maxOutputSize: maxSnapshotDecompressedBytes,
    );
    final decoded = utf8.decode(decodedBytes);
    final parsed = jsonDecode(decoded);
    if (parsed is! Map<String, dynamic>) {
      throw const FormatException('Invalid snapshot payload: expected JSON object.');
    }
    final data = parsed;
    final format = data['format'] as String?;
    if (format != 'tgramdrive_index.v1') {
      throw FormatException('Unsupported snapshot format: "$format".');
    }
    final remoteRevision = (data['revision'] as num?)?.toInt() ?? 0;
    final localRev = revision;
    final localBaseRev = baseRevision;
    final hasLocalUnpushed = localRev > localBaseRev;
    final rawConflicts = <({
      String nodeId,
      String originalName,
      String resolvedName,
      String? parentId,
      bool isFolder,
    })>[];

    // SQLite ignores `PRAGMA foreign_keys = OFF` inside an active transaction,
    // so toggle it around `_inTransaction` and always restore it in `finally`.
    db.execute('PRAGMA foreign_keys = OFF;');
    try {
      _inTransaction(() {
        final remoteSources =
            (data['mounted_sources'] as List<dynamic>? ?? const []);
        for (final raw in remoteSources) {
          if (raw is! Map<String, dynamic>) continue;
          final r = raw;
          final chatId = (r['chat_id'] as num?)?.toInt();
          if (chatId == null) continue;
          final remoteSourceUpdated = (r['updated_at'] as num?)?.toInt() ?? 0;
          final remoteIsActive = (r['is_active'] as num?)?.toInt() ?? 1;
          final localSrcRows = db.select(
            'SELECT is_active, updated_at FROM mounted_sources WHERE chat_id = ?',
            [chatId],
          );
          if (localSrcRows.isEmpty) {
            db.execute(
              '''
              INSERT INTO mounted_sources(
                chat_id, access_hash, title, source_type, can_post, can_delete,
                member_count, file_count_hint, last_indexed_msg_id, is_active, added_at, updated_at
              ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
              ''',
              [
                chatId,
                r['access_hash'] ?? 0,
                r['title'],
                r['source_type'] ?? 'channel',
                r['can_post'] ?? 0,
                r['can_delete'] ?? 0,
                r['member_count'] ?? 0,
                r['file_count_hint'] ?? 0,
                r['last_indexed_msg_id'] ?? 0,
                remoteIsActive,
                r['added_at'] ?? DateTime.now().millisecondsSinceEpoch,
                remoteSourceUpdated,
              ],
            );
          } else {
            final localSourceUpdated =
                (localSrcRows.first['updated_at'] as num?)?.toInt() ?? 0;
            final shouldTakeRemoteActive =
                remoteSourceUpdated > localSourceUpdated ||
                    (remoteSourceUpdated == 0 && localSourceUpdated == 0);
            db.execute(
              '''
              UPDATE mounted_sources
              SET title = ?,
                  can_post = ?,
                  can_delete = ?,
                  is_active = CASE WHEN ? = 1 THEN ? ELSE is_active END,
                  updated_at = CASE WHEN ? = 1 THEN ? ELSE updated_at END
              WHERE chat_id = ?
              ''',
              [
                r['title'],
                r['can_post'] ?? 0,
                r['can_delete'] ?? 0,
                shouldTakeRemoteActive ? 1 : 0,
                remoteIsActive,
                shouldTakeRemoteActive ? 1 : 0,
                remoteSourceUpdated,
                chatId,
              ],
            );
          }
        }

        final remoteTags = (data['tags'] as List<dynamic>? ?? const []);
        for (final raw in remoteTags) {
          if (raw is! Map<String, dynamic>) continue;
          final t = raw;
          final tagId = t['id'] as String?;
          final tagName = t['name'] as String?;
          if (tagId == null || tagId.isEmpty || tagName == null || tagName.trim().isEmpty) {
            continue;
          }
          db.execute(
            '''
            INSERT INTO tags(id, name, color_hex) VALUES (?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET name = excluded.name, color_hex = excluded.color_hex
            ''',
            [tagId, tagName.trim(), t['color_hex'] ?? '#4D8EFF'],
          );
        }

        final remoteBacking =
            (data['backing_messages'] as List<dynamic>? ?? const [])
                .whereType<Map<String, dynamic>>()
                .toList();
        final remoteBackingByNodeId = <String, Map<String, dynamic>>{};
        final remoteBackingCountByMsg = <(int, int), int>{};
        for (final b in remoteBacking) {
          final nodeId = b['node_id'] as String?;
          final chatId = (b['chat_id'] as num?)?.toInt();
          final messageId = (b['message_id'] as num?)?.toInt();
          if (nodeId == null || nodeId.isEmpty || chatId == null || messageId == null) {
            continue;
          }
          remoteBackingByNodeId[nodeId] = b;
          final key = (chatId, messageId);
          remoteBackingCountByMsg[key] = (remoteBackingCountByMsg[key] ?? 0) + 1;
        }

        final remoteNodeTags = (data['node_tags'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .toList();
        final remoteTagCountByNodeId = <String, int>{};
        for (final nt in remoteNodeTags) {
          final nid = nt['node_id'] as String?;
          if (nid != null && nid.isNotEmpty) {
            remoteTagCountByNodeId[nid] = (remoteTagCountByNodeId[nid] ?? 0) + 1;
          }
        }

        // Topological / folder-first insert so parent_id FKs resolve cleanly
        final remoteNodes = (data['fs_nodes'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .toList()
          ..sort((a, b) {
            final af = (a['is_folder'] as int? ?? 0);
            final bf = (b['is_folder'] as int? ?? 0);
            if (af != bf) return bf.compareTo(af);
            return ((a['created_at'] as int?) ?? 0)
                .compareTo((b['created_at'] as int?) ?? 0);
          });

        final remoteNodeIds = <String>{
          for (final n in remoteNodes)
            if (n['id'] is String && (n['id'] as String).isNotEmpty)
              n['id'] as String,
        };

        final remoteExactKeysByMsg = <(int, int), Set<(String?, String, bool)>>{};
        for (final n in remoteNodes) {
          if ((n['is_folder'] as int? ?? 0) == 1) continue;
          final nid = n['id'] as String?;
          final rawName = n['name'] as String?;
          if (nid == null || nid.isEmpty || rawName == null) continue;
          final rb = remoteBackingByNodeId[nid];
          final chatId = (rb?['chat_id'] as num?)?.toInt();
          final messageId = (rb?['message_id'] as num?)?.toInt();
          if (chatId == null || messageId == null) continue;
          final safeBase = Formatters.isValidNodeName(rawName)
              ? rawName.trim()
              : Formatters.sanitizeFileName(rawName, fallback: 'item_$nid');
          final rawParentId = n['parent_id'] as String?;
          final pId = rawParentId == nid ? null : rawParentId;
          final isTrashed = (n['is_trashed'] as int? ?? 0) == 1;
          remoteExactKeysByMsg
              .putIfAbsent((chatId, messageId), () => {})
              .add((pId, safeBase.toLowerCase(), isTrashed));
        }

        final localNodeIds = <String>{
          for (final r in db.select('SELECT id FROM fs_nodes'))
            r['id'] as String,
        };

        final localNodesByBackingMsg = <(int, int), List<_DedupFileCandidate>>{};
        final localBackingRows = db.select('''
          SELECT n.id, n.parent_id, n.name, n.is_trashed, n.is_starred,
                 n.is_offline_pinned, n.note, n.created_at, n.updated_at,
                 b.chat_id, b.message_id,
                 (SELECT COUNT(*) FROM node_tags nt WHERE nt.node_id = n.id) AS tag_count,
                 EXISTS(SELECT 1 FROM local_cache_entries c WHERE c.node_id = n.id) AS has_cache
          FROM fs_nodes n
          INNER JOIN backing_messages b ON b.node_id = n.id
          WHERE n.is_folder = 0
        ''');
        for (final r in localBackingRows) {
          final key = (r['chat_id'] as int, r['message_id'] as int);
          localNodesByBackingMsg
              .putIfAbsent(key, () => [])
              .add(_rowToDedupCandidate(r));
        }

        // Maps skipped remote node IDs to the winning local node ID so
        // backing_messages / node_tags still attach without duplicating nodes.
        final idRemap = <String, String>{};

        for (final n in remoteNodes) {
          final id = n['id'] as String?;
          final rawName = n['name'] as String?;
          if (id == null || id.isEmpty || rawName == null) continue;
          final safeBaseName = Formatters.isValidNodeName(rawName)
              ? rawName.trim()
              : Formatters.sanitizeFileName(rawName, fallback: 'item_$id');
          final rawParentId = n['parent_id'] as String?;
          final parentId = rawParentId == id ? null : rawParentId;
          final remoteUpdated = (n['updated_at'] as num?)?.toInt() ?? 0;
          final remoteCreated =
              (n['created_at'] as num?)?.toInt() ?? remoteUpdated;
          final isFolder = (n['is_folder'] as int? ?? 0) == 1;
          final remoteIsTrashed = (n['is_trashed'] as int? ?? 0) == 1;
          final existing = db.select(
            'SELECT updated_at, name, parent_id, is_folder FROM fs_nodes WHERE id = ?',
            [id],
          );
          if (existing.isEmpty) {
            // Check if this remote file is the same Telegram message that this
            // device auto-indexed locally under a different UUIDv7.
            if (!isFolder) {
              final rb = remoteBackingByNodeId[id];
              final chatId = (rb?['chat_id'] as num?)?.toInt();
              final messageId = (rb?['message_id'] as num?)?.toInt();
              if (chatId != null && messageId != null) {
                final msgKey = (chatId, messageId);
                final candidates = localNodesByBackingMsg[msgKey];
                if (candidates != null && candidates.isNotEmpty) {
                  final remoteNote = n['note'] as String?;
                  final remoteCandidate = _DedupFileCandidate(
                    id: id,
                    parentId: parentId,
                    name: safeBaseName,
                    isTrashed: remoteIsTrashed,
                    isStarred: (n['is_starred'] as int? ?? 0) == 1,
                    isOfflinePinned: (n['is_offline_pinned'] as int? ?? 0) == 1,
                    hasNote: remoteNote != null && remoteNote.trim().isNotEmpty,
                    createdAt: remoteCreated,
                    updatedAt: remoteUpdated,
                    tagCount: remoteTagCountByNodeId[id] ?? 0,
                    hasCache: false,
                  );

                  _DedupFileCandidate? matchedLocal;
                  // 1. Exact duplicate: same folder, same case-insensitive name, same trash state.
                  for (final c in candidates) {
                    if (c.parentId == parentId &&
                        c.name.toLowerCase() == safeBaseName.toLowerCase() &&
                        c.isTrashed == remoteIsTrashed) {
                      matchedLocal = c;
                      break;
                    }
                  }
                  // 2. Cross-location auto-index duplicate:
                  // - Either both sides have a single non-matching node for this message
                  //   and at least one is an untouched root auto-index, OR
                  // - Local only has a single untouched root auto-index while remote
                  //   already holds organized/copyReference nodes without an exact root match.
                  if (matchedLocal == null &&
                      candidates.length == 1 &&
                      !remoteNodeIds.contains(candidates.first.id)) {
                    final localOnly = candidates.first;
                    final remoteCount = remoteBackingCountByMsg[msgKey] ?? 0;
                    final localHasExactRemoteMatch =
                        (remoteExactKeysByMsg[msgKey] ?? const {}).contains((
                      localOnly.parentId,
                      localOnly.name.toLowerCase(),
                      localOnly.isTrashed,
                    ));
                    final canCollapseSingleRemote = remoteCount == 1 &&
                        (_isUntouchedAutoIndex(localOnly) ||
                            _isUntouchedAutoIndex(remoteCandidate));
                    final canCollapseIntoMultiRemote = remoteCount > 1 &&
                        _isUntouchedAutoIndex(localOnly) &&
                        !localHasExactRemoteMatch;
                    if (canCollapseSingleRemote || canCollapseIntoMultiRemote) {
                      matchedLocal = localOnly;
                    }
                  }

                  if (matchedLocal != null) {
                    final remoteWins = _shouldPreferFileCandidate(
                      remoteCandidate,
                      matchedLocal,
                    );
                    if (!remoteWins) {
                      final remoteSha = n['sha256'] as String?;
                      if (remoteSha != null && remoteSha.isNotEmpty) {
                        db.execute(
                          'UPDATE fs_nodes SET sha256 = COALESCE(sha256, ?) WHERE id = ?',
                          [remoteSha, matchedLocal.id],
                        );
                      }
                      idRemap[id] = matchedLocal.id;
                      continue;
                    }
                    // Insert remote winner, then migrate side tables & remove local loser.
                    db.execute(
                      '''
                      INSERT INTO fs_nodes(
                        id, parent_id, source_chat_id, name, is_folder, mime_type,
                        size_bytes, sha256, is_starred, is_offline_pinned, is_trashed,
                        trashed_at, is_missing_on_telegram, note, created_at, updated_at
                      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                      ''',
                      [
                        id,
                        parentId,
                        n['source_chat_id'],
                        safeBaseName,
                        0,
                        n['mime_type'],
                        n['size_bytes'] ?? 0,
                        n['sha256'],
                        n['is_starred'] ?? 0,
                        n['is_offline_pinned'] ?? 0,
                        n['is_trashed'] ?? 0,
                        n['trashed_at'],
                        n['is_missing_on_telegram'] ?? 0,
                        n['note'],
                        remoteCreated,
                        remoteUpdated,
                      ],
                    );
                    _migrateAndDeleteNodeInTx(matchedLocal.id, id);
                    for (final entry in idRemap.entries.toList()) {
                      if (entry.value == matchedLocal.id) {
                        idRemap[entry.key] = id;
                      }
                    }
                    idRemap[matchedLocal.id] = id;
                    localNodeIds.remove(matchedLocal.id);
                    localNodeIds.add(id);
                    candidates.remove(matchedLocal);
                    candidates.add(remoteCandidate);
                    continue;
                  }
                }
              }
            }

            var nodeName = safeBaseName;
            if (!remoteIsTrashed) {
              final colliding = _findCollidingSibling(
                parentId: parentId,
                name: nodeName,
                excludeNodeId: id,
                onlyActiveSources: false,
              );
              final isConflict = colliding != null &&
                  (isFolder ||
                      colliding.isFolder ||
                      !remoteNodeIds.contains(colliding.id));
              if (isConflict) {
                nodeName = suggestNonConflictingName(
                  parentId: parentId,
                  desiredName: safeBaseName,
                  isFolder: isFolder,
                  suffixLabel: 'Conflict Copy',
                  excludeNodeIds: {id},
                );
                rawConflicts.add((
                  nodeId: id,
                  originalName: safeBaseName,
                  resolvedName: nodeName,
                  parentId: parentId,
                  isFolder: isFolder,
                ));
              }
            }
            db.execute(
              '''
              INSERT INTO fs_nodes(
                id, parent_id, source_chat_id, name, is_folder, mime_type,
                size_bytes, sha256, is_starred, is_offline_pinned, is_trashed,
                trashed_at, is_missing_on_telegram, note, created_at, updated_at
              ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
              ''',
              [
                id,
                parentId,
                n['source_chat_id'],
                nodeName,
                n['is_folder'] ?? 0,
                n['mime_type'],
                n['size_bytes'] ?? 0,
                n['sha256'],
                n['is_starred'] ?? 0,
                n['is_offline_pinned'] ?? 0,
                n['is_trashed'] ?? 0,
                n['trashed_at'],
                n['is_missing_on_telegram'] ?? 0,
                n['note'],
                remoteCreated,
                remoteUpdated,
              ],
            );
            localNodeIds.add(id);
          } else {
            final localUpdated = (existing.first['updated_at'] as int?) ?? 0;
            if (remoteUpdated > localUpdated) {
              var nodeName = safeBaseName;
              if (!remoteIsTrashed) {
                final colliding = _findCollidingSibling(
                  parentId: parentId,
                  name: nodeName,
                  excludeNodeId: id,
                  onlyActiveSources: false,
                );
                final isConflict = colliding != null &&
                    (isFolder ||
                        colliding.isFolder ||
                        !remoteNodeIds.contains(colliding.id));
                if (isConflict) {
                  nodeName = suggestNonConflictingName(
                    parentId: parentId,
                    desiredName: safeBaseName,
                    isFolder: isFolder,
                    suffixLabel: 'Conflict Copy',
                    excludeNodeIds: {id},
                  );
                  rawConflicts.add((
                    nodeId: id,
                    originalName: safeBaseName,
                    resolvedName: nodeName,
                    parentId: parentId,
                    isFolder: isFolder,
                  ));
                }
              }
              db.execute(
                '''
                UPDATE fs_nodes SET
                  parent_id = ?, source_chat_id = ?, name = ?, mime_type = ?,
                  size_bytes = ?, sha256 = ?, is_starred = ?, is_offline_pinned = ?,
                  is_trashed = ?, trashed_at = ?, note = ?, updated_at = ?
                WHERE id = ?
                ''',
                [
                  parentId,
                  n['source_chat_id'],
                  nodeName,
                  n['mime_type'],
                  n['size_bytes'] ?? 0,
                  n['sha256'],
                  n['is_starred'] ?? 0,
                  n['is_offline_pinned'] ?? 0,
                  n['is_trashed'] ?? 0,
                  n['trashed_at'],
                  n['note'],
                  remoteUpdated,
                  id,
                ],
              );
            }
          }
        }

        for (final b in remoteBacking) {
          final rawNodeId = b['node_id'] as String?;
          if (rawNodeId == null || rawNodeId.isEmpty) continue;
          final remappedId = idRemap[rawNodeId];
          if (remappedId != null) {
            final remoteFileId = b['telegram_file_id'];
            final remoteUniqueId = b['telegram_unique_id'];
            if (remoteFileId != null || remoteUniqueId != null) {
              db.execute(
                '''
                UPDATE backing_messages
                SET telegram_file_id = COALESCE(telegram_file_id, ?),
                    telegram_unique_id = COALESCE(telegram_unique_id, ?)
                WHERE node_id = ?
                ''',
                [remoteFileId, remoteUniqueId, remappedId],
              );
            }
            continue;
          }
          if (!localNodeIds.contains(rawNodeId)) continue;
          db.execute(
            '''
            INSERT OR REPLACE INTO backing_messages(
              node_id, chat_id, message_id, telegram_file_id, telegram_unique_id
            ) VALUES (?, ?, ?, ?, ?)
            ''',
            [
              rawNodeId,
              b['chat_id'],
              b['message_id'],
              b['telegram_file_id'],
              b['telegram_unique_id'],
            ],
          );
        }

        final knownTagIds = <String>{
          for (final r in db.select('SELECT id FROM tags')) r['id'] as String,
        };
        for (final nt in remoteNodeTags) {
          final rawNodeId = nt['node_id'] as String?;
          final tagId = nt['tag_id'] as String?;
          if (rawNodeId == null || tagId == null) continue;
          final targetNodeId = idRemap[rawNodeId] ?? rawNodeId;
          if (!localNodeIds.contains(targetNodeId) ||
              !knownTagIds.contains(tagId)) {
            continue;
          }
          db.execute(
            'INSERT OR IGNORE INTO node_tags(node_id, tag_id) VALUES (?, ?)',
            [targetNodeId, tagId],
          );
        }

        // Collapse any exact duplicates already baked into older snapshots.
        final duplicatesRemoved = _deduplicateAutoIndexedFilesInTx();

        final maxRev = remoteRevision > localRev ? remoteRevision : localRev;
        if (hasLocalUnpushed) {
          final nextRev = remoteRevision >= localRev ? remoteRevision + 1 : localRev;
          final nextBase =
              remoteRevision > localBaseRev && remoteRevision < nextRev
                  ? remoteRevision
                  : localBaseRev;
          setMeta('revision', nextRev.toString());
          setMeta('base_revision', nextBase.toString());
        } else if (duplicatesRemoved > 0) {
          final nextRev = maxRev + 1;
          setMeta('revision', nextRev.toString());
          setMeta('base_revision', maxRev.toString());
        } else {
          setMeta('revision', maxRev.toString());
          setMeta('base_revision', maxRev.toString());
        }
        setMeta('updated_at', DateTime.now().millisecondsSinceEpoch.toString());
      });
    } finally {
      db.execute('PRAGMA foreign_keys = ON;');
    }

    rebuildFtsIndex();
    return [
      for (final c in rawConflicts)
        SyncNameConflict(
          nodeId: c.nodeId,
          originalName: c.originalName,
          resolvedName: c.resolvedName,
          parentId: c.parentId,
          locationPath: computeVirtualPath(c.parentId),
          isFolder: c.isFolder,
        ),
    ];
  }
}

class _DedupFileCandidate {
  const _DedupFileCandidate({
    required this.id,
    required this.parentId,
    required this.name,
    required this.isTrashed,
    required this.isStarred,
    required this.isOfflinePinned,
    required this.hasNote,
    required this.createdAt,
    required this.updatedAt,
    required this.tagCount,
    required this.hasCache,
  });

  final String id;
  final String? parentId;
  final String name;
  final bool isTrashed;
  final bool isStarred;
  final bool isOfflinePinned;
  final bool hasNote;
  final int createdAt;
  final int updatedAt;
  final int tagCount;
  final bool hasCache;
}
