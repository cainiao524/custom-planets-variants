part of 'main.dart';

const _libertyDay = 3024757915;
const _reckoning = 582317299;

List<String> _decorFeedback(Map report, bool en) {
  String t(String zh, String english) => en ? english : zh;
  if (!report.containsKey('ship')) return const [];
  final title = t('舰内装饰', 'Ship decor');
  final result = switch (report['ship']) {
    'ok' => t('战况已匹配设置', 'War status matches your setting'),
    'capacity' => t(
      '前 8 个活动位置不足，已保留原装饰',
      'No room in the first 8 events. Original decor kept',
    ),
    'events' => t('活动数据不完整，已跳过', 'Skipped due to incomplete events'),
    'clock' => t('缺少有效战争时间，已跳过', 'Skipped due to missing war time'),
    _ => t('未应用', 'Not applied'),
  };
  return ['$title · $result'];
}

class ShipDecorSettings extends StatelessWidget {
  const ShipDecorSettings({
    super.key,
    required this.data,
    required this.atlas,
    required this.en,
    required this.onChange,
    this.report,
  });
  final Json data, atlas;
  final bool en;
  final Map? report;
  final void Function(String key, Object? value) onChange;
  String t(String zh, String english) => en ? english : zh;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final current = data['shipDecor'];
    final rows = atlas['events'] as List?;
    final ids = rows?.map((row) => row is Map ? row['id32'] : null).toList();
    final known = ids != null && ids.every((id) => id is int);
    final official = [
      if (ids?.contains(_libertyDay) == true) t('解放日', 'Liberty Day'),
      if (ids?.contains(_reckoning) == true) t('清算节', 'Festival of Reckoning'),
    ];
    final snapshot = !known
        ? t('等待同步', 'Waiting for event data')
        : official.isEmpty
        ? t('无节日装饰', 'No seasonal decor')
        : official.join(' + ');
    final wanted = [
      if (current == 'both' || current == 'liberty_day') _libertyDay,
      if (current == 'both' || current == 'festival_of_reckoning') _reckoning,
    ];
    final over =
        known &&
        wanted.isNotEmpty &&
        (wanted.any((id) => ids.indexOf(id) >= 8) ||
            ids.length.clamp(0, 8) +
                    wanted.where((id) => !ids.contains(id)).length >
                8);
    final choices = [
      (null, Icons.sync_rounded, t('跟随官方', 'Follow game')),
      ('liberty_day', Icons.flag_outlined, t('解放日', 'Liberty Day')),
      (
        'festival_of_reckoning',
        Icons.ac_unit_rounded,
        t('清算节', 'Festival of Reckoning'),
      ),
      ('both', Icons.celebration_outlined, t('两个节日同时开启', 'Both festivals')),
      ('off', Icons.visibility_off_outlined, t('关闭节日装饰', 'Hide holiday decor')),
    ];
    Widget heading(String value) => Text(
      value,
      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
    );
    Widget note(String value, {bool warning = false}) => Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Text(
        value,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: warning ? colors.error : colors.onSurfaceVariant,
        ),
      ),
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(2, 4, 10, 16),
      children: [
        Row(
          children: [
            Icon(Icons.directions_boat_outlined, color: colors.primary),
            const SizedBox(width: 10),
            Expanded(child: heading(t('超级驱逐舰内饰', 'Super Destroyer interior'))),
          ],
        ),
        note(t('官方活动 · $snapshot', 'Official events · $snapshot')),
        const SizedBox(height: 14),
        Wrap(
          spacing: 9,
          runSpacing: 8,
          children: [
            for (final (mode, icon, label) in choices)
              ChoiceChip(
                key: ValueKey('decor-$mode'),
                label: Text(label),
                selected: current == mode,
                avatar: current == mode ? null : Icon(icon, size: 18),
                onSelected: (_) => onChange('shipDecor', mode),
              ),
          ],
        ),
        note(switch (current) {
          'liberty_day' => t(
            '解放日（自由日）· 旗帜、地毯、派对杯和彩纸炮。',
            'Liberty Day · Flags, carpets, party mugs and confetti cannons.',
          ),
          'festival_of_reckoning' => t(
            '清算节 · 使用舰桥原有的冬季节庆布置。',
            'Festival of Reckoning · Use the ship’s winter holiday decorations.',
          ),
          'both' => t(
            '同时显示两套内饰，部分摆件可能重叠。',
            'Show both sets. Some props may overlap.',
          ),
          'off' => t(
            '隐藏两套节日内饰，保留官方简报和配发。',
            'Hide both sets while keeping official briefings and grants.',
          ),
          _ => t(
            '随官方活动切换。选择其他选项只影响本机战况。',
            'Use the official schedule. Overrides affect only your local war status.',
          ),
        }),
        if (over)
          note(
            t(
              '前 8 个活动位置不足，本次将保留原装饰。',
              'Not enough room in the first 8 events. Original decor will be kept.',
            ),
            warning: true,
          ),
        const Divider(height: 34),
        if (report?.containsKey('ship') == true) ...[
          heading(t('上次战况处理结果', 'Last war update')),
          for (final line in _decorFeedback(report!, en)) note(line),
        ],
        note(
          t(
            '保存后等待战况刷新。若摆件未更新，请重新进入舰桥。',
            'After saving, wait for a war update. Reload the bridge if the props do not change.',
          ),
        ),
      ],
    );
  }
}
