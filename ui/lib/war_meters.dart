part of 'main.dart';

// Only these IDs have a dedicated title in the checked clients.
const _meters = {
  194773219: ('暗物质积聚', 'Dark Energy', 108793, 1000000),
  175685818: ('光能者舰队战力', 'Illuminate Fleet Strength', 1081049, 40000000),
  1053905445: (
    '生化斯坦 · 预备部队',
    'Cyberstan · Forces in Reserve',
    200000000,
    200000000,
  ),
};

List<Json> _meterRows(Json src) => (src['globalResources'] as List? ?? const [])
    .whereType<Map>()
    .map(Json.from)
    .toList();

Json? _meter(Json src, int id) =>
    _meterRows(src).where((x) => x['id32'] == id).firstOrNull;

String _storyName(int? id, bool en) => switch (id) {
  961985913 => en ? 'TCS installation progress' : 'TCS 建设进度',
  1569400648 => en ? 'Gloom research progress' : '“阴霾”研究进展',
  0 => en ? 'High-priority campaign progress' : '首要战役进度',
  _ => en ? 'Follow game' : '沿用游戏',
};

class WarMeterSettings extends StatelessWidget {
  const WarMeterSettings({
    super.key,
    required this.en,
    required this.data,
    required this.atlas,
    required this.onChange,
  });
  final bool en;
  final Json data, atlas;
  final void Function(String, Object?) onChange;
  String t(String zh, String english) => en ? english : zh;

  Future<void> _edit(BuildContext context, int id) async {
    final preset = _meters[id]!;
    final row = _meter(data, id);
    final base = row ?? _meter(atlas, id);
    final result = await showDialog<Json>(
      context: context,
      builder: (context) => _MeterDialog(
        title: en ? preset.$2 : preset.$1,
        en: en,
        reset: row != null,
        initial: {
          'id32': id,
          'currentValue': base?['currentValue'] ?? preset.$3,
          'maxValue': base?['maxValue'] ?? preset.$4,
          'flags': base?['flags'] ?? 0,
          'changePerSecond': base?['changePerSecond'] ?? 0,
        },
      ),
    );
    if (result == null || !context.mounted) return;
    final rows = _meterRows(data)..removeWhere((r) => r['id32'] == id);
    if (result.isNotEmpty) rows.add(result);
    onChange('globalResources', rows.isEmpty ? null : rows);
  }

