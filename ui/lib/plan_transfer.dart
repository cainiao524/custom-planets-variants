part of 'main.dart';

class PlanTransferDialog extends StatefulWidget {
  const PlanTransferDialog({
    super.key,
    required this.importing,
    required this.english,
    required this.preview,
    required this.planetName,
    required this.terrainLabels,
    this.fileName,
  });
  final bool importing, english;
  final Json preview;
  final String Function(int) planetName;
  final Map<int, String> terrainLabels;
  final String? fileName;

  @override
  State<PlanTransferDialog> createState() => _PlanTransferDialogState();
}

class _PlanTransferDialogState extends State<PlanTransferDialog> {
  String t(String zh, String en) => widget.english ? en : zh;
  late final doc = Json.from(widget.preview['document']);
  late final local = Json.from(widget.preview['current']);
  Map<int, Json> index(dynamic rows, String key) => {
    for (final r in (rows as List? ?? const [])) r[key] as int: Json.from(r),
  };
  late final plans = index(doc['targets'], 'planet');
  late final terrains = index(doc['terrain']?['changes'], 'targetIndex');
  late final oldPlans = index(local['targets'], 'planet');
  late final oldTerrains = index(local['terrain']?['changes'], 'targetIndex');
  late final selected = {...plans.keys, ...terrains.keys};
  late bool withPlans = plans.isNotEmpty;
  late bool withTerrain = terrains.isNotEmpty;
  late bool withGalaxy = (doc['galaxy'] as Map?)?.isNotEmpty ?? false;
  bool replace = false;

