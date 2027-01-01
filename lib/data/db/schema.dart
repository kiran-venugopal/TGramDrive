class DbSchema {
  DbSchema._();

  static const int currentSchemaVersion = 1;

  static const String createTablesSql = '''
CREATE TABLE IF NOT EXISTS sync_meta (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS mounted_sources (
    chat_id INTEGER PRIMARY KEY,
    access_hash INTEGER NOT NULL DEFAULT 0,
    title TEXT NOT NULL,
    source_type TEXT NOT NULL,
    can_post INTEGER NOT NULL DEFAULT 0,
    can_delete INTEGER NOT NULL DEFAULT 0,
    member_count INTEGER NOT NULL DEFAULT 0,
    file_count_hint INTEGER NOT NULL DEFAULT 0,
    last_indexed_msg_id INTEGER NOT NULL DEFAULT 0,
    is_active INTEGER NOT NULL DEFAULT 1,
    added_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL DEFAULT 0
);

CREATE TABLE IF NOT EXISTS fs_nodes (
    id TEXT PRIMARY KEY,
    parent_id TEXT REFERENCES fs_nodes(id) ON DELETE CASCADE,
    source_chat_id INTEGER REFERENCES mounted_sources(chat_id),
    name TEXT NOT NULL,
    is_folder INTEGER NOT NULL DEFAULT 0,
    mime_type TEXT,
    size_bytes INTEGER NOT NULL DEFAULT 0,
    sha256 TEXT,
    is_starred INTEGER NOT NULL DEFAULT 0,
    is_offline_pinned INTEGER NOT NULL DEFAULT 0,
    is_trashed INTEGER NOT NULL DEFAULT 0,
    trashed_at INTEGER,
    is_missing_on_telegram INTEGER NOT NULL DEFAULT 0,
    note TEXT,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_fs_nodes_parent
    ON fs_nodes(parent_id, is_trashed, is_folder, name);
CREATE INDEX IF NOT EXISTS idx_fs_nodes_source
    ON fs_nodes(source_chat_id);
CREATE INDEX IF NOT EXISTS idx_fs_nodes_updated
    ON fs_nodes(updated_at DESC);

CREATE TABLE IF NOT EXISTS backing_messages (
    node_id TEXT PRIMARY KEY REFERENCES fs_nodes(id) ON DELETE CASCADE,
    chat_id INTEGER NOT NULL,
    message_id INTEGER NOT NULL,
    telegram_file_id TEXT,
    telegram_unique_id TEXT
);

CREATE INDEX IF NOT EXISTS idx_backing_messages_msg
    ON backing_messages(chat_id, message_id);

CREATE TABLE IF NOT EXISTS tags (
    id TEXT PRIMARY KEY,
    name TEXT NOT NULL UNIQUE,
    color_hex TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS node_tags (
    node_id TEXT NOT NULL REFERENCES fs_nodes(id) ON DELETE CASCADE,
    tag_id TEXT NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
    PRIMARY KEY (node_id, tag_id)
);

-- Local-only LRU preview & offline pinned cache tracking
CREATE TABLE IF NOT EXISTS local_cache_entries (
    node_id TEXT PRIMARY KEY REFERENCES fs_nodes(id) ON DELETE CASCADE,
    local_path TEXT NOT NULL,
    size_bytes INTEGER NOT NULL DEFAULT 0,
    last_accessed_at INTEGER NOT NULL,
    is_pinned INTEGER NOT NULL DEFAULT 0
);
''';

  static const String createFtsSql = '''
CREATE VIRTUAL TABLE IF NOT EXISTS fs_nodes_fts USING fts5(
    node_id UNINDEXED,
    name,
    note,
    tags_text,
    tokenize='unicode61'
);
''';
}
