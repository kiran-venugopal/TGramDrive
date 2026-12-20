import 'dart:ui';

import 'package:flutter/material.dart';

import '../../app/theme/tgram_colors.dart';
import '../../app/theme/tgram_theme.dart';
import '../../data/models/fs_node.dart';

/// Floating frosted-glass bottom pill navigation + morphing active tab +
/// Speed-Dial `+` FAB matching `floating_bar_morphing_active_pill` &
/// `add_speed_dial_stack`.
class FloatingNavDock extends StatelessWidget {
  const FloatingNavDock({
    super.key,
    required this.activeSection,
    required this.speedDialOpen,
    required this.onSelectSection,
    required this.onToggleSpeedDial,
    required this.onCreateFolder,
    required this.onPickMedia,
    required this.onUploadFile,
  });

  final VirtualNavSection activeSection;
  final bool speedDialOpen;
  final ValueChanged<VirtualNavSection> onSelectSection;
  final ValueChanged<bool> onToggleSpeedDial;
  final VoidCallback onCreateFolder;
  final VoidCallback onPickMedia;
  final VoidCallback onUploadFile;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final pillBg = isDark
        ? p.surfaceContainerLow.withValues(alpha: 0.88)
        : p.surfaceContainerLowest.withValues(alpha: 0.88);
    final pillBorder = p.outlineVariant.withValues(alpha: isDark ? 0.6 : 0.45);
    final bottomSafe = MediaQuery.paddingOf(context).bottom;

    final isMedia = activeSection == VirtualNavSection.media;
    final isSearch = activeSection == VirtualNavSection.search;
    final isFiles = !isMedia && !isSearch;

    return Stack(
      children: [
        if (speedDialOpen)
          Positioned.fill(
            child: GestureDetector(
              onTap: () => onToggleSpeedDial(false),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
                child: Container(
                  color: Colors.black.withValues(alpha: isDark ? 0.68 : 0.45),
                ),
              ),
            ),
          ),
        if (speedDialOpen)
          Positioned(
            right: 20,
            bottom: 88 + bottomSafe,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                _SpeedDialOption(
                  label: 'Create folder',
                  icon: Icons.create_new_folder_rounded,
                  onTap: () {
                    onToggleSpeedDial(false);
                    onCreateFolder();
                  },
                ),
                const SizedBox(height: 12),
                _SpeedDialOption(
                  label: 'Take photo or video',
                  icon: Icons.photo_camera_rounded,
                  onTap: () {
                    onToggleSpeedDial(false);
                    onPickMedia();
                  },
                ),
                const SizedBox(height: 12),
                _SpeedDialOption(
                  label: 'Upload file',
                  icon: Icons.upload_file_rounded,
                  onTap: () {
                    onToggleSpeedDial(false);
                    onUploadFile();
                  },
                ),
              ],
            ),
          ),
        Positioned(
          left: 16,
          right: 16,
          bottom: 18,
          child: SafeArea(
            top: false,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Morphing Active Pill Navigation
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: pillBg,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: pillBorder),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.24),
                            blurRadius: 20,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _NavPillItem(
                            key: const ValueKey('nav_pill_media'),
                            icon: isMedia
                                ? Icons.image_rounded
                                : Icons.image_outlined,
                            label: 'Media',
                            active: isMedia,
                            onTap: () {
                              if (speedDialOpen) onToggleSpeedDial(false);
                              onSelectSection(VirtualNavSection.media);
                            },
                          ),
                          const SizedBox(width: 4),
                          _NavPillItem(
                            key: const ValueKey('nav_pill_files'),
                            icon: isFiles
                                ? Icons.folder_copy_rounded
                                : Icons.folder_copy_outlined,
                            label: 'Files',
                            active: isFiles,
                            onTap: () {
                              if (speedDialOpen) onToggleSpeedDial(false);
                              onSelectSection(VirtualNavSection.myFolders);
                            },
                          ),
                          const SizedBox(width: 4),
                          _NavPillItem(
                            key: const ValueKey('nav_pill_search'),
                            icon: Icons.search_rounded,
                            label: 'Search',
                            active: isSearch,
                            onTap: () {
                              if (speedDialOpen) onToggleSpeedDial(false);
                              onSelectSection(VirtualNavSection.search);
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                // Speed-Dial Toggle FAB
                Semantics(
                  button: true,
                  label: speedDialOpen
                      ? 'Close add menu'
                      : 'Upload file or create folder',
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      key: const ValueKey('add_fab_button'),
                      onTap: () => onToggleSpeedDial(!speedDialOpen),
                      customBorder: const CircleBorder(),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 140),
                        curve: Curves.easeOut,
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          color: speedDialOpen
                              ? p.primary
                              : TGramColors.brandSky,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.28),
                              blurRadius: 18,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        child: Icon(
                          speedDialOpen
                              ? Icons.close_rounded
                              : Icons.add_rounded,
                          size: 28,
                          color: speedDialOpen ? p.onPrimary : Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _NavPillItem extends StatelessWidget {
  const _NavPillItem({
    super.key,
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        height: 44,
        padding: EdgeInsets.symmetric(horizontal: active ? 16 : 12),
        decoration: BoxDecoration(
          color: active
              ? p.primaryContainer.withValues(alpha: 0.22)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 22,
              color: active ? p.primary : p.onSurfaceVariant,
            ),
            if (active) ...[
              const SizedBox(width: 8),
              Text(
                label,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: p.primary,
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SpeedDialOption extends StatelessWidget {
  const _SpeedDialOption({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg =
        isDark ? p.surfaceContainerLow : p.surfaceContainerLowest;
    final iconBg =
        isDark ? p.surfaceContainerHigh : p.surfaceContainerLowest;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: cardBg,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: p.outlineVariant.withValues(alpha: 0.55),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.18),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Text(
                label,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
            const SizedBox(width: 10),
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: iconBg,
                shape: BoxShape.circle,
                border: Border.all(
                  color: p.outlineVariant.withValues(alpha: 0.55),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.2),
                    blurRadius: 12,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Icon(icon, size: 22, color: p.primary),
            ),
          ],
        ),
      ),
    );
  }
}
