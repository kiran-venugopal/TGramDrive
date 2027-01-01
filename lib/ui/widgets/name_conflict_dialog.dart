import 'package:flutter/material.dart';

import '../../app/theme/tgram_colors.dart';
import '../../app/theme/tgram_typography.dart';
import '../../core/utils/formatters.dart';

class NameConflictEntry {
  const NameConflictEntry({
    required this.id,
    required this.originalName,
    required this.suggestedName,
    required this.isFolder,
    required this.locationLabel,
    required this.existingSiblingNames,
    this.targetGroupKey = '__ROOT__',
    this.detail,
  });

  final String id;
  final String originalName;
  final String suggestedName;
  final bool isFolder;
  final String locationLabel;
  final Set<String> existingSiblingNames;

  /// Groups conflicts sharing the same destination folder so two entries in
  /// the same folder cannot be given identical names.
  final String targetGroupKey;
  final String? detail;
}

/// Interactive dialog that asks the user to choose final names when 1 or more
/// folder/file naming conflicts occur (during upload, move, or cloud sync merge).
class NameConflictDialog extends StatefulWidget {
  const NameConflictDialog({
    super.key,
    required this.conflicts,
    this.title,
    this.subtitle,
    this.confirmLabel = 'Apply Names',
    this.cancelLabel = 'Cancel',
  });

  final List<NameConflictEntry> conflicts;
  final String? title;
  final String? subtitle;
  final String confirmLabel;
  final String cancelLabel;

  @override
  State<NameConflictDialog> createState() => _NameConflictDialogState();
}

class _NameConflictDialogState extends State<NameConflictDialog> {
  late final List<TextEditingController> _controllers;
  late final List<Set<String>> _takenLowerPerEntry;

  @override
  void initState() {
    super.initState();
    _controllers = [
      for (final c in widget.conflicts)
        TextEditingController(text: c.suggestedName),
    ];
    _takenLowerPerEntry = [
      for (final c in widget.conflicts)
        c.existingSiblingNames.map((n) => n.trim().toLowerCase()).toSet(),
    ];
  }

  @override
  void dispose() {
    for (final ctrl in _controllers) {
      ctrl.dispose();
    }
    super.dispose();
  }

  String? _validateAt(int index) {
    final name = _controllers[index].text.trim();
    if (!Formatters.isValidNodeName(name)) {
      return 'Enter a valid name without "/" or invalid characters.';
    }
    final lower = name.toLowerCase();
    if (_takenLowerPerEntry[index].contains(lower)) {
      return '"$name" already exists in ${widget.conflicts[index].locationLabel}.';
    }
    final group = widget.conflicts[index].targetGroupKey;
    for (var i = 0; i < widget.conflicts.length; i++) {
      if (i == index) continue;
      if (widget.conflicts[i].targetGroupKey != group) continue;
      final other = _controllers[i].text.trim().toLowerCase();
      if (other == lower) {
        return 'Matches another item name in this batch.';
      }
    }
    return null;
  }

  bool get _allValid {
    for (var i = 0; i < widget.conflicts.length; i++) {
      if (_validateAt(i) != null) return false;
    }
    return true;
  }

  void _resetAllToSuggested() {
    setState(() {
      for (var i = 0; i < widget.conflicts.length; i++) {
        _controllers[i].text = widget.conflicts[i].suggestedName;
      }
    });
  }

  void _submit() {
    if (!_allValid) return;
    final result = <String, String>{};
    for (var i = 0; i < widget.conflicts.length; i++) {
      result[widget.conflicts[i].id] = _controllers[i].text.trim();
    }
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final count = widget.conflicts.length;
    final valid = _allValid;

    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 640),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: p.warningContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.drive_file_rename_outline_rounded,
                      color: p.onWarningContainer,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title ??
                              (count == 1
                                  ? 'Name Conflict'
                                  : '$count Name Conflicts'),
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                        Text(
                          widget.subtitle ??
                              'Choose the name to keep for each conflicting item.',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: count,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (ctx, i) {
                    final item = widget.conflicts[i];
                    final error = _validateAt(i);
                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: p.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: error != null
                              ? TGramColors.darkError
                              : p.outlineVariant,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                item.isFolder
                                    ? Icons.folder_rounded
                                    : Icons.insert_drive_file_rounded,
                                size: 18,
                                color: TGramColors.brandBlue,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  item.originalName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleSmall
                                      ?.copyWith(fontWeight: FontWeight.w600),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: p.surfaceContainerHigh,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  item.locationLabel,
                                  style: TGramTypography.mono(
                                    fontSize: 11,
                                    color: p.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (item.detail != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              item.detail!,
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: p.onSurfaceVariant),
                            ),
                          ],
                          const SizedBox(height: 8),
                          TextField(
                            key: ValueKey('conflict_name_field_${item.id}'),
                            controller: _controllers[i],
                            onChanged: (_) => setState(() {}),
                            onSubmitted: (_) {
                              if (i == count - 1 && _allValid) {
                                _submit();
                              }
                            },
                            decoration: InputDecoration(
                              isDense: true,
                              labelText: item.isFolder
                                  ? 'Folder name'
                                  : 'File name',
                              errorText: error,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              suffixIcon: _controllers[i].text.trim() !=
                                      item.suggestedName
                                  ? IconButton(
                                      tooltip: 'Use suggested name',
                                      onPressed: () {
                                        setState(() {
                                          _controllers[i].text =
                                              item.suggestedName;
                                        });
                                      },
                                      icon: const Icon(
                                        Icons.auto_fix_high_rounded,
                                        size: 18,
                                      ),
                                    )
                                  : null,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (count > 1)
                    TextButton(
                      onPressed: _resetAllToSuggested,
                      child: const Text('Use Suggested'),
                    ),
                  OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(color: p.outlineVariant),
                      shape: const StadiumBorder(),
                    ),
                    child: Text(widget.cancelLabel),
                  ),
                  FilledButton.icon(
                    key: const ValueKey('conflict_apply_button'),
                    onPressed: valid ? _submit : null,
                    style: FilledButton.styleFrom(
                      backgroundColor: TGramColors.brandSky,
                      foregroundColor: Colors.white,
                      shape: const StadiumBorder(),
                    ),
                    icon: const Icon(Icons.check_rounded, size: 18),
                    label: Text(widget.confirmLabel),
                  ),
                ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
