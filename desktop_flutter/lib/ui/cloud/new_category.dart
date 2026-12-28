import 'package:flutter/material.dart';

import '../../cloud/cloud_public.dart';
import '../../i18n/tr.dart';
import '../neko_theme.dart';

/// 填新分类的名字。[groups] 是可以放在哪些大类下面，空的就不问。
class NewCategoryFields extends StatelessWidget {
  const NewCategoryFields({
    super.key,
    required this.choice,
    required this.onChanged,
    required this.quota,
    required this.hint,
    this.groups = const [],
  });
  final CategoryChoice choice;
  final ValueChanged<CategoryChoice> onChanged;
  final NewCategoryQuota quota;
  final String hint;
  final List<PublicTag> groups;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final open = quota.left > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextFormField(
          initialValue: choice.newName,
          enabled: open,
          autofocus: true,
          maxLength: quota.maxName,
          decoration: InputDecoration(labelText: tr('新分类的名字')),
          onChanged: (value) => onChanged(CategoryChoice.create(value.trim(), choice.parent)),
        ),
        if (groups.isNotEmpty) ...[
          const SizedBox(height: NekoSpace.xs),
          Wrap(
            spacing: NekoSpace.sm,
            runSpacing: NekoSpace.sm,
            children: [
              for (final (id, label) in [
                ('', tr('单独一类')),
                for (final group in groups) (group.id, tr('放在「{name}」下面', {'name': tr(group.name)})),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: choice.parent == id,
                  onSelected: (_) => onChanged(CategoryChoice.create(choice.newName, id)),
                ),
            ],
          ),
        ],
        const SizedBox(height: NekoSpace.sm),
        Text(
          open ? '$hint ${tr('今天还能新建 {count} 个。', {'count': quota.left})}' : tr('今天新建的分类已经到上限了，明天再来'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: open ? theme.colorScheme.onSurfaceVariant : theme.colorScheme.error,
          ),
        ),
      ],
    );
  }
}

/// 给发布者看的：分类还在等审核，或者没通过和原因。
String newCategoryText(NewCategory note) => !note.refused
    ? tr('新分类「{name}」等待审核', {'name': note.name})
    : note.reason.isEmpty
    ? tr('新分类「{name}」没有通过', {'name': note.name})
    : tr('新分类「{name}」没有通过：{reason}', {'name': note.name, 'reason': note.reason});

class NewCategoryNote extends StatelessWidget {
  const NewCategoryNote(this.note, {super.key});
  final NewCategory note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      newCategoryText(note),
      style: theme.textTheme.bodySmall?.copyWith(
        color: note.refused ? theme.colorScheme.error : theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}
