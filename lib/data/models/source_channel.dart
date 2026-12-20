enum SourceType {
  savedMessages('saved_messages', 'Saved Messages'),
  channel('channel', 'Channel'),
  supergroup('supergroup', 'Supergroup'),
  group('group', 'Group'),
  privateChat('private_chat', 'User'),
  bot('bot', 'Bot');

  const SourceType(this.dbValue, this.label);
  final String dbValue;
  final String label;

  static SourceType fromDb(String raw) {
    return SourceType.values.firstWhere(
      (e) => e.dbValue == raw,
      orElse: () => SourceType.channel,
    );
  }
}

class SourceChannel {
  const SourceChannel({
    required this.chatId,
    required this.accessHash,
    required this.title,
    required this.sourceType,
    required this.canPost,
    required this.canDelete,
    this.memberCount = 0,
    this.fileCountHint = 0,
    this.lastIndexedMsgId = 0,
    this.isActive = true,
    this.addedAt = 0,
  });

  final int chatId;
  final int accessHash;
  final String title;
  final SourceType sourceType;
  final bool canPost;
  final bool canDelete;
  final int memberCount;
  final int fileCountHint;
  final int lastIndexedMsgId;
  final bool isActive;
  final int addedAt;

  bool get isReadOnly => !canPost;
  String get permissionBadge => canPost ? 'Read & Write' : 'Read-Only';

  SourceChannel copyWith({
    int? lastIndexedMsgId,
    bool? isActive,
    bool? canPost,
    bool? canDelete,
    int? memberCount,
    int? fileCountHint,
    int? addedAt,
  }) {
    return SourceChannel(
      chatId: chatId,
      accessHash: accessHash,
      title: title,
      sourceType: sourceType,
      canPost: canPost ?? this.canPost,
      canDelete: canDelete ?? this.canDelete,
      memberCount: memberCount ?? this.memberCount,
      fileCountHint: fileCountHint ?? this.fileCountHint,
      lastIndexedMsgId: lastIndexedMsgId ?? this.lastIndexedMsgId,
      isActive: isActive ?? this.isActive,
      addedAt: addedAt ?? this.addedAt,
    );
  }
}
