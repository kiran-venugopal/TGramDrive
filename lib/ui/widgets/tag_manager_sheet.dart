import 'package:flutter/material.dart';
import '../../app/theme/tgram_colors.dart';
import '../../app/theme/tgram_theme.dart';
import '../../data/models/fs_node.dart';
import '../../data/models/tag_item.dart';

class TagManagerDialog extends StatefulWidget {
  const TagManagerDialog({
    super.key,
    required this.node,
    required this.allTags,
    required this.onCreateTag,
    required this.onToggleTag,
    required this.onSaveNote,
  });

  final FsNode node;
  final List<TagItem> allTags;
  final TagItem? Function(String name, String colorHex) onCreateTag;
  final void Function(String tagId, bool attach) onToggleTag;
  final void Function(String? note) onSaveNote;

  @override
  State<TagManagerDialog> createState() => _TagManagerDialogState();
}

class _TagManagerDialogState extends State<TagManagerDialog> {
  final _tagCtrl = TextEditingController();
  late final TextEditingController _noteCtrl;
  String _selectedColor = '#4D8EFF';
  late Set<String> _attachedIds;
  late List<TagItem> _tags;

  static const _swatches = [
    '#4D8EFF',
    '#15803D',
    '#D97706',
    '#E11D48',
    '#9333EA',
    '#0EA5E9',
  ];

  @override
  void initState() {
    super.initState();
    _noteCtrl = TextEditingController(text: widget.node.note ?? '');
    _attachedIds = widget.node.tags.map((t) => t.id).toSet();
    _tags = List.of(widget.allTags);
  }

  @override
  void dispose() {
    _tagCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Dialog(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.label_rounded, color: TGramColors.brandBlue),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('Tags & Note • ${widget.node.name}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text('Tags', style: Theme.of(context).textTheme.labelMedium),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final tag in _tags)
                    FilterChip(
                      selected: _attachedIds.contains(tag.id),
                      label: Text(tag.name),
                      avatar: CircleAvatar(backgroundColor: tag.color, radius: 6),
                      onSelected: (selected) {
                        setState(() {
                          if (selected) {
                            _attachedIds.add(tag.id);
                          } else {
                            _attachedIds.remove(tag.id);
                          }
                        });
                        widget.onToggleTag(tag.id, selected);
                      },
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _tagCtrl,
                      decoration: const InputDecoration(
                        hintText: 'New tag (e.g. Tax, Urgent)...',
                        isDense: true,
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () {
                      final name = _tagCtrl.text.trim();
                      if (name.isEmpty) return;
                      final created = widget.onCreateTag(name, _selectedColor);
                      if (created != null) {
                        setState(() {
                          _tags.add(created);
                          _attachedIds.add(created.id);
                          _tagCtrl.clear();
                        });
                        widget.onToggleTag(created.id, true);
                      }
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: TGramColors.darkPrimary,
                      foregroundColor: Colors.white,
                      shape: const StadiumBorder(),
                    ),
                    child: const Text('Add'),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  for (final hex in _swatches)
                    GestureDetector(
                      onTap: () => setState(() => _selectedColor = hex),
                      child: Container(
                        margin: const EdgeInsets.only(right: 8),
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: Color(int.parse('FF${hex.substring(1)}', radix: 16)),
                          shape: BoxShape.circle,
                          border: _selectedColor == hex
                              ? Border.all(color: Colors.white, width: 2)
                              : null,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text('Note', style: Theme.of(context).textTheme.labelMedium),
              const SizedBox(height: 6),
              TextField(
                controller: _noteCtrl,
                maxLines: 3,
                decoration: InputDecoration(
                  hintText: 'Attach a searchable note...',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: p.outlineVariant),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: p.outlineVariant),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  FilledButton(
                    onPressed: () {
                      widget.onSaveNote(_noteCtrl.text);
                      Navigator.of(context).pop();
                    },
                    style: FilledButton.styleFrom(
                      backgroundColor: TGramColors.darkPrimary,
                      foregroundColor: Colors.white,
                      shape: const StadiumBorder(),
                    ),
                    child: const Text('Done'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
