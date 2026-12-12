import 'package:flutter/material.dart';
import '../../app/theme/tgram_colors.dart';
import '../../app/theme/tgram_typography.dart';

/// Explicit permission prompt required by PRD FR-2.2 before writing
/// `tgramdrive_index.v1.db.gz` to the user's Saved Messages chat.
class SyncPermissionCard extends StatelessWidget {
  const SyncPermissionCard({
    super.key,
    required this.onAllowCloudSync,
    required this.onLocalOnly,
    this.isBusy = false,
  });

  final VoidCallback onAllowCloudSync;
  final VoidCallback onLocalOnly;
  final bool isBusy;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: p.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: p.surfaceVariant,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.cloud_sync_rounded,
                  size: 20,
                  color: TGramColors.brandBlue,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Sync folder tree via Saved Messages?',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'tgramdrive_index.v1.db.gz',
                      style: TGramTypography.mono(
                        fontSize: 12,
                        color: TGramColors.darkSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'Creates one compact, compressed index file in your Saved Messages so custom nested folders and tags stay synced across mobile and desktop devices. You can decline and stay local-only, or delete it anytime.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: isBusy ? null : onAllowCloudSync,
              style: FilledButton.styleFrom(
                backgroundColor: TGramColors.darkPrimary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: const StadiumBorder(),
              ),
              child: Text(isBusy ? 'Setting up...' : 'Allow & Enable Cloud Sync'),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: isBusy ? null : onLocalOnly,
              style: OutlinedButton.styleFrom(
                backgroundColor: p.surfaceContainerHigh,
                foregroundColor: Theme.of(context).colorScheme.onSurface,
                side: BorderSide(color: p.outlineVariant),
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: const StadiumBorder(),
              ),
              child: const Text('Use Local Cache Only'),
            ),
          ),
        ],
      ),
    );
  }
}
