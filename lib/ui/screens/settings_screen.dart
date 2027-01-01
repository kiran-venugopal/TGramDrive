import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/router/app_providers.dart';
import '../../app/theme/tgram_colors.dart';
import '../../app/theme/tgram_theme.dart';
import '../../core/config/app_release_service.dart';
import '../../core/platform/platform_bridge.dart';
import '../../core/utils/app_logger.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/log_exporter.dart';
import '../../data/models/sync_status.dart';
import '../widgets/user_profile_avatar.dart';
import 'channel_selection_screen.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key, this.embedded = false});

  final bool embedded;

  /// Formats the Saved Messages sync subtitle, displaying pending change count
  /// only while unsynced and omitting the monotonic revision number once synced.
  @visibleForTesting
  static String formatSyncSubtitle(SyncStatus status) {
    final pending = status.pendingChanges;
    final pendingLabel = pending == 1 ? '1 change' : '$pending changes';
    return switch (status.mode) {
      SyncMode.syncing => pending > 0
          ? 'Syncing $pendingLabel to Saved Messages...'
          : 'Syncing to Saved Messages...',
      SyncMode.cloudSynced => () {
          final ts = status.lastSyncedAt;
          final hasPending = status.dirty || pending > 0;
          if (ts == null) {
            if (!hasPending) return 'Cloud Synced';
            return pending > 0
                ? 'Pending sync ($pendingLabel)'
                : 'Pending push';
          }
          final dt = DateTime.fromMillisecondsSinceEpoch(ts).toLocal();
          String two(int n) => n.toString().padLeft(2, '0');
          final time = '${two(dt.hour)}:${two(dt.minute)}:${two(dt.second)}';
          if (!hasPending) return 'Synced at $time';
          return pending > 0
              ? 'Pending sync ($pendingLabel) • last $time'
              : 'Pending push • last $time';
        }(),
      SyncMode.missingRemoteIndex => pending > 0
          ? 'Index deleted from Saved Messages ($pendingLabel pending)'
          : 'Index deleted from Saved Messages',
      SyncMode.floodWait => pending > 0
          ? 'Rate limited (${status.floodWaitSeconds ?? 0}s) • $pendingLabel pending'
          : 'Rate limited (${status.floodWaitSeconds ?? 0}s)',
      SyncMode.error => pending > 0
          ? 'Sync error ($pendingLabel pending)'
          : 'Sync error',
      SyncMode.localOnly || SyncMode.notConfigured => 'Local only',
    };
  }

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  ({int unpinnedBytes, int pinnedBytes}) _cacheUsage =
      (unpinnedBytes: 0, pinnedBytes: 0);
  AppVersionInfo _versionInfo =
      const AppVersionInfo(version: '1.0.0', buildNumber: '1');
  bool _checkingUpdates = false;
  GitHubReleaseCheckResult? _updateResult;
  String? _updateError;

  @override
  void initState() {
    super.initState();
    _refreshCacheUsage();
    _loadVersionInfo();
  }

  Future<void> _loadVersionInfo() async {
    final info = await AppVersionInfo.load();
    if (mounted) setState(() => _versionInfo = info);
  }

  Future<void> _checkForUpdates() async {
    setState(() {
      _checkingUpdates = true;
      _updateError = null;
    });
    try {
      final result = await AppReleaseService.checkLatestRelease();
      if (!mounted) return;
      setState(() {
        _updateResult = result;
        _checkingUpdates = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _updateError = 'Unable to check GitHub Releases right now.';
        _checkingUpdates = false;
      });
    }
  }

  Future<void> _openExternalUrl(String url) async {
    if (!AppReleaseService.isTrustedReleaseUrl(url)) return;
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme.toLowerCase() != 'https') return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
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
              UserProfileAvatar(
                photoBytes: auth.profilePhotoBytes,
                initials: user?.initials ?? 'TG',
                size: 48,
                backgroundColor: TGramColors.brandSky,
                textColor: Colors.white,
                textStyle: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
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
        Material(
          color: p.surfaceContainer,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: p.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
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
                  SettingsScreen.formatSyncSubtitle(workspace.syncStatus),
                  style: TGramTypography.mono(
                      fontSize: 12, color: p.onSurfaceVariant),
                ),
                value: workspace.syncStatus.isCloudSyncEnabled,
                onChanged: (val) => ref
                    .read(workspaceProvider.notifier)
                    .enableOrDisableCloudSync(val),
              ),
              if (workspace.syncStatus.statusMessage != null) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Text(
                    workspace.syncStatus.statusMessage!,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: workspace.syncStatus.mode == SyncMode.error
                              ? TGramColors.darkError
                              : p.onSurfaceVariant,
                        ),
                  ),
                ),
              ],
              if (workspace.syncStatus.isCloudSyncEnabled) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        onPressed:
                            workspace.syncStatus.mode == SyncMode.syncing
                                ? null
                                : () => ref
                                    .read(workspaceProvider.notifier)
                                    .syncNow(),
                        style: OutlinedButton.styleFrom(
                          side: BorderSide(color: p.outlineVariant),
                          shape: const StadiumBorder(),
                        ),
                        icon: workspace.syncStatus.mode == SyncMode.syncing
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.sync_rounded, size: 16),
                        label: Text(
                          workspace.syncStatus.mode == SyncMode.syncing
                              ? 'Syncing...'
                              : 'Sync Now',
                        ),
                      ),
                      if (workspace.syncStatus.mode ==
                          SyncMode.missingRemoteIndex)
                        FilledButton.icon(
                          onPressed: () => ref
                              .read(workspaceProvider.notifier)
                              .restoreSavedMessagesIndex(),
                          icon: const Icon(Icons.restore_rounded, size: 18),
                          label: const Text('Restore Index to Saved Messages'),
                        ),
                    ],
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
        const SizedBox(height: 16),

        // About & GitHub Releases Card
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
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'About & Updates',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Version v${_versionInfo.displayVersion} • Distributed via GitHub Releases',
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
              if (_updateResult != null) ...[
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _updateResult!.hasUpdate
                        ? p.secondaryContainer
                        : p.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: p.outlineVariant),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _updateResult!.hasUpdate
                            ? 'Update available: ${_updateResult!.latestTag}'
                            : 'You are on the latest version (${_updateResult!.latestTag}).',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                      if (_updateResult!.hasUpdate) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            if (_updateResult!.recommendedAssetUrl != null)
                              FilledButton.icon(
                                onPressed: () => _openExternalUrl(
                                  _updateResult!.recommendedAssetUrl!,
                                ),
                                icon: const Icon(
                                  Icons.download_rounded,
                                  size: 16,
                                ),
                                label: Text(
                                  'Download ${_updateResult!.recommendedAssetName ?? ''}',
                                ),
                              ),
                            OutlinedButton.icon(
                              onPressed: () =>
                                  _openExternalUrl(_updateResult!.releaseUrl),
                              icon: const Icon(
                                Icons.open_in_new_rounded,
                                size: 16,
                              ),
                              label: const Text('Release Notes'),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              if (_updateError != null) ...[
                const SizedBox(height: 8),
                Text(
                  _updateError!,
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: p.onSurfaceVariant),
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _checkingUpdates ? null : _checkForUpdates,
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: p.outlineVariant),
                      shape: const StadiumBorder(),
                    ),
                    icon: _checkingUpdates
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.system_update_rounded, size: 16),
                    label: Text(
                      _checkingUpdates ? 'Checking...' : 'Check for Updates',
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _openExternalUrl(
                      AppReleaseService.releasesPageUrl,
                    ),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: p.outlineVariant),
                      shape: const StadiumBorder(),
                    ),
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: const Text('GitHub Releases'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => DiagnosticLogActions.exportToFile(context),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: p.outlineVariant),
                      shape: const StadiumBorder(),
                    ),
                    icon: const Icon(Icons.bug_report_outlined, size: 16),
                    label: Text(
                      AppLogger.instance.errorCount > 0
                          ? 'Export Logs (${AppLogger.instance.errorCount})'
                          : 'Export Logs',
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () =>
                        DiagnosticLogActions.copyToClipboard(context),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: p.outlineVariant),
                      shape: const StadiumBorder(),
                    ),
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: const Text('Copy Logs'),
                  ),
                ],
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
      selectedColor: TGramColors.brandSky,
      labelStyle: TextStyle(
        color: selected ? Colors.white : Theme.of(context).colorScheme.onSurface,
      ),
    );
  }
}