  @override
  Widget build(BuildContext context) {
    final importing = widget.importing;
    final ids = <int>{
      if (withPlans) ...plans.keys,
      if (withTerrain) ...terrains.keys,
    }.toList()..sort();
    final planIds = withPlans
        ? plans.keys.toSet().intersection(selected)
        : <int>{};
    final terrainIds = withTerrain
        ? terrains.keys.toSet().intersection(selected)
        : <int>{};
    final outgoing = <String, dynamic>{
      'schema': 2,
      if (planIds.isNotEmpty) 'targets': [for (final i in planIds) plans[i]],
      if (terrainIds.isNotEmpty)
        'terrain': {
          ...Json.from(doc['terrain']),
          'changes': [for (final i in terrainIds) terrains[i]],
        },
      if (withGalaxy) 'galaxy': doc['galaxy'],
    };
    final removedPlans = replace && planIds.isNotEmpty
        ? oldPlans.keys.toSet().difference(planIds)
        : <int>{};
    final removedTerrains = replace && terrainIds.isNotEmpty
        ? oldTerrains.keys.toSet().difference(terrainIds)
        : <int>{};
    final canSubmit = outgoing.length > 1;
    final all = ids.every(selected.contains);
    Widget section(String name, bool value, ValueChanged<bool> set) =>
        FilterChip(
          label: Text(name),
          selected: value,
          onSelected: (v) => setState(() => set(v)),
        );
    String actionName(bool existing) =>
        existing ? t('覆盖', 'Update') : t('新增', 'Add');
    final warnings = [
      if (widget.preview['warning'] != null)
        t('地形不兼容，已跳过。', 'Incompatible terrain was skipped.') +
            widget.preview['warning'].toString(),
      if (importing &&
          withGalaxy &&
          (local['galaxy'] as Map?)?.isNotEmpty == true)
        t('全星系设置将整组覆盖。', 'Galaxy settings will be replaced as a group.'),
      if (removedPlans.isNotEmpty)
        t('将移除星球方案 ', 'Remove plans ') +
            removedPlans.map((i) => '#$i').join(', '),
      if (removedTerrains.isNotEmpty)
        t('将恢复这些星球的地形设置 ', 'Remove terrain overrides ') +
            removedTerrains.map((i) => '#$i').join(', '),
    ];
    return AlertDialog(
      title: Text(
        importing ? t('预览导入', 'Review import') : t('导出方案', 'Export plans'),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
      scrollable: true,
      content: SizedBox(
        width: 600,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.fileName != null)
              Text(
                widget.fileName!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            Text(
              t(
                '仅分享勾选内容。军械库、独立战备试验和本机设置不会随文件传输。',
                'Only selected sections are shared. Armory, local trials and app settings stay local.',
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (plans.isNotEmpty)
                  section(
                    t('星球与作战', 'Planet plans'),
                    withPlans,
                    (v) => withPlans = v,
                  ),
                if (terrains.isNotEmpty)
                  section(
                    t('地形', 'Terrain'),
                    withTerrain,
                    (v) => withTerrain = v,
                  ),
                if ((doc['galaxy'] as Map?)?.isNotEmpty == true)
                  section(
                    t('全星系', 'Galaxy'),
                    withGalaxy,
                    (v) => withGalaxy = v,
                  ),
              ],
            ),
            if (plans.isEmpty &&
                terrains.isEmpty &&
                (doc['galaxy'] as Map?)?.isNotEmpty != true)
              Text(t('没有可用的方案。', 'No plans available.')),
            if (importing && ids.isNotEmpty) ...[
              const SizedBox(height: 10),
              SegmentedButton<bool>(
                segments: [
                  ButtonSegment(value: false, label: Text(t('合并', 'Merge'))),
                  ButtonSegment(value: true, label: Text(t('替换', 'Replace'))),
                ],
                selected: {replace},
                onSelectionChanged: (v) => setState(() => replace = v.single),
              ),
              const SizedBox(height: 8),
              Text(
                replace
                    ? t(
                        '所选类别只保留本次勾选的记录。',
                        'Keep only selected entries in the included sections.',
                      )
                    : t(
                        '同号记录用文件中的设置覆盖，其余保留。',
                        'Update matching records and keep the rest.',
                      ),
              ),
            ],
            if (ids.isNotEmpty) ...[
              const Divider(),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      t(
                        '方案 ${planIds.length}  ·  地形 ${terrainIds.length}',
                        '${planIds.length} plans  ·  ${terrainIds.length} terrains',
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      if (all) {
                        selected.removeAll(ids);
                      } else {
                        selected.addAll(ids);
                      }
                    }),
                    child: Text(
                      all ? t('取消全选', 'Clear all') : t('全选', 'Select all'),
                    ),
                  ),
                ],
              ),
              SizedBox(
                height: (ids.length * 76.0)
                    .clamp(0.0, MediaQuery.sizeOf(context).height * .33)
                    .toDouble(),
                child: ListView.builder(
                  primary: false,
                  itemCount: ids.length,
                  itemBuilder: (_, n) {
                    final i = ids[n];
                    final source = terrains[i]?['sourceSettingsHash'];
                    final title =
                        plans[i]?['atlas']?['name'] ?? widget.planetName(i);
                    final pieces = [
                      if (withPlans && plans.containsKey(i))
                        [
                          if (importing) actionName(oldPlans.containsKey(i)),
                          t(
                            '${plans[i]!['effects'].length} 项词条',
                            '${plans[i]!['effects'].length} effects',
                          ),
                          if (plans[i]!['enabled'] == false)
                            t('已停用', 'Disabled'),
                        ].join(' '),
                      if (withTerrain && terrains.containsKey(i))
                        [
                          if (importing) actionName(oldTerrains.containsKey(i)),
                          t('地形', 'Terrain'),
                          widget.terrainLabels[source] ?? '$source',
                        ].join(' '),
                    ];
                    return CheckboxListTile(
                      key: ValueKey('transfer-$i'),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(title == '#$i' ? title : '#$i  $title'),
                      subtitle: Text(pieces.join('  ·  ')),
                      value: selected.contains(i),
                      onChanged: (v) => setState(() {
                        if (v == true) {
                          selected.add(i);
                        } else {
                          selected.remove(i);
                        }
                      }),
                    );
                  },
                ),
              ),
            ],
            for (final warning in warnings)
              Text(
                warning,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('取消', 'Cancel')),
        ),
        FilledButton(
          onPressed: !canSubmit
              ? null
              : () => Navigator.pop(context, <String, dynamic>{
                  'document': outgoing,
                  if (importing) 'mode': replace ? 'replace' : 'merge',
                }),
          child: Text(importing ? t('确认导入', 'Import') : t('选择保存位置', 'Save as')),
        ),
      ],
    );
  }
}
