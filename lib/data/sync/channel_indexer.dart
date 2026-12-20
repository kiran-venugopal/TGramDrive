import 'dart:async';
import '../../core/utils/app_logger.dart';
import '../../core/utils/flood_wait.dart';
import '../db/local_database.dart';
import '../models/source_channel.dart';
import '../tdlib/telegram_gateway.dart';

class IndexerProgress {
  const IndexerProgress({
    this.isRunning = false,
    this.activeChannelTitle,
    this.indexedCount = 0,
    this.floodWaitSeconds,
  });

  final bool isRunning;
  final String? activeChannelTitle;
  final int indexedCount;
  final int? floodWaitSeconds;
}

/// Rate-limit-safe background history scanner for mounted Telegram channels (FR-3.2).
/// Scans both recent raw chat history and Telegram's filtered media/document
/// endpoints so text-heavy channels and TDLib partial local caches still
/// surface every file without missing older history.
class ChannelIndexer {
  ChannelIndexer({
    required this.db,
    required this.gateway,
    this.onIndexedBatch,
  });

  final LocalDatabase db;
  final TelegramGateway gateway;
  final void Function()? onIndexedBatch;

  final _progressController = StreamController<IndexerProgress>.broadcast();
  IndexerProgress _progress = const IndexerProgress();
  bool _cancelled = false;
  bool _running = false;
  List<SourceChannel>? _queuedSources;

  Stream<IndexerProgress> get progressStream => _progressController.stream;
  IndexerProgress get currentProgress => _progress;

  void _emit(IndexerProgress next) {
    _progress = next;
    if (!_progressController.isClosed) {
      _progressController.add(next);
    }
  }

  static const _scanFilters = <String?>[
    // Recent raw history (handles brand-new messages & uncached first fetches)
    null,
    // Shared-media server filters skip text chatter to pull 100 files per request
    'searchMessagesFilterDocument',
    'searchMessagesFilterPhotoAndVideo',
    'searchMessagesFilterAudio',
    'searchMessagesFilterAnimation',
  ];

  Future<void> indexSources(List<SourceChannel> sources) async {
    if (_running) {
      _queuedSources = List<SourceChannel>.from(sources);
      _cancelled = true;
      return;
    }

    List<SourceChannel>? currentBatch = List<SourceChannel>.from(sources);
    while (currentBatch != null) {
      final batchToScan = currentBatch;
      currentBatch = null;
      _running = true;
      _cancelled = false;
      var totalIndexed = 0;

      try {
        for (final source in batchToScan) {
          if (_cancelled) break;
          _emit(IndexerProgress(
            isRunning: true,
            activeChannelTitle: source.title,
            indexedCount: totalIndexed,
          ));

          for (final filter in _scanFilters) {
            if (_cancelled) break;
            final maxPages = filter == null ? 10 : 50;
            totalIndexed = await _scanStream(
              source: source,
              filter: filter,
              maxPages: maxPages,
              totalIndexed: totalIndexed,
            );
          }
        }
      } finally {
        _running = false;
      }

      if (_queuedSources != null) {
        currentBatch = _queuedSources;
        _queuedSources = null;
      } else {
        _emit(IndexerProgress(
          isRunning: false,
          indexedCount: totalIndexed,
        ));
      }
    }
  }

  Future<int> _scanStream({
    required SourceChannel source,
    required String? filter,
    required int maxPages,
    required int totalIndexed,
  }) async {
    var fromMsgId = 0;
    var pages = 0;
    var runningTotal = totalIndexed;
    final seenIds = <int>{};

    while (!_cancelled && pages < maxPages) {
      ChannelHistoryPage page;
      try {
        page = await gateway.fetchChannelHistoryPage(
          chatId: source.chatId,
          fromMessageId: fromMsgId,
          limit: 100,
          searchFilterType: filter,
        );
      } on FloodWaitException catch (fw) {
        _emit(IndexerProgress(
          isRunning: true,
          activeChannelTitle: source.title,
          indexedCount: runningTotal,
          floodWaitSeconds: fw.seconds,
        ));
        await Future<void>.delayed(fw.backoffDuration);
        continue;
      } catch (e, st) {
        AppLogger.instance.error(
          'ChannelIndexer',
          'Scan failed for "${source.title}" (filter=${filter ?? 'recent'}): $e',
          st,
        );
        break;
      }

      if (page.rawCount == 0) break;

      var insertedInPage = 0;
      for (final file in page.files) {
        if (!seenIds.add(file.messageId)) continue;
        db.upsertTelegramFile(
          parentId: null, // Root / Sources/<Channel>
          sourceChatId: source.chatId,
          messageId: file.messageId,
          telegramFileId: file.telegramFileId,
          name: file.name,
          mimeType: file.mimeType,
          sizeBytes: file.sizeBytes,
          note: file.caption?.isNotEmpty == true ? file.caption : null,
          createdAt: file.createdAtMs,
          bumpSyncRevision: false,
        );
        db.updateLastIndexedMessageId(source.chatId, file.messageId);
        runningTotal++;
        insertedInPage++;
      }

      if (insertedInPage > 0) {
        onIndexedBatch?.call();
        _emit(IndexerProgress(
          isRunning: true,
          activeChannelTitle: source.title,
          indexedCount: runningTotal,
        ));
      }

      final nextCursor = page.oldestRawMessageId;
      if (nextCursor == null || nextCursor <= 0 || nextCursor == fromMsgId) {
        break;
      }
      fromMsgId = nextCursor;
      pages++;

      // Yield between pages to avoid starving UI or triggering Telegram rate limits
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }

    return runningTotal;
  }

  void cancel() {
    _cancelled = true;
    _queuedSources = null;
  }

  void dispose() {
    cancel();
    _progressController.close();
  }
}
