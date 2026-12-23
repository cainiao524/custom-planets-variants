part of 'main.dart';

// Only the saved list owned by this editor may be changed. Inherited grants
// stay in their original scope even when the same MixID is selected locally.
class _RewardIndex {
  _RewardIndex(List<Json> effects, Json atlas)
    : rows = {
        for (final row in [...effects, ..._extraRows(atlas)])
          if (row['effectType'] == 32) row['id'] as int: row,
      };
  final Map<int, Json> rows;

  int? mix(int id) =>
      (rows[id]?['mixId'] ?? rows[id]?['stratagemMixId']) as int?;

  // Unknown MixIDs must not collapse unrelated official effects.
  int key(int id) => (mix(id) ?? 0) > 0 ? mix(id)! : -id;

  Set<int> dedupe(Set<int> ids) {
    final seen = <int>{};
    return {
      for (final id in ids)
        if (seen.add(key(id))) id,
    };
  }

  void choose(Set<int> ids, int id) {
    if (rows.containsKey(id)) ids.removeWhere((n) => key(n) == key(id));
    ids.add(id);
  }
}

Set<int> _eventIds(Json atlas, {int? planet}) => {
  for (final row in atlas['events'] ?? [])
    if (_readIds(row['planetIndices']).isEmpty ||
        (planet != null && _readIds(row['planetIndices']).contains(planet)))
      ..._readIds(row['effectIds']),
};

// Use the same precedence as the live proxy. These are estimates based on the
// latest snapshot; an unresolved entry or an overfull planet can still be skipped.
class _RewardPreview {
  _RewardPreview({
    required this.index,
    required Json atlas,
    required Json galaxy,
    required Set<int> selected,
    int? planet,
    Set<int> native = const {},
    Set<int> blocked = const {},
    Set<int> trials = const {},
    List<Json> trialOptions = const [],
    Iterable<int> manualItems = const [],
  }) {
    final exclusions = {..._readIds(galaxy['blocked']), ...blocked};
    void add(Iterable<int> ids, String source) {
      for (final id in ids) {
        if (!index.rows.containsKey(id)) continue;
        // Explicit planet selections are applied after the official event
        // filter and can restore a grant disabled for the rest of the galaxy.
        if (source != 'local' && exclusions.contains(id)) continue;
        final k = index.key(id);
        grants.putIfAbsent(k, () => (source, id));
      }
    }

    add(_eventIds(atlas, planet: planet), 'event');
    if (planet == null) {
      add(selected, 'global');
      return;
    }
    if (galaxy['stationOff'] != true && !exclusions.contains(1217)) {
      for (final s in atlas['stations'] ?? []) {
        if (s['planetIndex'] == planet) {
          add(_readIds(s['activeEffectIds']), 'DSS');
        }
      }
    }
    add(native, 'native');
    add(selected, 'local');
    add(_readIds(galaxy['effects']), 'global');
    final byType = {
      for (final item in trialOptions) item['stratagemTypeId']: item,
    };
    for (final type in _withRearm(trials)) {
      final extension = _extensionTypes.indexOf(type);
      final mixId =
          byType[type]?['mixId'] as int? ??
          (extension < 0 ? null : index.mix(9001 + extension));
      final k = mixId ?? -(_manualItemBase + type);
      grants.putIfAbsent(k, () => ('trial', type));
    }
    // Manual item IDs are pending until the live item catalog resolves them.
    pending = manualItems.toSet().length;
  }

  final _RewardIndex index;
  final grants = <int, (String, int)>{};
  int pending = 0;
  int get count => grants.length;
  int get inherited => grants.values.where((r) => r.$1 == 'global').length;
}

class _RewardPicker extends StatefulWidget {
  const _RewardPicker({
    required this.en,
    required this.preview,
    required this.selected,
    required this.toggle,
    required this.clear,
    required this.preRegister,
  });
  final bool en, preRegister;
  final _RewardPreview preview;
  final Set<int> selected;
  final ValueChanged<int> toggle;
  final VoidCallback clear;

  @override
  State<_RewardPicker> createState() => _RewardPickerState();
}

class _RewardPickerState extends State<_RewardPicker> {
  String query = '', group = 'all';
  String t(String zh, String en) => widget.en ? en : zh;

