import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/router/app_providers.dart';
import '../../app/theme/tgram_colors.dart';
import '../../app/theme/tgram_theme.dart';
import '../../core/platform/platform_bridge.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/sync_status.dart';
import 'channel_selection_screen.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key, this.embedded = false});

  final bool embedded;

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  ({int unpinnedBytes, int pinnedBytes}) _cacheUsage =
      (unpinnedBytes: 0, pinnedBytes: 0);

  @override
  void initState() {
    super.initState();
    _refreshCacheUsage();
  }

  Future<void> _refreshCacheUsage() async {
    final cm = ref.read(workspaceProvider.notifier).cacheManager;
    if (cm == null) return;
    final usage = await cm.getCacheUsage();
    if (mounted) setState(() => _cacheUsage = usage);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final auth = ref.watch(authProvider);
    final settings = ref.watch(settingsProvider);
    final workspace = ref.watch(workspaceProvider);
    final user = auth.user;

    final content = ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text('Settings', style: Theme.of(context).textTheme.headlineLarge),
        const SizedBox(height: 4),
        Text(
          'Account, Dark Slate & Cobalt appearance, Source Channels, and Saved Messages sync',
          style: Theme.of(context)
              .textTheme
              .bodyMedium
              ?.copyWith(color: p.onSurfaceVariant),
        ),
        const SizedBox(height: 20),

        // Account Card
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: p.surfaceContainer,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: p.outlineVariant),
          ),
          child: Row(
            children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: TGramColors.darkPrimary,
                foregroundColor: Colors.white,
                child: Text(user?.initials ?? 'TG'),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            user?.fullName ?? 'Telegram User',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: p.secondaryContainer,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            user?.tierLabel ?? '2 GB Tier',
                            style: Theme.of(context)
                                .textTheme
                                .labelSmall
                                ?.copyWith(color: p.onSecondaryContainer),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${user?.phoneNumber ?? ''} • DC${user?.dcId ?? 2} • ${getPlatformOsLabel()}',
                      style: TGramTypography.mono(
                        fontSize: 12,
                        color: p.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Appearance Card
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: p.surfaceContainer,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: p.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Appearance', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                'Dark Slate & Cobalt Blue palette',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _themeChip(
                    context,
                    label: 'Dark Slate',
                    icon: Icons.dark_mode_rounded,
                    selected:
                        settings.themePreset == TGramThemePreset.darkSlate,
                    onTap: () => ref
                        .read(settingsProvider.notifier)
                        .setThemePreset(TGramThemePreset.darkSlate),
                  ),
                  _themeChip(
                    context,
                    label: 'AMOLED',
                    icon: Icons.contrast_rounded,
                    selected: settings.themePreset == TGramThemePreset.amoled,
                    onTap: () => ref
                        .read(settingsProvider.notifier)
                        .setThemePreset(TGramThemePreset.amoled),
                  ),
                  _themeChip(
                    context,
                    label: 'Match System',
                    icon: Icons.desktop_windows_rounded,
                    selected: settings.themePreset == TGramThemePreset.system,
                    onTap: () => ref
                        .read(settingsProvider.notifier)
                        .setThemePreset(TGramThemePreset.system),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Source Channels + Sync Preferences
        Container(
          decoration: BoxDecoration(
            color: p.surfaceContainer,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: p.outlineVariant),
          ),
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.dns_rounded, color: TGramColors.brandBlue),
                title: const Text('Source Channels'),
                subtitle: Text(
                  '${workspace.mountedSources.length} channels mounted',
                  style: TGramTypography.mono(
                      fontSize: 12, color: p.onSurfaceVariant),
                ),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) =>
                          const ChannelSelectionScreen(isSettingsEdit: true),
                    ),
                  );
                },
              ),
              Divider(height: 1, color: p.outlineVariant),
              SwitchListTile(
                secondary: const Icon(Icons.cloud_sync_rounded,
                    color: TGramColors.brandBlue),
                title: const Text('Sync index to Saved Messages'),
                subtitle: Text(
                  'tgramdrive_index.v1.db.gz (rev ${workspace.syncStatus.revision})',
                  style: TGramTypography.mono(
                      fontSize: 12, color: p.onSurfaceVariant),
                ),
                value: workspace.syncStatus.isCloudSyncEnabled,
                onChanged: (val) => ref
                    .read(workspaceProvider.notifier)
                    .enableOrDisableCloudSync(val),
              ),
              if (workspace.syncStatus.mode == SyncMode.missingRemoteIndex) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: FilledButton.icon(
                    onPressed: () => ref
                        .read(workspaceProvider.notifier)
                        .restoreSavedMessagesIndex(),
                    icon: const Icon(Icons.restore_rounded, size: 18),
                    label: const Text('Restore Index to Saved Messages'),
                  ),
                ),
              ],
              Divider(height: 1, color: p.outlineVariant),
              SwitchListTile(
                secondary: const Icon(Icons.wifi_rounded),
                title: const Text('Wi-Fi only large uploads'),
                value: settings.wifiOnlyUploads,
                onChanged: (val) => ref
                    .read(settingsProvider.notifier)
                    .setWifiOnlyUploads(val),
              ),
              Divider(height: 1, color: p.outlineVariant),
              SwitchListTile(
                secondary: const Icon(Icons.bolt_rounded),
                title: const Text('Background parallel workers'),
                subtitle: const Text('Run up to 5 concurrent MTProto streams'),
                value: settings.parallelWorkers,
                onChanged: (val) => ref
                    .read(settingsProvider.notifier)
                    .setParallelWorkers(val),
              ),
              if (!kIsWeb) ...[
                Divider(height: 1, color: p.outlineVariant),
                SwitchListTile(
                  secondary: const Icon(Icons.fingerprint_rounded,
                      color: TGramColors.brandBlue),
                  title: const Text('Biometric App Lock'),
                  subtitle:
                      const Text('Require Face ID / Touch ID / Biometrics'),
                  value: settings.biometricLockEnabled,
                  onChanged: (val) => ref
                      .read(settingsProvider.notifier)
                      .setBiometricLock(val),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Cache & LRU Storage Manager (FR-6.3)
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: p.surfaceContainer,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: p.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('LRU Preview Cache Limit',
                      style: Theme.of(context).textTheme.titleMedium),
                  Text(
                    Formatters.formatBytes(
                        settings.cacheLimitMb * 1024 * 1024),
                    style: TGramTypography.mono(
                      fontSize: 12,
                      color: TGramColors.brandBlue,
                    ),
                  ),
                ],
              ),
              Slider(
                min: 500,
                max: 51200,
                divisions: 100,
                value: settings.cacheLimitMb.clamp(500, 51200).toDouble(),
                onChanged: (v) => ref
                    .read(settingsProvider.notifier)
                    .setCacheLimitMb(v.round()),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Local Preview Cache (evictable)',
                      style: Theme.of(context).textTheme.bodySmall),
                  Text(
                    Formatters.formatBytes(_cacheUsage.unpinnedBytes),
                    style: TGramTypography.mono(fontSize: 12),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Offline Pinned (protected)',
                      style: Theme.of(context).textTheme.bodySmall),
                  Text(
                    Formatters.formatBytes(_cacheUsage.pinnedBytes),
                    style: TGramTypography.mono(
                      fontSize: 12,
                      color: TGramColors.brandBlue,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final freed = await ref
                        .read(workspaceProvider.notifier)
                        .clearLocalPreviewCache();
                    await _refreshCacheUsage();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                              'Cleared ${Formatters.formatBytes(freed)} (Offline-pinned files preserved).'),
                        ),
                      );
                    }
                  },
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: p.outlineVariant),
                    shape: const StadiumBorder(),
                  ),
                  icon: const Icon(Icons.cleaning_services_rounded, size: 16),
                  label: const Text('Clear Cache (Preserve Offline)'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),

        FilledButton.icon(
          onPressed: () async {
            await ref.read(authProvider.notifier).logOut();
            if (!widget.embedded && context.mounted) {
              Navigator.of(context).popUntil((r) => r.isFirst);
            }
          },
          style: FilledButton.styleFrom(
            backgroundColor: TGramColors.darkErrorContainer,
            foregroundColor: TGramColors.darkOnErrorContainer,
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: const StadiumBorder(),
          ),
          icon: const Icon(Icons.logout_rounded, size: 18),
          label: const Text('Log Out of Telegram'),
        ),
      ],
    );

    if (widget.embedded) return content;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: content,
    );
  }

  Widget _themeChip(
    BuildContext context, {
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final p = context.palette;
    return ChoiceChip(
      selected: selected,
      onSelected: (_) => onTap(),
      avatar: Icon(
        icon,
        size: 16,
        color: selected ? Colors.white : p.onSurfaceVariant,
      ),
      label: Text(label),
      selectedColor: TGramColors.darkPrimary,
      labelStyle: TextStyle(
        color: selected ? Colors.white : Theme.of(context).colorScheme.onSurface,
      ),
    );
  }
}
