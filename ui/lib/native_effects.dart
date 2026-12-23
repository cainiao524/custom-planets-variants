part of 'main.dart';

/// The same saved choice applies to the whole planet, from every editor tab.
class _EffectModeSelector extends StatelessWidget {
  const _EffectModeSelector({
    required this.en,
    required this.replace,
    required this.onChanged,
  });

  final bool en, replace;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => SegmentedButton<bool>(
    showSelectedIcon: false,
    style: SegmentedButton.styleFrom(
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 12),
    ),
    segments: [
      ButtonSegment(
        value: false,
        icon: const Icon(Icons.add_rounded, size: 18),
        label: Text(en ? 'Append' : '在官方基础上追加'),
        tooltip: en
            ? 'Keep current official effects and add unique selections.'
            : '保留官方每次刷新的词条，追加所选词条并去重。',
      ),
      ButtonSegment(
        value: true,
        icon: const Icon(Icons.swap_horiz_rounded, size: 18),
        label: Text(en ? 'Replace all' : '全部覆盖'),
        tooltip: en
            ? 'Replace native effects and inherit global rewards.'
            : '覆盖官方词条，仍继承全局奖励战备。',
      ),
    ],
    selected: {replace},
    onSelectionChanged: onChanged == null
        ? null
        : (value) => onChanged!(value.single),
  );
}

class _NativeEffects extends StatelessWidget {
  const _NativeEffects({
    required this.en,
    required this.observed,
    this.publicUpdated,
    required this.date,
    required this.native,
    required this.selected,
    required this.effects,
    required this.replace,
    required this.onToggle,
    required this.onAddAll,
    required this.blocked,
    this.onBlock,
  });

  final bool en, observed, replace;
  final num? publicUpdated;
  final String? date;
  final Set<int> native, selected, blocked;
  final ValueChanged<int>? onBlock;
  final List<Json> effects;
  final ValueChanged<int> onToggle;
  final VoidCallback onAddAll;
  String t(String zh, String en) => this.en ? en : zh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final source = publicUpdated != null
        ? '${t("官方公开快照", "Public snapshot")} · ${_snapshotTime(publicUpdated)}'
        : observed
        ? t('上次战况 · 修改前', 'Last status · Before edits')
        : date == null
        ? t('暂无官方词条记录', 'No recorded official effects')
        : "${t('内置快照', 'Built-in snapshot')} · $date";
    final byId = {for (final row in effects) row['id']: row};
    final ids = native.toList()..sort();
    return ListView(
      padding: const EdgeInsets.only(bottom: 12),
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: colors.primaryContainer.withValues(alpha: .55),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  replace
                      ? t('自行选择要保留的词条', 'Choose effects to keep')
                      : t('保留官方词条并追加', 'Keep official effects and add more'),
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                Text(
                  replace
                      ? t(
                          '仍继承全局奖励战备。勾选下方想保留的官方词条，或在「效果」里添加其他词条。留空会清空本星球的官方词条。',
                          'Global rewards still apply. Select official effects to retain, or choose others in Effects. An empty selection clears native planet effects.',
                        )
                      : t(
                          '每次刷新都保留全部官方词条，再追加你在「效果」里选择的词条，重复编号只生效一次。要自行选择保留哪些词条，请在下方切换到「全部覆盖」。',
                          'Every refresh keeps the current official effects and adds your selections once. Switch to Replace all below to choose which official IDs to keep.',
                        ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Icon(
              observed ? Icons.history : Icons.offline_pin_outlined,
              size: 19,
              color: colors.primary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '$source  ·  ${ids.length}',
                style: theme.textTheme.titleSmall,
              ),
            ),
            if (replace && ids.isNotEmpty)
              TextButton.icon(
                icon: const Icon(Icons.playlist_add_rounded),
                onPressed: selected.containsAll(ids) ? null : onAddAll,
                label: Text(t('全部加入已选', 'Add all to selection')),
              ),
          ],
        ),
        if (ids.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(
              observed
                  ? t('上次战况中没有官方词条。', 'No official effects in the last status.')
                  : t(
                      '可以提前选好保存方式和词条。战况刷新后会在这里显示原始列表。',
                      'You can save a mode and effects now. The original list will appear after a status refresh.',
                    ),
            ),
          ),
        for (final id in ids)
          ListTile(
            key: ValueKey('official-effect-$id'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            leading: replace
                ? Checkbox(
                    value: selected.contains(id),
                    onChanged: (_) => onToggle(id),
                  )
                : Icon(
                    blocked.contains(id)
                        ? Icons.block
                        : Icons.check_circle_outline_rounded,
                    color: colors.primary,
                  ),
            title: Text(
              byId.containsKey(id)
                  ? '${recordName(byId[id]!, en)}  #$id'
                  : '#$id',
            ),
            subtitle: Text(
              replace
                  ? (selected.contains(id)
                        ? t('已加入方案', 'Selected')
                        : t('未选中', 'Not selected'))
                  : blocked.contains(id)
                  ? t('本星球已停用原生项', 'Disabled here')
                  : t('随官方战况保留', 'Kept when present in official status'),
            ),
            trailing: replace || onBlock == null
                ? null
                : TextButton(
                    onPressed: () => onBlock!(id),
                    child: Text(
                      blocked.contains(id)
                          ? t('恢复', 'Restore')
                          : t('停用', 'Disable'),
                    ),
                  ),
            onTap: replace ? () => onToggle(id) : null,
          ),
      ],
    );
  }
}
