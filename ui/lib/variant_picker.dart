part of 'main.dart';

/// HostOps groups share the same selection as single IDs in the effect editor.
class _VariantPicker extends StatelessWidget {
  const _VariantPicker({
    required this.variants,
    required this.byId,
    required this.library,
    required this.showDetails,
    required this.allowBatch,
  });

  final List<Json> variants;
  final Map<dynamic, Json> byId;
  final EffectLibrary library;
  final ValueChanged<Json> showDetails;
  final bool allowBatch;

  String t(String zh, String en) => library.en ? en : zh;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scale = math.max(
        1.0,
        MediaQuery.textScalerOf(context).scale(14) / 14,
      );
      final columns = ((box.maxWidth + 8) / ((library.en ? 236 : 182) * scale))
          .floor()
          .clamp(1, 4);
      final width = (box.maxWidth - 8 * (columns - 1)) / columns;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final id in [2, 3, 4, 0])
            if (variants.any((r) => r['faction'] == id))
              section(
                context,
                id,
                variants.where((r) => r['faction'] == id).toList(),
                width,
              ),
        ],
      );
    },
  );

  Widget section(BuildContext context, int id, List<Json> rows, double width) {
    final colors = Theme.of(context).colorScheme;
    final icon = switch (id) {
      2 => Icons.bug_report_outlined,
      3 => Icons.smart_toy_outlined,
      4 => Icons.visibility_outlined,
      _ => Icons.public_outlined,
    };
    // Candidates are deliberately opt-in, even when their faction is selected.
    final batch = rows.where((r) => r['basis'] == 'hostops-menu').toList();
    final missing = batch
        .where((r) => !library.linkedGroups.contains(r['key']))
        .length;
    final action = library.onToggleBatch;
    final name = _variantFactions[id]![library.en ? 1 : 0];
    return Padding(
      key: ValueKey('variant-section-$id'),
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 32,
            child: Row(
              children: [
                Icon(icon, size: 18, color: colors.onSurfaceVariant),
                const SizedBox(width: 6),
                Text(
                  name,
                  style: Theme.of(
                    context,
                  ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(width: 8),
                Text(
                  '${rows.length}',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(child: Divider()),
                if (allowBatch && action != null && batch.length > 1)
                  Tooltip(
                    message: t(
                      '仅包含本阵营的 HostOps F11 组合，候选项须单独勾选。',
                      'HostOps F11 groups only. Select candidates individually.',
                    ),
                    child: TextButton.icon(
                      key: ValueKey('variant-batch-$id'),
                      onPressed: () => action(batch),
                      style: TextButton.styleFrom(
                        foregroundColor: missing == 0
                            ? colors.onSurfaceVariant
                            : colors.primary,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: Icon(
                        missing == 0
                            ? Icons.remove_circle_outline
                            : Icons.add_rounded,
                        size: 17,
                      ),
                      label: Text(
                        missing == 0
                            ? t(
                                '移除 ${batch.length} 组',
                                'Remove ${batch.length} groups',
                              )
                            : t(
                                '加入 $missing 组',
                                missing == 1
                                    ? 'Add 1 group'
                                    : 'Add $missing groups',
                              ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final row in rows)
                SizedBox(width: width, child: tile(context, row)),
            ],
          ),
        ],
      ),
    );
  }

  Widget tile(BuildContext context, Json variant) {
    final colors = Theme.of(context).colorScheme;
    final name = variant[library.en ? 'nameEn' : 'nameZhHans'] as String;
    final ids = (variant['effectIds'] as List).cast<int>();
    final selected = ids.where(library.selected.contains).length;
    final linked = library.linkedGroups.contains(variant['key']);
    final missing = ids.where((id) => byId[id]?['catalogMissing'] == true);
    final changed = ids.where((id) => byId[id]?['identityChanged'] == true);
    final candidate = variant['basis'] == 'cpv-addition-candidate';
    final original = ids.any(library.original.contains);
    final toggle = library.onToggleGroup;
    final numbers = '#${ids.join(' + ')}';
    final problem = missing.isNotEmpty
        ? t(
            '当前目录缺少 ${missing.map((id) => '#$id').join(', ')}',
            'Missing from current catalog: ${missing.map((id) => '#$id').join(', ')}',
          )
        : changed.isNotEmpty
        ? '${t("定义不符", "Definition mismatch")} ${changed.map((id) => '#$id').join(', ')}'
        : null;
    final state = linked
        ? t('整组套用', 'Linked')
        : selected == ids.length
        ? t('单独选择', 'Individual IDs')
        : selected > 0
        ? t(
            '已选 $selected/${ids.length} · 补齐',
            '$selected/${ids.length} · Complete',
          )
        : null;
    final label = [
      if (candidate) t('CPV 候选', 'CPV candidate'),
      ?state,
      if (original && state == null && !candidate) t('含原有词条', 'Original IDs'),
    ];
    final paired = variant['legacyMarkerId'] != null;
    final detail = paired && linked
        ? t('整组套用 · $numbers', 'Linked · $numbers')
        : label.isEmpty
        ? numbers
        : label.join(' · ');
    final hint = [
      '$name  $numbers',
      if (paired)
        t(
          '生成调整 #${ids.first} · 星图标记 #${ids.last}',
          'Spawn modifier #${ids.first} · Map marker #${ids.last}',
        ),
      ?problem,
      if (original) t('含原有词条', 'Includes original IDs'),
      if (candidate) t('CPV 候选，须单独选择', 'CPV candidate. Select separately.'),
      if (toggle != null)
        linked ? t('移除整组', 'Remove group') : t('加入整组', 'Add group'),
    ].join('\n');
    final border = RoundedRectangleBorder(
      side: BorderSide(color: linked ? colors.primary : colors.outlineVariant),
      borderRadius: BorderRadius.circular(12),
    );
    return Material(
      color: linked ? colors.primaryContainer : colors.surfaceContainerLow,
      shape: border,
      child: InkWell(
        key: ValueKey<String>(variant['key'] as String),
        customBorder: border,
        onTap: toggle == null
            ? () => showDetails(variant)
            : () => toggle(variant),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          child: Row(
            children: [
              if (toggle != null)
                Checkbox(
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.compact,
                  tristate: true,
                  value: linked
                      ? true
                      : selected == 0
                      ? false
                      : null,
                  semanticLabel: name,
                  onChanged: (_) => toggle(variant),
                )
              else
                const SizedBox(width: 8),
              const SizedBox(width: 3),
              Expanded(
                child: Tooltip(
                  message: hint,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          height: 1.3,
                          fontWeight: FontWeight.w600,
                          color: linked
                              ? colors.onPrimaryContainer
                              : colors.onSurface,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        problem ?? detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.3,
                          color: problem != null
                              ? colors.error
                              : linked
                              ? colors.onPrimaryContainer
                              : colors.onSurfaceVariant,
                        ),
                      ),
                      if (problem != null && state != null)
                        Text(
                          state,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11.5),
                        ),
                    ],
                  ),
                ),
              ),
              SizedBox(
                width: 28,
                height: 34,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.info_outline_rounded, size: 16),
                  color: linked
                      ? colors.onPrimaryContainer
                      : colors.onSurfaceVariant,
                  tooltip: t('查看组合成员', 'View group members'),
                  onPressed: () => showDetails(variant),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
