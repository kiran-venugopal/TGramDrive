import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/router/app_providers.dart';
import '../../app/theme/tgram_colors.dart';
import '../../app/theme/tgram_typography.dart';
import '../../data/models/source_channel.dart';
import '../widgets/sync_permission_modal.dart';
import '../widgets/tgram_brand_header.dart';

enum _ChannelFilter { all, writable, selected }

class ChannelSelectionScreen extends ConsumerStatefulWidget {
  const ChannelSelectionScreen({
    super.key,
    this.isSettingsEdit = false,
  });

  final bool isSettingsEdit;

  @override
  ConsumerState<ChannelSelectionScreen> createState() =>
      _ChannelSelectionScreenState();
}

class _ChannelSelectionScreenState
    extends ConsumerState<ChannelSelectionScreen> {
  final _searchCtrl = TextEditingController();
  List<SourceChannel> _channels = const [];
  final Set<int> _selectedIds = {};
  _ChannelFilter _filter = _ChannelFilter.all;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final fetched =
          await ref.read(workspaceProvider.notifier).fetchAvailableChannels();
      final mountedSources = ref.read(workspaceProvider).mountedSources;
      final mountedIds = mountedSources.map((m) => m.chatId).toSet();

      _selectedIds.clear();
      if (widget.isSettingsEdit || mountedIds.isNotEmpty) {
        _selectedIds.addAll(mountedIds);
      } else {
        for (final ch in fetched) {
          final isGroupOrChannel = ch.sourceType == SourceType.channel ||
              ch.sourceType == SourceType.supergroup ||
              ch.sourceType == SourceType.group;
          if (ch.sourceType == SourceType.savedMessages ||
              (isGroupOrChannel && ch.canPost)) {
            _selectedIds.add(ch.chatId);
          }
        }
      }
      if (mounted) {
        setState(() {
          _channels = fetched;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  List<SourceChannel> get _selectedChannels =>
      _channels.where((c) => _selectedIds.contains(c.chatId)).toList();

  List<SourceChannel> get _filteredChannels {
    final query = _searchCtrl.text.trim().toLowerCase();
    return _channels.where((c) {
      if (_filter == _ChannelFilter.writable && !c.canPost) return false;
      if (_filter == _ChannelFilter.selected &&
          !_selectedIds.contains(c.chatId)) {
        return false;
      }
      if (query.isNotEmpty && !c.title.toLowerCase().contains(query)) {
        return false;
      }
      return true;
    }).toList();
  }

  void _selectAllVisible(List<SourceChannel> visible) {
    setState(() {
      for (final ch in visible) {
        _selectedIds.add(ch.chatId);
      }
    });
  }

  void _deselectAll() {
    setState(() {
      _selectedIds.clear();
    });
  }

  Future<void> _finishOnboarding({required bool enableCloudSync}) async {
    if (_selectedIds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Select at least one Telegram chat or source.')),
      );
      return;
    }
    setState(() => _saving = true);
    await ref.read(workspaceProvider.notifier).completeChannelOnboarding(
          selectedChannels: _selectedChannels,
          enableCloudSync: enableCloudSync,
        );
    if (mounted) setState(() => _saving = false);
  }

  Future<void> _openMobileSyncSheet() async {
    if (_selectedIds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Select at least one Telegram chat or source.')),
      );
      return;
    }

    final choice = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final p = ctx.palette;
        return SafeArea(
          child: Container(
            margin: const EdgeInsets.all(12),
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: p.surfaceContainerLow,
              borderRadius: BorderRadius.circular(18),
            ),
            child: SyncPermissionCard(
              isBusy: _saving,
              onAllowCloudSync: () => Navigator.of(ctx).pop(true),
              onLocalOnly: () => Navigator.of(ctx).pop(false),
            ),
          ),
        );
      },
    );

    if (choice != null && mounted) {
      await _finishOnboarding(enableCloudSync: choice);
    }
  }

  Future<void> _saveSettingsEdit() async {
    setState(() => _saving = true);
    await ref
        .read(workspaceProvider.notifier)
        .updateMountedChannels(_selectedChannels);
    if (mounted) {
      setState(() => _saving = false);
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final isWide = MediaQuery.sizeOf(context).width >= 900;
    final filtered = _filteredChannels;
    final writableTotal = _channels.where((c) => c.canPost).length;
    final selectedWritable = _channels
        .where((c) => _selectedIds.contains(c.chatId) && c.canPost)
        .length;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            TGramBrandHeader(
              trailing: widget.isSettingsEdit
                  ? TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('Cancel'),
                    )
                  : Text(
                      'Step 2 / 2',
                      style: TGramTypography.mono(
                        fontSize: 12,
                        color: p.onSurfaceVariant,
                      ),
                    ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? _buildErrorState(context)
                      : isWide
                          ? _buildWideLayout(
                              context,
                              filtered: filtered,
                              writableTotal: writableTotal,
                              selectedWritable: selectedWritable,
                            )
                          : _buildCompactLayout(
                              context,
                              filtered: filtered,
                              writableTotal: writableTotal,
                              selectedWritable: selectedWritable,
                            ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorState(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.error_outline_rounded,
                size: 40,
                color: TGramColors.darkError,
              ),
              const SizedBox(height: 12),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _load,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWideLayout(
    BuildContext context, {
    required List<SourceChannel> filtered,
    required int writableTotal,
    required int selectedWritable,
  }) {
    final p = context.palette;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1120),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildControlsHeader(
                      context,
                      filtered: filtered,
                      writableTotal: writableTotal,
                    ),
                    const SizedBox(height: 12),
                    Expanded(child: _buildChannelListContainer(context, filtered)),
                  ],
                ),
              ),
              const SizedBox(width: 24),
              SizedBox(
                width: 340,
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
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
                            Text(
                              'SELECTION SUMMARY',
                              style: Theme.of(context)
                                  .textTheme
                                  .labelMedium
                                  ?.copyWith(color: p.onSurfaceVariant),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Text(
                                  '${_selectedIds.length}',
                                  style: Theme.of(context)
                                      .textTheme
                                      .headlineMedium
                                      ?.copyWith(
                                        color: TGramColors.brandBlue,
                                        fontWeight: FontWeight.w700,
                                      ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'of ${_channels.length} chats selected',
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(color: p.onSurfaceVariant),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                MonoBadge(
                                  text: '$selectedWritable WRITABLE',
                                  backgroundColor: p.secondaryContainer,
                                  textColor: p.onSecondaryContainer,
                                ),
                                MonoBadge(
                                  text:
                                      '${_selectedIds.length - selectedWritable} READ-ONLY',
                                  backgroundColor: p.surfaceContainerHigh,
                                  textColor: p.onSurfaceVariant,
                                ),
                              ],
                            ),
                            if (_selectedChannels.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              Divider(height: 1, color: p.outlineVariant),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  for (final ch in _selectedChannels.take(5))
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: p.surfaceContainerHigh,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        ch.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall,
                                      ),
                                    ),
                                  if (_selectedChannels.length > 5)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      decoration: BoxDecoration(
                                        color: p.surfaceVariant,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        '+${_selectedChannels.length - 5} more',
                                        style: TGramTypography.mono(
                                          fontSize: 11,
                                          color: TGramColors.brandBlue,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (widget.isSettingsEdit)
                        FilledButton.icon(
                          onPressed: _saving ? null : _saveSettingsEdit,
                          style: FilledButton.styleFrom(
                            backgroundColor: TGramColors.brandSky,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 15),
                            shape: const StadiumBorder(),
                          ),
                          icon: const Icon(Icons.check_rounded, size: 18),
                          label: Text(
                            _saving
                                ? 'Saving...'
                                : _selectedIds.isEmpty
                                    ? 'Unmount all sources'
                                    : 'Mount ${_selectedIds.length} sources',
                          ),
                        )
                      else
                        Opacity(
                          opacity: _selectedIds.isEmpty ? 0.55 : 1.0,
                          child: SyncPermissionCard(
                            isBusy: _saving,
                            onAllowCloudSync: () =>
                                _finishOnboarding(enableCloudSync: true),
                            onLocalOnly: () =>
                                _finishOnboarding(enableCloudSync: false),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCompactLayout(
    BuildContext context, {
    required List<SourceChannel> filtered,
    required int writableTotal,
    required int selectedWritable,
  }) {
    final p = context.palette;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
              child: _buildControlsHeader(
                context,
                filtered: filtered,
                writableTotal: writableTotal,
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: _buildChannelListContainer(context, filtered),
              ),
            ),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              decoration: BoxDecoration(
                color: p.surfaceContainer,
                border: Border(top: BorderSide(color: p.outlineVariant)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '${_selectedIds.length} selected',
                          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                                color: _selectedIds.isEmpty
                                    ? p.onSurfaceVariant
                                    : TGramColors.brandBlue,
                                fontWeight: FontWeight.w600,
                              ),
                        ),
                        Text(
                          '$selectedWritable writable • ${_selectedIds.length - selectedWritable} read-only',
                          style: TGramTypography.mono(
                            fontSize: 11,
                            color: p.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton.icon(
                    onPressed: _saving ||
                            (!widget.isSettingsEdit && _selectedIds.isEmpty)
                        ? null
                        : (widget.isSettingsEdit
                            ? _saveSettingsEdit
                            : _openMobileSyncSheet),
                    style: FilledButton.styleFrom(
                      backgroundColor: TGramColors.brandSky,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 14,
                      ),
                      shape: const StadiumBorder(),
                    ),
                    icon: Icon(
                      widget.isSettingsEdit
                          ? Icons.check_rounded
                          : Icons.arrow_forward_rounded,
                      size: 18,
                    ),
                    label: Text(
                      _saving
                          ? 'Saving...'
                          : widget.isSettingsEdit
                              ? 'Mount (${_selectedIds.length})'
                              : 'Continue (${_selectedIds.length})',
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildControlsHeader(
    BuildContext context, {
    required List<SourceChannel> filtered,
    required int writableTotal,
  }) {
    final p = context.palette;
    final allVisibleSelected = filtered.isNotEmpty &&
        filtered.every((ch) => _selectedIds.contains(ch.chatId));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Mount Telegram sources',
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        const SizedBox(height: 4),
        Text(
          'Choose any Telegram chats — Saved Messages, channels, groups, users, or bots — to mount in TGramDrive.',
          style: Theme.of(context)
              .textTheme
              .bodyMedium
              ?.copyWith(color: p.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _searchCtrl,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search_rounded),
            hintText: 'Search ${_channels.length} chats...',
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            suffixIcon: _searchCtrl.text.isNotEmpty
                ? IconButton(
                    tooltip: 'Clear search',
                    onPressed: () {
                      _searchCtrl.clear();
                      setState(() {});
                    },
                    icon: const Icon(Icons.close_rounded, size: 18),
                  )
                : null,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _filterChip(
                  context,
                  label: 'All (${_channels.length})',
                  active: _filter == _ChannelFilter.all,
                  onTap: () => setState(() => _filter = _ChannelFilter.all),
                ),
                _filterChip(
                  context,
                  label: 'Writable ($writableTotal)',
                  active: _filter == _ChannelFilter.writable,
                  onTap: () =>
                      setState(() => _filter = _ChannelFilter.writable),
                ),
                _filterChip(
                  context,
                  label: 'Selected (${_selectedIds.length})',
                  active: _filter == _ChannelFilter.selected,
                  onTap: () =>
                      setState(() => _filter = _ChannelFilter.selected),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: filtered.isEmpty || allVisibleSelected
                      ? null
                      : () => _selectAllVisible(filtered),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    side: BorderSide(color: p.outlineVariant),
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                  ),
                  icon: const Icon(Icons.done_all_rounded, size: 16),
                  label: Text(
                    _searchCtrl.text.trim().isEmpty &&
                            _filter == _ChannelFilter.all
                        ? 'Select all'
                        : 'Select visible (${filtered.length})',
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _selectedIds.isEmpty ? null : _deselectAll,
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    side: BorderSide(color: p.outlineVariant),
                    shape: const StadiumBorder(),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                  ),
                  icon: const Icon(Icons.remove_done_rounded, size: 16),
                  label: const Text('Deselect all'),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  Widget _filterChip(
    BuildContext context, {
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) {
    final p = context.palette;
    return ChoiceChip(
      label: Text(label),
      selected: active,
      onSelected: (_) => onTap(),
      visualDensity: VisualDensity.compact,
      selectedColor: p.surfaceVariant,
      backgroundColor: p.surfaceContainer,
      side: BorderSide(
        color: active ? TGramColors.brandBlue : p.outlineVariant,
      ),
      labelStyle: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: active ? TGramColors.brandBlue : p.onSurfaceVariant,
          ),
      showCheckmark: false,
    );
  }

  Widget _buildChannelListContainer(
    BuildContext context,
    List<SourceChannel> filtered,
  ) {
    final p = context.palette;
    if (filtered.isEmpty) {
      return Container(
        decoration: BoxDecoration(
          color: p.surfaceContainer,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: p.outlineVariant),
        ),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.filter_list_off_rounded,
                  size: 32,
                  color: p.onSurfaceVariant,
                ),
                const SizedBox(height: 10),
                Text(
                  'No matching sources',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  'Try clearing your search or switching back to All.',
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: p.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Material(
      color: p.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: p.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListView.separated(
        padding: EdgeInsets.zero,
        itemCount: filtered.length,
        separatorBuilder: (_, _) =>
            Divider(height: 1, color: p.outlineVariant),
        itemBuilder: (ctx, i) => _channelTile(ctx, filtered[i]),
      ),
    );
  }

  Widget _channelTile(BuildContext context, SourceChannel ch) {
    final p = context.palette;
    final selected = _selectedIds.contains(ch.chatId);
    final icon = switch (ch.sourceType) {
      SourceType.savedMessages => Icons.inbox_rounded,
      SourceType.channel =>
        ch.canPost ? Icons.folder_shared_rounded : Icons.campaign_rounded,
      SourceType.supergroup || SourceType.group => Icons.groups_rounded,
      SourceType.privateChat => Icons.person_rounded,
      SourceType.bot => Icons.smart_toy_rounded,
    };

    return CheckboxListTile(
      value: selected,
      onChanged: (val) {
        setState(() {
          if (val == true) {
            _selectedIds.add(ch.chatId);
          } else {
            _selectedIds.remove(ch.chatId);
          }
        });
      },
      dense: true,
      tileColor: selected && ch.sourceType == SourceType.savedMessages
          ? p.surfaceVariant
          : null,
      activeColor: TGramColors.brandSky,
      secondary: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: p.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(
          icon,
          size: 20,
          color: ch.canPost ? TGramColors.brandBlue : p.onSurfaceVariant,
        ),
      ),
      title: Text(
        ch.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: selected && ch.sourceType == SourceType.savedMessages
                  ? TGramColors.brandBlue
                  : null,
              fontWeight: FontWeight.w600,
            ),
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 3),
        child: Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            MonoBadge(
              text: ch.sourceType.label,
              backgroundColor: p.surfaceContainerHighest,
              textColor: p.onSurfaceVariant,
            ),
            MonoBadge(
              text: ch.permissionBadge,
              backgroundColor: ch.canPost
                  ? p.secondaryContainer
                  : p.surfaceContainerHigh,
              textColor:
                  ch.canPost ? p.onSecondaryContainer : p.onSurfaceVariant,
            ),
            if (ch.fileCountHint > 0)
              Text(
                '${ch.fileCountHint} files',
                style: TGramTypography.mono(
                  fontSize: 11,
                  color: p.onSurfaceVariant,
                ),
              )
            else if (ch.memberCount > 0)
              Text(
                '${ch.memberCount} members',
                style: TGramTypography.mono(
                  fontSize: 11,
                  color: p.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
