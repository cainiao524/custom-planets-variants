part of 'main.dart';

// Identify the definition being selected, independently of who grants it
// (event, planet, global pick) or which other IDs share its MixID.
enum _GrantKind {
  official('官方词条', 'Official effect'),
  custom('CPV 自定义', 'CPV custom'),
  archive('CPV 归档', 'CPV archive'),
  trial('CPV 试验', 'CPV trial');

  const _GrantKind(this.zh, this.en);
  final String zh, en;
  String label(bool english) => english ? en : zh;

  static _GrantKind of(Json row) {
    if (row['archived'] == true) return archive;
    return row['extended'] == true ? custom : official;
  }

  // Exact source searches take priority over references in the description.
  // An official effect may mention an equivalent CPV extension, and vice versa.
  bool? matchesSource(String query) => switch (query) {
    '官方' ||
    '官方词条' ||
    '官方詞條' ||
    'official' ||
    'official effect' => this == official,
    'cpv' => this != official,
    'cpv 自定义' ||
    'cpv自定义' ||
    'cpv 自訂' ||
    'cpv自訂' ||
    'cpv custom' => this == custom,
    'cpv 自写' || 'cpv自写' || '自写' || '自寫' => this == custom || this == trial,
    'cpv 归档' || 'cpv归档' || 'cpv 歸檔' || 'cpv archive' => this == archive,
    'cpv 试验' || 'cpv试验' || 'cpv 試驗' || 'cpv trial' => this == trial,
    _ => null,
  };
}

String _grantOriginal(Json row, bool en) =>
    '${en ? "Original official" : "原官方"} ${_idsText(row["sourceIds"])}';

Widget _grantTitle(
  BuildContext context,
  _GrantKind kind,
  bool en,
  Widget title,
) {
  final colors = Theme.of(context).colorScheme;
  final (bg, fg) = switch (kind) {
    _GrantKind.official => (colors.primaryContainer, colors.onPrimaryContainer),
    _GrantKind.custom => (colors.tertiaryContainer, colors.onTertiaryContainer),
    _GrantKind.archive => (
      colors.secondaryContainer,
      colors.onSecondaryContainer,
    ),
    _GrantKind.trial => (colors.surfaceContainerHighest, colors.onSurface),
  };
  return Row(
    children: [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          kind.label(en),
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: fg,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      const SizedBox(width: 8),
      Expanded(child: title),
    ],
  );
}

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

  bool matchesGrant(int id, String query) {
    final row = rows[id]!;
    final bySource = _GrantKind.of(row).matchesSource(query);
    if (bySource != null) return bySource;
    if (_archiveMatches(row, query)) return true;
    if (query.startsWith('#')) return id == int.tryParse(query.substring(1));
    return matches(row, query) ||
        (mix(id) != null && mix(id) == int.tryParse(query));
  }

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
      grants.putIfAbsent(k, () {
        final option = byType[type];
        trialRows[type] = {
          'id': type,
          'name': option?['zh'] ?? option?['name'] ?? 'T$type',
          'englishName': option?['name'] ?? option?['zh'] ?? 'T$type',
          'mixId': mixId,
        };
        return ('trial', type);
      });
    }
    // Manual item IDs are pending until the live item catalog resolves them.
    pending = manualItems.toSet().length;
  }

  final _RewardIndex index;
  final grants = <int, (String, int)>{};
  final trialRows = <int, Json>{};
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
      'trial': _GrantKind.trial.label(widget.en),
    };
    final filters = {
      'all': t('全部', 'All'),
      'mine': t('已选', 'Selected'),
      'active': t('预计配发', 'Combined'),
      if (index.rows.values.any((r) => r['archived'] == true))
        'archive': t('永久归档', 'Archive'),
      'official': _GrantKind.official.label(widget.en),
      'buzzard': t('秃鹫', 'Buzzard'),
      'combat': t('常规', 'Combat'),
      'special': t('特殊', 'Special'),
      'mission': t('任务', 'Mission'),
    };
    final ids = <int>[];
    final search = query.trim().toLowerCase();
    for (final entry in index.rows.entries) {
      final id = entry.key, row = entry.value, k = index.key(id);
      final source = p.grants[k];
      final include = switch (group) {
        'all' => true,
        'mine' => owned.contains(id),
        'active' => source != null && source.$1 != 'trial' && source.$2 == id,
        'official' => _GrantKind.of(row) == _GrantKind.official,
        'archive' => row['archived'] == true,
        _ => row['family'] == group,
      };
      if (include && index.matchesGrant(id, search)) ids.add(id);
    }
    // Trials are keyed by type, not by the ID of an official effect with
    // the same MixID. They can only be edited in the trial controls.
    final trials = group == 'active'
        ? p.trialRows.values.where((row) {
            final bySource = _GrantKind.trial.matchesSource(search);
            if (bySource != null) return bySource;
            if (search.startsWith('#')) return search == '#${row['id']}';
            return matches(row, search) ||
                't${row['id']}' == search ||
                (row['mixId'] != null && '${row["mixId"]}' == search);
          }).toList()
        : const <Json>[];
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
            hintText: t(
              '搜名称、#编号、MixID 或来源（官方 / CPV）',
              'Name, #ID, MixID, Official or CPV',
            ),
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
          child: ids.isEmpty && trials.isEmpty
              ? Center(child: Text(t('没有符合条件的战备', 'No matching rewards')))
              : ListView.builder(
                  key: ValueKey((group, query)),
                  itemCount: ids.length + trials.length,
                  itemBuilder: (context, i) {
                    if (i >= ids.length) {
                      final row = trials[i - ids.length];
                      return ListTile(
                        key: ValueKey('reward-trial-${row["id"]}'),
                        contentPadding: EdgeInsets.zero,
                        title: _grantTitle(
                          context,
                          _GrantKind.trial,
                          widget.en,
                          Text(recordName(row, widget.en)),
                        ),
                        subtitle: Text(
                          [
                            'T${row["id"]}',
                            if (row['mixId'] != null) 'MixID ${row["mixId"]}',
                            t('在战备试验中修改', 'Edit in Stratagem trial'),
                          ].join('  ·  '),
                        ),
                      );
                    }
                    final id = ids[i], row = index.rows[id]!, k = index.key(id);
                    final mix = index.mix(id), source = p.grants[k];
                    final uses = row['uses'] as int? ?? 0;
                    final details = [
                      '#$id',
                      if (row['archived'] == true)
                        ..._archiveDetails(row, widget.en),
                      if (uses > 0 && row['archived'] != true)
                        t('$uses 次', '$uses uses'),
                      if (mix != null) 'MixID $mix',
                      if (source != null && source.$1 == 'trial')
                        '${sourceNames[source.$1]} T${source.$2}'
                      else if (source != null && source.$2 != id)
                        '${sourceNames[source.$1]} · ${_GrantKind.of(index.rows[source.$2]!).label(widget.en)} #${source.$2}'
                      else if (source != null)
                        sourceNames[source.$1]!,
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
                      title: _grantTitle(
                        context,
                        _GrantKind.of(row),
                        widget.en,
                        Text(_grantName(row, widget.en)),
                      ),
                      subtitle: Text(details.join('  ·  ')),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
