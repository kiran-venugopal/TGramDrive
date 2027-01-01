import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/router/app_providers.dart';
import '../../app/theme/tgram_colors.dart';
import '../../app/theme/tgram_typography.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/sync_status.dart';
import '../screens/channel_selection_screen.dart';
import '../screens/settings_screen.dart';
import 'user_profile_avatar.dart';

Future<void> showAccountMenuSheet(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (ctx) => const _AccountMenuSheet(),
  );
}

class _AccountMenuSheet extends ConsumerWidget {
  const _AccountMenuSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final auth = ref.watch(authProvider);
    final workspace = ref.watch(workspaceProvider);
    final settings = ref.watch(settingsProvider);
    final user = auth.user;

    final syncLabel = switch (workspace.syncStatus.mode) {
      SyncMode.cloudSynced => 'Cloud Synced',
      SyncMode.syncing => 'Syncing...',
      SyncMode.localOnly => 'Local Only',
      SyncMode.missingRemoteIndex => 'Missing Remote Index',
      SyncMode.floodWait => 'Rate Limited',
      _ => 'Ready',
    };

    return Material(
      color: p.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        side: BorderSide(color: p.outlineVariant.withValues(alpha: 0.5)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: p.outlineVariant,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: p.surfaceContainer,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: p.outlineVariant.withValues(alpha: 0.5)),
              ),
              child: Row(
                children: [
                  UserProfileAvatar(
                    photoBytes: auth.profilePhotoBytes,
                    initials: user?.initials ?? 'TG',
                    size: 44,
                    backgroundColor: p.primaryContainer.withValues(alpha: 0.25),
                    textColor: p.primary,
                    textStyle: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: p.primary,
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          user?.fullName ?? 'Telegram User',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${workspace.totalFiles} files · ${Formatters.formatBytes(workspace.totalBytes)} · $syncLabel',
                          style: TGramTypography.mono(
                            fontSize: 11,
                            color: p.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _ThemeQuickChip(
                    label: 'Dark',
                    icon: Icons.dark_mode_rounded,
                    selected:
                        settings.themePreset == TGramThemePreset.darkSlate,
                    onTap: () => ref
                        .read(settingsProvider.notifier)
                        .setThemePreset(TGramThemePreset.darkSlate),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _ThemeQuickChip(
                    label: 'AMOLED',
                    icon: Icons.contrast_rounded,
                    selected: settings.themePreset == TGramThemePreset.amoled,
                    onTap: () => ref
                        .read(settingsProvider.notifier)
                        .setThemePreset(TGramThemePreset.amoled),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _ThemeQuickChip(
                    label: 'System',
                    icon: Icons.brightness_auto_rounded,
                    selected: settings.themePreset == TGramThemePreset.system,
                    onTap: () => ref
                        .read(settingsProvider.notifier)
                        .setThemePreset(TGramThemePreset.system),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ListTile(
              dense: true,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              leading: Icon(Icons.dns_rounded, color: p.primary),
              title: const Text('Mounted Telegram Sources'),
              subtitle: Text(
                '${workspace.mountedSources.length} mounted',
                style: TGramTypography.mono(
                  fontSize: 11,
                  color: p.onSurfaceVariant,
                ),
              ),
              trailing: const Icon(Icons.chevron_right_rounded, size: 18),
              onTap: () {
                Navigator.of(context).pop();
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) =>
                        const ChannelSelectionScreen(isSettingsEdit: true),
                  ),
                );
              },
            ),
            ListTile(
              dense: true,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              leading: Icon(Icons.settings_rounded, color: p.primary),
              title: const Text('Settings & Storage Cache'),
              trailing: const Icon(Icons.chevron_right_rounded, size: 18),
              onTap: () {
                Navigator.of(context).pop();
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const SettingsScreen()),
                );
              },
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: () async {
                  Navigator.of(context).pop();
                  await ref.read(authProvider.notifier).logOut();
                },
                style: FilledButton.styleFrom(
                  backgroundColor: TGramColors.darkErrorContainer,
                  foregroundColor: TGramColors.darkOnErrorContainer,
                  shape: const StadiumBorder(),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                icon: const Icon(Icons.logout_rounded, size: 18),
                label: const Text('Log Out of Telegram'),
              ),
            ),
          ],
          ),
        ),
      ),
    );
  }
}

class _ThemeQuickChip extends StatelessWidget {
  const _ThemeQuickChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? p.primaryContainer.withValues(alpha: 0.22)
              : p.surfaceContainer,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? p.primary
                : p.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 16,
              color: selected ? p.primary : p.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: selected ? p.primary : p.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}