  @override
  Widget build(BuildContext context) {
    final beat = data['storyBeatId32'] as int?;
    final active = atlas['storyBeatId32'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 10),
        DropdownButtonFormField<int>(
          key: ValueKey('story-$beat'),
          initialValue: beat ?? -1,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: t('剧情战役进度标题', 'Story campaign progress title'),
          ),
          items: [
            for (final id in [-1, 0, 961985913, 1569400648])
              DropdownMenuItem(
                value: id,
                child: Text(
                  _storyName(id, en),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (v) => onChange('storyBeatId32', v == -1 ? null : v),
        ),
        const SizedBox(height: 8),
        Text(
          t(
            '对所有剧情战役生效。请在星球设置中选择“剧情战役”。标题不改变任务池。',
            'Applies to all story campaigns. Choose Story campaign on the planet. The title does not change missions.',
          ),
        ),
        if (active is int)
          Text(
            t('原战况剧情编号 · $active', 'Base story ID · $active'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        const SizedBox(height: 14),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text(t('全局资源计量', 'Global resource meters')),
          subtitle: Text(
            t(
              '设置资源数值后，可在星球设置中关联事件。',
              'Configure a meter here and link it from the planet editor.',
            ),
          ),
          children: [
            for (final entry in _meters.entries)
              Builder(
                builder: (context) {
                  final id = entry.key;
                  final override = _meter(data, id);
                  final meter = override ?? _meter(atlas, id);
                  return ListTile(
                    key: ValueKey('meter-$id'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(en ? entry.value.$2 : entry.value.$1),
                    subtitle: Text(
                      meter == null
                          ? t('沿用游戏 · 暂无读数', 'Follow game · No reading')
                          : '${override == null ? t("原战况", "Base") : t("自定义", "Override")} · ${meter["currentValue"]} / ${meter["maxValue"]}',
                    ),
                    trailing: const Icon(Icons.edit_outlined),
                    onTap: () => _edit(context, id),
                  );
                },
              ),
            Text(
              t(
                '暗物质与舰队共用位置，舰队优先。预备部队单独显示。修改计量不会自动结算战役。',
                'The fleet takes precedence over Dark Energy. Reserves use a separate meter. Changes do not complete campaigns.',
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _MeterDialog extends StatefulWidget {
  const _MeterDialog({
    required this.en,
    required this.title,
    required this.initial,
    required this.reset,
  });
  final bool en, reset;
  final String title;
  final Json initial;
  @override
  State<_MeterDialog> createState() => _MeterDialogState();
}

class _MeterDialogState extends State<_MeterDialog> {
  late final values = {
    for (final k in ['currentValue', 'maxValue', 'changePerSecond'])
      k: widget.initial[k].toString(),
  };
  String? error;
  String t(String zh, String en) => widget.en ? en : zh;
  void save() {
    final cur = int.tryParse(values['currentValue']!);
    final max = int.tryParse(values['maxValue']!);
    final rate = double.tryParse(values['changePerSecond']!);
    if (cur == null ||
        max == null ||
        cur < 0 ||
        max < 1 ||
        cur > max ||
        max > 2147483647 ||
        rate == null ||
        !rate.isFinite ||
        rate.abs() > 2147483647) {
      setState(
        () => error = t(
          '请填写有效数值。上限为正整数，当前值须在 0 和上限之间。',
          'Enter valid numbers. Maximum must be positive and current must be between zero and maximum.',
        ),
      );
      return;
    }
    Navigator.pop(context, <String, dynamic>{
      ...widget.initial,
      'currentValue': cur,
      'maxValue': max,
      'changePerSecond': rate,
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('ID ${widget.initial["id32"]}'),
          for (final entry in {
            'currentValue': t('当前值', 'Current'),
            'maxValue': t('上限', 'Maximum'),
            'changePerSecond': t('每秒变动', 'Change per second'),
          }.entries)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: TextFormField(
                key: ValueKey(entry.key),
                initialValue: values[entry.key],
                decoration: InputDecoration(labelText: entry.value),
                keyboardType: const TextInputType.numberWithOptions(
                  signed: true,
                  decimal: true,
                ),
                onChanged: (v) => values[entry.key] = v,
              ),
            ),
          if (error != null)
            Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
    ),
    actions: [
      if (widget.reset)
        TextButton(
          onPressed: () => Navigator.pop(context, <String, dynamic>{}),
          child: Text(t('恢复原战况', 'Use original')),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(t('取消', 'Cancel')),
      ),
      FilledButton(onPressed: save, child: Text(t('应用到草稿', 'Apply to draft'))),
    ],
  );
}

class PlanetResourceLink extends StatelessWidget {
  const PlanetResourceLink({
    super.key,
    required this.en,
    required this.draft,
    required this.galaxy,
    required this.atlas,
    required this.onChange,
  });
  final bool en;
  final Json draft, galaxy, atlas;
  final ValueChanged<Json?> onChange;
  String t(String zh, String english) => en ? english : zh;
  @override
  Widget build(BuildContext context) {
    final link = draft['resource_event'] as Map?;
    final id = link?['globalResourceId'] as int?;
    final kind = link?['eventType'];
    final selected = link == null
        ? 0
        : (kind == 2 && id == 194773219) || (kind == 3 && id == 175685818)
        ? kind as int
        : -1;
    final available =
        id != null && (_meter(galaxy, id) ?? _meter(atlas, id)) != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<int>(
          key: ValueKey('link-$selected'),
          isExpanded: true,
          initialValue: selected,
          decoration: InputDecoration(
            labelText: t('全局资源关联（实验性）', 'Global resource link (experimental)'),
          ),
          items: [
            DropdownMenuItem(
              value: 0,
              child: Text(t('沿用原事件', 'Keep original event')),
            ),
            DropdownMenuItem(
              value: 2,
              child: Text(t('光能者入侵 · 暗物质积聚', 'Invasion · Dark Energy')),
            ),
            DropdownMenuItem(
              value: 3,
              child: Text(t('光能者舰队战力', 'Illuminate Fleet Strength')),
            ),
            if (selected == -1)
              DropdownMenuItem(
                value: -1,
                child: Text(
                  t('自定义事件 $kind · #$id', 'Custom event $kind · #$id'),
                ),
              ),
          ],
          onChanged: (v) {
            if (v == null || v == -1) return;
            onChange(
              v == 0
                  ? null
                  : {
                      'eventType': v,
                      'globalResourceId': v == 2 ? 194773219 : 175685818,
                      'potentialBuildUp': v == 2 ? 12 : 0,
                    },
            );
          },
        ),
        if (link != null) ...[
          const SizedBox(height: 8),
          Text(
            t(
              '事件 $kind · 资源 #$id。已有其他事件时保留原事件。',
              'Event $kind · Resource #$id. Other active events are preserved.',
            ),
          ),
          if (selected == 2 || selected == 3)
            Text(
              t(
                '建议选择光能者。新事件持续 48 小时，启用期间到期自动续期。',
                'Use the Illuminate faction for these presets. New events renew every 48 hours while enabled.',
              ),
            ),
          if (!available)
            Text(
              t(
                '未找到对应资源。请先在「全星系规则」的「全局资源计量」中配置，未下发时跳过关联。',
                'No matching meter. Configure it in Galaxy rules. The link waits until the resource is present.',
              ),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          if (kind == 2)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: TextFormField(
                key: ValueKey('buildup-$id'),
                initialValue: '${link["potentialBuildUp"] ?? 0}',
                decoration: InputDecoration(
                  labelText: t('潜在累积量', 'Potential build-up'),
                ),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                onChanged: (v) {
                  final amount = num.tryParse(v);
                  onChange({
                    ...Json.from(link),
                    'potentialBuildUp': amount != null && amount.isFinite
                        ? amount
                        : -1,
                  });
                },
              ),
            ),
        ],
        const SizedBox(height: 10),
      ],
    );
  }
}