  @override
  Widget build(BuildContext context) {
    final p = widget.preview;
    final index = p.index;
    final owned = widget.selected.where(index.rows.containsKey).toSet();
    final selected = {for (final i in owned) index.key(i): i};
    final sourceNames = {
      'event': t('官方事件', 'War event'),
      'DSS': 'DSS',
      'native': t('星球原有', 'Native'),
      'global': t('全局配发', 'Global'),
      'local': t('星球配发', 'Local'),
      'trial': t('战备试验', 'Trial'),
    };
    final filters = {
      'all': t('全部', 'All'),
      'mine': t('已选', 'Selected'),
      'active': t('预计配发', 'Combined'),
      if (index.rows.values.any((r) => r['archived'] == true))
        'archive': t('永久归档', 'Archive'),
      'official': t('官方', 'Official'),
      'buzzard': t('秃鹫', 'Buzzard'),
      'combat': t('常规', 'Combat'),
      'special': t('特殊', 'Special'),
      'mission': t('任务', 'Mission'),
    };
    final results = <int, int>{};
    final search = query.trim().toLowerCase();
    for (final entry in index.rows.entries) {
      final id = entry.key, row = entry.value, k = index.key(id);
      final source = p.grants[k];
      final include = switch (group) {
        'all' => true,
        'mine' => owned.contains(id),
        'active' => source != null,
        'official' => row['extended'] != true,
        'archive' => row['archived'] == true,
        _ => row['family'] == group,
      };
      if (!include) continue;
      if (search.startsWith('#')) {
        if ('$id' != search.substring(1) && !_archiveMatches(row, search)) {
          continue;
        }
      } else if (!_archiveMatches(row, search) &&
          !matches(row, search) &&
          (index.mix(id) == null || index.mix(id) != int.tryParse(search))) {
        continue;
      }
      // Prefer the explicit selection, then the effective grant. A specific
      // ID or category search can still select a different alias.
      if (group == 'archive') {
        // Show each allowance variant, even when two entries share a MixID.
        results[-id] = id;
      } else if (owned.contains(id) ||
          (!owned.contains(results[k]) &&
              (source?.$2 == id ||
                  !results.containsKey(k) ||
                  (row['archived'] == true &&
                      index.rows[results[k]]?['catalogMissing'] == true)))) {
        results[k] = id;
      }
    }
    final ids = results.values.toList();
    final colors = Theme.of(context).colorScheme;
    final high = p.count > 6;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                t(
                  '本星球 ${owned.length} · 继承全局 ${p.inherited} · 预计 ${p.count} 项',
                  '${owned.length} local · ${p.inherited} inherited · ${p.count} total',
                ),
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            TextButton(
              onPressed: owned.isEmpty ? null : widget.clear,
              child: Text(t('清空自选', 'Clear picks')),
            ),
          ],
        ),
        Text(
          [
            if (high)
              t(
                '建议单局不超过 6 项，过多可能导致崩溃。',
                'More than 6 grants may cause a crash.',
              ),
            if (p.pending > 0)
              t(
                '另有 ${p.pending} 个手动 ID 待匹配。',
                '${p.pending} manual IDs pending.',
              ),
            if (!widget.preRegister)
              t(
                '预注册已关，新扩展需重进游戏。',
                'Restart for new extras when pre-registration is off.',
              )
            else if (!high)
              t(
                '按 MixID 去重。已注册项目保存后随战况刷新。',
                'MixID duplicates merge. Registered picks apply on the next refresh.',
              ),
          ].join(' '),
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: high ? colors.error : colors.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          key: const ValueKey('reward-search'),
          decoration: InputDecoration(
            prefixIcon: const Icon(Icons.search),
            hintText: t('搜战备名称、#编号或 MixID', 'Search name, #ID or MixID'),
            isDense: true,
          ),
          onChanged: (s) => setState(() => query = s),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final f in filters.entries)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(f.value),
                    selected: group == f.key,
                    onSelected: (_) => setState(() => group = f.key),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: ids.isEmpty
              ? Center(child: Text(t('没有符合条件的战备', 'No matching rewards')))
              : ListView.builder(
                  key: ValueKey((group, query)),
                  itemCount: ids.length,
                  itemBuilder: (context, i) {
                    final id = ids[i], row = index.rows[id]!, k = index.key(id);
                    final mix = index.mix(id), source = p.grants[k];
                    final uses = row['uses'] as int? ?? 0;
                    final details = [
                      '#$id',
                      if (row['archived'] == true)
                        ..._archiveDetails(row, widget.en)
                      else
                        row['extended'] == true
                            ? t('扩展', 'Extra')
                            : t('官方', 'Official'),
                      if (uses > 0 && row['archived'] != true)
                        t('$uses 次', '$uses uses'),
                      if (mix != null) 'MixID $mix',
                      if (source != null)
                        '${sourceNames[source.$1]} #${source.$2}',
                      if (selected[k] != null && selected[k] != id)
                        t('改选将替代 #${selected[k]}', 'Replaces #${selected[k]}'),
                      if (owned.contains(id) && source == null)
                        t('已停用', 'Blocked'),
                    ];
                    return CheckboxListTile(
                      key: ValueKey('reward-$id'),
                      contentPadding: EdgeInsets.zero,
                      value: owned.contains(id),
                      onChanged: (_) => widget.toggle(id),
                      title: Text(recordName(row, widget.en)),
                      subtitle: Text(details.join('  ·  ')),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
