import 'package:flutter/material.dart';
import '../../app/theme/tgram_colors.dart';
import '../../app/theme/tgram_typography.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/transfer_task.dart';

class TransferPanel extends StatelessWidget {
  const TransferPanel({
    super.key,
    required this.transfers,
  });

  final List<TransferTask> transfers;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'TRANSFERS (${transfers.length})',
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: p.onSurfaceVariant,
                letterSpacing: 0.8,
              ),
        ),
        const SizedBox(height: 10),
        if (transfers.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: p.surfaceContainer,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: p.outlineVariant),
            ),
            child: Text(
              'No active uploads or downloads.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          )
        else
          for (final t in transfers.take(6))
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: p.surfaceContainer,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: p.outlineVariant),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        t.direction == TransferDirection.upload
                            ? Icons.cloud_upload_rounded
                            : Icons.cloud_download_rounded,
                        size: 16,
                        color: TGramColors.brandBlue,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          t.fileName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                      Text(
                        '${t.percent}%',
                        style: TGramTypography.mono(
                          fontSize: 12,
                          color: TGramColors.brandBlue,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      value: t.state == TransferState.completed
                          ? 1.0
                          : (t.state == TransferState.running &&
                                  t.totalBytes <= 0
                              ? null
                              : t.progress),
                      minHeight: 6,
                      backgroundColor: p.surfaceContainerHighest,
                      valueColor: AlwaysStoppedAnimation<Color>(
                        t.state == TransferState.failed
                            ? TGramColors.darkError
                            : t.state == TransferState.completed
                                ? TGramColors.success
                                : TGramColors.brandBlue,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '${Formatters.formatBytes(t.transferredBytes)} / ${Formatters.formatBytes(t.totalBytes)}',
                        style: TGramTypography.mono(
                          fontSize: 11,
                          color: p.onSurfaceVariant,
                        ),
                      ),
                      Text(
                        t.state == TransferState.completed
                            ? 'Done'
                            : t.state == TransferState.failed
                                ? 'Failed'
                                : Formatters.formatSpeed(t.speedBytesPerSec),
                        style: TGramTypography.mono(
                          fontSize: 11,
                          color: p.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
      ],
    );
  }
}

/// Compact inline progress banner shown whenever uploads or downloads are active
/// so progress remains visible on mobile/narrow viewports and in PreviewScreen.
class ActiveTransferBar extends StatelessWidget {
  const ActiveTransferBar({
    super.key,
    required this.transfers,
  });

  final List<TransferTask> transfers;

  @override
  Widget build(BuildContext context) {
    final active = transfers
        .where((t) =>
            t.state == TransferState.running ||
            t.state == TransferState.queued)
        .toList();
    if (active.isEmpty) return const SizedBox.shrink();

    final p = context.palette;
    final primary = active.first;
    final isUpload = primary.direction == TransferDirection.upload;
    final extraCount = active.length - 1;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: p.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: TGramColors.brandBlue.withValues(alpha: 0.45)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Icon(
                isUpload
                    ? Icons.cloud_upload_rounded
                    : Icons.cloud_download_rounded,
                size: 16,
                color: TGramColors.brandBlue,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  extraCount > 0
                      ? '${isUpload ? 'Uploading' : 'Downloading'} ${primary.fileName} (+$extraCount more)'
                      : '${isUpload ? 'Uploading' : 'Downloading'} ${primary.fileName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                primary.totalBytes > 0 ? '${primary.percent}%' : '...',
                style: TGramTypography.mono(
                  fontSize: 12,
                  color: TGramColors.brandBlue,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: primary.totalBytes > 0 ? primary.progress : null,
              minHeight: 5,
              backgroundColor: p.surfaceContainerHighest,
              valueColor:
                  const AlwaysStoppedAnimation<Color>(TGramColors.brandBlue),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                primary.totalBytes > 0
                    ? '${Formatters.formatBytes(primary.transferredBytes)} / ${Formatters.formatBytes(primary.totalBytes)}'
                    : Formatters.formatBytes(primary.transferredBytes),
                style: TGramTypography.mono(
                  fontSize: 11,
                  color: p.onSurfaceVariant,
                ),
              ),
              Text(
                Formatters.formatSpeed(primary.speedBytesPerSec),
                style: TGramTypography.mono(
                  fontSize: 11,
                  color: p.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
