enum TransferDirection { upload, download }

enum TransferState { queued, running, paused, completed, failed, cancelled }

class TransferTask {
  const TransferTask({
    required this.id,
    required this.fileName,
    required this.direction,
    required this.totalBytes,
    this.transferredBytes = 0,
    this.speedBytesPerSec = 0,
    this.state = TransferState.queued,
    this.targetChatId,
    this.targetFolderId,
    this.localPath,
    this.errorMessage,
  });

  final String id;
  final String fileName;
  final TransferDirection direction;
  final int totalBytes;
  final int transferredBytes;
  final double speedBytesPerSec;
  final TransferState state;
  final int? targetChatId;
  final String? targetFolderId;
  final String? localPath;
  final String? errorMessage;

  double get progress =>
      totalBytes <= 0 ? 0 : (transferredBytes / totalBytes).clamp(0.0, 1.0);

  int get percent => (progress * 100).round();

  TransferTask copyWith({
    int? totalBytes,
    int? transferredBytes,
    double? speedBytesPerSec,
    TransferState? state,
    String? localPath,
    String? errorMessage,
  }) {
    return TransferTask(
      id: id,
      fileName: fileName,
      direction: direction,
      totalBytes: totalBytes ?? this.totalBytes,
      transferredBytes: transferredBytes ?? this.transferredBytes,
      speedBytesPerSec: speedBytesPerSec ?? this.speedBytesPerSec,
      state: state ?? this.state,
      targetChatId: targetChatId,
      targetFolderId: targetFolderId,
      localPath: localPath ?? this.localPath,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }
}
