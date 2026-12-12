import 'package:flutter/material.dart';
import '../../app/theme/tgram_colors.dart';
import '../../app/theme/tgram_theme.dart';
import '../../data/models/sync_status.dart';
import '../../data/sync/channel_indexer.dart';

class StatusBanner extends StatelessWidget {
  const StatusBanner({
    super.key,
    required this.syncStatus,
    required this.indexerProgress,
    required this.usingDemoGateway,
    required this.onRestoreSync,
    required this.onDismissSyncBanner,
  });

  final SyncStatus syncStatus;
  final IndexerProgress indexerProgress;
  final bool usingDemoGateway;
  final VoidCallback onRestoreSync;
  final VoidCallback onDismissSyncBanner;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;

    if (syncStatus.mode == SyncMode.missingRemoteIndex &&
        !syncStatus.bannerDismissed) {
      return Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: p.warningContainer,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: TGramColors.warning.withValues(alpha: 0.5)),
        ),
        child: Row(
          children: [
            Icon(Icons.cloud_off_rounded,
                size: 18, color: p.onWarningContainer),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Working from local cache — index file not found in Saved Messages. Your folders are safe locally.',
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: p.onWarningContainer),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: onRestoreSync,
              style: FilledButton.styleFrom(
                backgroundColor: TGramColors.darkPrimary,
                foregroundColor: Colors.white,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                minimumSize: Size.zero,
                shape: const StadiumBorder(),
              ),
              child: const Text('Restore Sync File'),
            ),
            const SizedBox(width: 4),
            IconButton(
              onPressed: onDismissSyncBanner,
              icon: Icon(Icons.close, size: 16, color: p.onWarningContainer),
              tooltip: 'Dismiss',
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
      );
    }

    if (syncStatus.mode == SyncMode.floodWait ||
        indexerProgress.floodWaitSeconds != null) {
      final secs =
          syncStatus.floodWaitSeconds ?? indexerProgress.floodWaitSeconds ?? 0;
      return Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: p.warningContainer,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: TGramColors.warning.withValues(alpha: 0.5)),
        ),
        child: Row(
          children: [
            Icon(Icons.hourglass_bottom_rounded,
                size: 18, color: p.onWarningContainer),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Telegram FLOOD_WAIT active — automatically resuming in ${secs}s.',
                style: TGramTypography.mono(
                  fontSize: 12,
                  color: p.onWarningContainer,
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (indexerProgress.isRunning) {
      return Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: p.surfaceContainer,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: p.outlineVariant),
        ),
        child: Row(
          children: [
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Indexing ${indexerProgress.activeChannelTitle ?? 'channels'}... (${indexerProgress.indexedCount} files)',
                style: TGramTypography.mono(
                  fontSize: 12,
                  color: p.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return const SizedBox.shrink();
  }
}
