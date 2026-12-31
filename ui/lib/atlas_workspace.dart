part of 'main.dart';

String _atlasText(bool en, String zh, String english) => en ? english : zh;
String _regionName(Json atlas, Map r, bool en) {
  final h = r['settingsHash'];
  final labels = atlas['regions']?['$h'] as List?;
  final name = r['label'] ?? labels?[en ? 1 : 0] ?? '#$h';
  return '$name';
}

String _kind(Json a, Map r, bool en) {
  final key = a['regions']?['${r["settingsHash"]}']?[2];
  return switch (key) {
    'Metropolis' => en ? 'City' : '城市',
    'Megafactory' => en ? 'Megafactory' : '巨型工厂',
    'Cyberstan Megafactory' => en ? 'Cyberstan factory' : '生化斯坦巨型工厂',
    'Unknown' || null => en ? 'Unclassified' : '待分类',
    _ => key.toString(),
  };
}

bool _factoryKind(Object? kind) =>
    kind == 'Megafactory' || kind == 'Cyberstan Megafactory';

bool _otherKind(Object? kind) => kind != 'Metropolis' && !_factoryKind(kind);

bool _isDeployed(Json atlas, int id) {
  final live = atlas['deployedRegions'] as List?;
  return live?.contains(id) ?? (atlas['templates']?['$id'] != null);
}

String _regionBadge(Json atlas, int id, bool en) {
  if (_isDeployed(atlas, id)) return en ? 'Officially deployed' : '官方已启用';
  if (atlas['templates']?['$id'] != null) {
    return en ? 'Previously deployed' : '曾启用 · 当前未启用';
  }
  return en ? 'Not deployed · Experimental' : '官方未启用 · 实验';
}

Set<int> _readIds(dynamic raw) => Set<int>.from(raw ?? []);
Json _draftFor(int id) => {
  'planet': id,
  'effects': <int>[],
  'enabled': true,
  'explicit_effects': true,
  'campaign': false,
  'owner': 0,
  'campaign_type': 0,
  'campaign_race': 0,
  'force_open': false,
};
bool _isExtensionId(int id) =>
    (id >= 9001 && id <= 9100) || (id >= 1000000 && id < 2000000);
bool _archiveMatches(Json row, String q) {
  if (row['archived'] != true) return false;
  final number = int.tryParse(q.startsWith('#') ? q.substring(1) : q);
  return number != null && (row['sourceIds'] as List? ?? []).contains(number);
}

List<Json> _extraRows(Json atlas) {
  final byId = <int, Json>{
    for (final e in (atlas['grantArchive']?['entries'] as List? ?? []))
      e['id'] as int: Json.from(e),
  };
  return [
    for (final x in (atlas['extended'] as List? ?? []))
      {
        'id': x[0],
        'mixId': x[2],
        'name': x[5],
        'englishName': x[6],
        'groupKey': 'stratagems',
        'effectType': 32,
        'uses': x[3],
        'family': x[4],
        'extended': true,
        ...?byId.remove(x[0]),
      },
    ...byId.values,
  ];
}

extension _AtlasWorkspace on _CpvAppState {
  BuildContext get overlayCtx => navigator.currentState!.overlay!.context;
  Future<void> updateAtlas() async {
    try {
      final v = await widget.core.call('atlas');
      if (v is Map && mounted && !mapEquals(atlas, v)) {
        redraw(() => atlas = Json.from(v));
      }
    } catch (_) {
      /* Keep the built-in fallback. */
    }
  }

  Future<TerrainSources?> loadTerrainSources() async {
    try {
      final data = await widget.core.call('terrain');
      return TerrainSources(data, en, planetName);
    } catch (_) {
      if (mounted) {
        note(
          t('无法读取地形目录，请刷新后重试。', 'Cannot load terrain. Refresh and try again.'),
        );
      }
      return null;
    }
  }

  Future<void> createPlanet({int? source}) async {
    final anchor = overlayCtx;
    await updateAtlas();
    if (!mounted || !anchor.mounted) return;
    final terrain = await loadTerrainSources();
    if (terrain == null || !mounted || !anchor.mounted) return;
    final hash = source ?? await terrain.choose(anchor);
    if (hash == null || !mounted || !anchor.mounted) return;
    final occupied = <int>{
      ...terrain.planetIds,
      for (final p in planets) p['id'] as int,
      for (final key in (atlas['worlds'] as Map? ?? {}).keys) int.parse(key),
      for (final row in targets) row['planet'] as int,
      ...savedDrafts,
    };
    final first = terrain.planetIds.reduce(math.max) + 1;
    final suggested = Iterable<int>.generate(
      10001,
      (i) => (first + i) % 10001,
    ).where((i) => !occupied.contains(i)).firstOrNull;
    if (suggested == null) {
      note(t('没有可用的星球编号。', 'No free planet IDs.'));
      return;
    }
    final id = await _askNumber(
      anchor,
      t('新星球编号', 'New planet ID'),
      0,
      10000,
      initial: suggested,
      description: terrain.describe(hash),
      occupied: occupied,
      duplicateMessage: t('编号已存在，请选择其他编号', 'ID already in use'),
    );
    if (id == null || !mounted || !anchor.mounted) return;
    // Give successive custom planets distinct defaults so each remains selectable on the map.
    final positions = [
      for (final world in (atlas['worlds'] as Map? ?? {}).values)
        world['position'],
      for (final row in targets) row['atlas'],
    ];
    final point =
        Iterable<Offset>.generate(
              100,
              (i) => Offset((5 - i % 10) / 10, (5 - i ~/ 10) / 10),
            )
            .where(
              (p) => !positions.any(
                (v) =>
                    v?['x'] is num &&
                    v?['y'] is num &&
                    (p - Offset(v['x'].toDouble(), v['y'].toDouble()))
                            .distance <
                        0.04,
              ),
            )
            .firstOrNull ??
        const Offset(0.5, 0.5);
    final label = terrain.localName(hash);
    await edit(
      {
        ..._draftFor(id),
        'atlas': {
          'new': true,
          'terrain': hash,
          'syncBiome': true,
          if (label != null && label.length <= 64) 'name': label,
          'x': point.dx,
          'y': point.dy,
        },
        'campaign': true,
        'force_open': true,
        'campaign_race': 3,
        'owner': 3,
      },
      initialTab: 5,
      terrainSources: terrain,
    );
  }

  Future<void> openAtlas() async {
    final anchor = overlayCtx;
    await updateAtlas();
    if (!mounted || !anchor.mounted) return;
    final picked = await showDialog<Object>(
      context: anchor,
      builder: (_) => PlanetAtlas(
        catalog: planetCatalog,
        session: atlasSession,
        targets: targets,
        atlas: atlas,
        english: en,
        fetch: widget.nativeWindow ? fetchAtlas : null,
        name: (row) => recordName(row, en),
        effectNames: {
          for (final row in [...effects, ..._extraRows(atlas)])
            row['id'] as int: recordName(row, en),
        },
      ),
    );
    if (!mounted || picked == null || !anchor.mounted) return;
    if (picked is Map && picked['rewards'] is int) {
      go(_rewardRoute, planet: picked['rewards']);
      return;
    }
    if (picked is Map && picked['copyFrom'] is int) {
      final from = picked['copyFrom'] as int, to = picked['copyTo'] as int;
      final source = targets.where((r) => r['planet'] == from).firstOrNull;
      final old = targets.where((r) => r['planet'] == to).firstOrNull;
      final planet = planets.where((r) => r['id'] == from).firstOrNull;
      final active = source?['enabled'] == true;
      final ids = _RewardIndex(effects, atlas).dedupe({
        if (active) ..._readIds(source?['effects']),
        if (!active || source?['effect_mode'] != 'replace')
          ..._readIds(planet?['originalEffects'] ?? planet?['snapshotEffects']),
      });
      if (active) {
        ids.removeAll(_readIds(source?['exclude_effects']));
        ids.removeAll(_readIds(source?['atlas']?['blocked']));
      }
      if (ids.isEmpty) {
        note(t('来源星球没有可复制的单星词条', 'No planet effects to copy'));
        return;
      }
      final ok = await showDialog<bool>(
        context: anchor,
        builder: (ctx) => AlertDialog(
          title: Text('${planetName(from)} → ${planetName(to)}'),
          content: Text(
            t(
              '替换目标方案的 ${_readIds(old?["effects"]).length} 项自选词条，写入 ${ids.length} 项。保留目标的追加或覆盖模式、作战、地形与战备试验。全局配发不随单星复制。\n\n#${ids.join(", #")}',
              'Replace ${_readIds(old?["effects"]).length} custom effects with ${ids.length}. The target mode, operations, terrain and trials are retained. Global grants are excluded.\n\n#${ids.join(", #")}',
            ),
          ),
          scrollable: true,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(t('取消', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(t('复制并保存', 'Copy and save')),
            ),
          ],
        ),
      );
      if (!mounted || ok != true) return;
      final next = Json.from(old ?? _draftFor(to))
        ..remove('variant_groups')
        ..remove('exclude_effects')
        ..addAll({'effects': ids.toList(), 'explicit_effects': true});
      final output = await action('save_target', {'target': next});
      if (output is List && mounted) {
        redraw(() => targets = _CpvAppState.rows(output));
        note(
          t(
            '已复制 ${ids.length} 项词条到 #$to',
            'Copied ${ids.length} effects to #$to',
          ),
        );
      }
      return;
    }
    if (picked is Map && picked['batch'] != null) {
      await batchEdit(List<int>.from(picked['batch']));
      return;
    }
    if (picked == -2) {
      await createPlanet();
      return;
    }
    if (picked == -1) {
      final input = await _askNumber(
        anchor,
        t('休眠星编号', 'Dormant planet ID'),
        0,
        10000,
      );
      if (input == null || !mounted || !anchor.mounted) return;
      final saved = targets.where((x) => x['planet'] == input).firstOrNull;
      final data = Json.from(saved?['atlas'] ?? {})..['dormant'] = true;
      await edit({
        ...(saved ?? _draftFor(input)),
        'atlas': data,
        'campaign': true,
        'force_open': true,
        'campaign_race': 3,
        'owner': 3,
      }, initialTab: 5);
      return;
    }
    final id = (picked is Map ? picked['planet'] : picked) as int;
    final old = targets.where((x) => x['planet'] == id).firstOrNull;
    final target = Json.from(old ?? _draftFor(id));
    if (picked is Map && picked['move'] is Offset) {
      final point = picked['move'] as Offset;
      target['atlas'] = {
        ...?target['atlas'] as Map?,
        'x': point.dx,
        'y': point.dy,
      };
    }
    await edit(target, initialTab: picked is Map ? picked['tab'] as int : 0);
  }

  Future<void> batchEdit(List<int> ids) async {
    if ({...targets.map((t) => t['planet']), ...ids}.length > 64) {
      note(t('合计最多 64 颗星球', 'Up to 64 planets per plan'));
      return;
    }
    final result = await showDialog<Json>(
      context: overlayCtx,
      builder: (_) => _BatchDialog(
        ids: ids,
        targets: targets,
        planets: planets,
        en: en,
        name: planetName,
        effects: effects,
        atlas: atlas,
      ),
    );
    if (result == null || !mounted) return;
    final output = await action('save_many', result);
    if (output is List && mounted) {
      redraw(() => targets = _CpvAppState.rows(output));
      note(t('已保存 ${ids.length} 颗星球', 'Saved ${ids.length} planets'));
    }
  }
}

Future<int?> _askNumber(
  BuildContext context,
  String label,
  int min,
  int max, {
  int? initial,
  String? description,
  Set<int> occupied = const {},
  String? duplicateMessage,
}) async {
  int? number = initial;
  return showDialog<int>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, refresh) => AlertDialog(
        title: Text(label),
        content: TextFormField(
          autofocus: true,
          initialValue: initial?.toString(),
          decoration: InputDecoration(
            helperText: description == null
                ? '$min – $max'
                : '$description\n$min – $max',
            helperMaxLines: 3,
            errorText: occupied.contains(number) ? duplicateMessage : null,
          ),
          onChanged: (s) => refresh(() => number = int.tryParse(s)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel),
          ),
          FilledButton(
            onPressed:
                number == null ||
                    number! < min ||
                    number! > max ||
                    occupied.contains(number)
                ? null
                : () => Navigator.pop(ctx, number),
            child: Text(MaterialLocalizations.of(ctx).okButtonLabel),
          ),
        ],
      ),
    ),
  );
}

Future<int?> _chooseRow(
  BuildContext context,
  String title,
  List<(int, String, String)> rows,
  bool en, {
  Json? regionAtlas,
}) async {
  var query = '';
  var deployment = 0;
  final active = regionAtlas == null
      ? <int>{}
      : rows
            .where((r) => _isDeployed(regionAtlas, r.$1))
            .map((r) => r.$1)
            .toSet();
  return showDialog<int>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, refresh) {
        final list = rows
            .where(
              (r) =>
                  (deployment == 0 ||
                      active.contains(r.$1) == (deployment == 1)) &&
                  '$r'.toLowerCase().contains(query.replaceFirst('#', '')),
            )
            .toList();
        return AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 510,
            height: 485,
            child: Column(
              children: [
                TextField(
                  autofocus: true,
                  onChanged: (s) =>
                      refresh(() => query = s.trim().toLowerCase()),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search),
                    hintText: en ? 'Filter by name or ID' : '搜索名称或编号',
                  ),
                ),
                if (regionAtlas != null) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final (i, label) in [
                        en ? 'All' : '全部',
                        en ? 'Deployed' : '官方已启用',
                        en ? 'Undeployed' : '官方未启用',
                      ].indexed)
                        ChoiceChip(
                          key: ValueKey('region-filter-$i'),
                          label: Text(
                            '$label ${[rows.length, active.length, rows.length - active.length][i]}',
                          ),
                          selected: deployment == i,
                          onSelected: (_) => refresh(() => deployment = i),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    en
                        ? 'Deployment follows WarInfo, not current mission availability.'
                        : '启用指官方星图已采用该模板，能否进入还取决于分区战况。',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                ],
                Expanded(
                  child: ListView.builder(
                    itemCount: list.length,
                    itemBuilder: (_, i) {
                      final r = list[i];
                      return ListTile(
                        title: Text(r.$2),
                        subtitle: Text(r.$3),
                        onTap: () => Navigator.pop(ctx, r.$1),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(en ? 'Cancel' : '取消'),
            ),
          ],
        );
      },
    ),
  );
}

class _WorldPanel extends StatefulWidget {
  const _WorldPanel({
    super.key,
    this.onTerrain,
    this.terrainSources,
    required this.en,
    required this.regions,
    required this.atlas,
    required this.planets,
    required this.planet,
    required this.initial,
    required this.onChanged,
    required this.onCampaign,
    required this.campaign,
  });
  final bool en, regions, campaign;
  final Future<void> Function(int)? onTerrain;
  final TerrainSources? terrainSources;
  final Json atlas, initial;
  final List<Json> planets;
  final int planet;
  final ValueChanged<Json> onChanged;
  final VoidCallback onCampaign;
  @override
  State<_WorldPanel> createState() => _WorldPanelState();
}

class _WorldPanelState extends State<_WorldPanel> {
  late Json data = Json.from(widget.initial);
  String t(String zh, String en) => _atlasText(widget.en, zh, en);
  Json get a => widget.atlas;
  Json get base => Json.from(a['worlds']['${widget.planet}'] ?? {});
  List<Json> get regions =>
      _CpvAppState.rows(data['regions'] ?? base['regions'] ?? []);
  void update(VoidCallback f) {
    setState(f);
    widget.onChanged(Json.from(data));
  }

  bool _incompatible(Iterable<Json> rows) => rows.any(
    (r) =>
        (a['unsupportedRegions'] as List?)?.contains(r['settingsHash']) == true,
  );

  void saveRows(List<Json> list) {
    if (_incompatible(list) || _incompatible(regions)) {
      warn(
        t('分区参数暂不支持，保留原定义。', 'Unsupported fields. Original regions preserved.'),
      );
      return;
    }
    update(() => data['regions'] = list);
  }

  void warn(String msg) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  Future<void> editRegion({
    int? index,
    bool factory = false,
    bool other = false,
  }) async {
    final list = regions;
    if (_incompatible(list)) {
      warn(
        t('分区参数暂不支持，保留原定义。', 'Unsupported fields. Original regions preserved.'),
      );
      return;
    }
    Json row;
    if (index == null) {
      final choices = <(int, String, String)>[];
      for (final e in (a['regions'] as Map).entries) {
        final id = int.parse(e.key);
        final tmp = {'settingsHash': id};
        final kind = e.value[2];
        if (list.any((r) => r['settingsHash'] == id)) continue;
        if (other
            ? !_otherKind(kind)
            : factory
            ? !_factoryKind(kind)
            : kind != 'Metropolis') {
          continue;
        }
        final name = _regionName(a, tmp, widget.en);
        final raw = e.value[1];
        final locked = (a['unsupportedRegions'] as List?)?.contains(id) == true;
        final def = a['templates']['$id'] as List?;
        final info = def == null
            ? ''
            : t(
                ' · 规模 ${def[0]} · ${def[1]} 血量',
                ' · Size ${def[0]} · ${def[1]} HP',
              );
        choices.add((
          id,
          name == raw ? name : '$name · $raw',
          '${_kind(a, tmp, widget.en)} · #$id · ${_regionBadge(a, id, widget.en)}$info${locked ? t(" · 只读", " · Read only") : ""}',
        ));
      }
      choices.sort((x, y) {
        final group =
            (_isDeployed(a, y.$1) ? 1 : 0) - (_isDeployed(a, x.$1) ? 1 : 0);
        return group != 0 ? group : x.$2.compareTo(y.$2);
      });
      final hash = await _chooseRow(
        context,
        other
            ? t('其他分区与待分类模板', 'Other and unclassified regions')
            : factory
            ? t('添加巨型工厂', 'Add megafactory')
            : t('添加城市', 'Add city'),
        choices,
        widget.en,
        regionAtlas: a,
      );
      if (hash == null || !mounted) return;
      if ((a['unsupportedRegions'] as List?)?.contains(hash) == true) {
        warn(
          t(
            '这个分区含未支持的参数，已保留官方定义。',
            'Unsupported region fields. Original definition preserved.',
          ),
        );
        return;
      }
      final def =
          a['templates']['$hash'] ??
          (factory ? [0, 1000000, 0, 1.5] : [2, 400000, 0, 1.5]);
      row = {
        'settingsHash': hash,
        'regionSize': def[0],
        'maxHealth': def[1],
        'flags': def[2],
        'damageMultiplier': def[3],
        'isAvailable': true,
        'availabilityFactor': 1.0,
      };
    } else {
      row = Json.from(list[index]);
    }
    final answer = await showDialog<Json>(
      context: context,
      builder: (_) => _RegionEditor(initial: row, en: widget.en, atlas: a),
    );
    if (!mounted || answer == null) return;
    if (index == null) {
      list.add(answer);
    } else {
      list[index] = answer;
    }
    saveRows(list);
  }

  Future<void> copyRegions() async {
    final from = await _chooseRow(
      context,
      t('复制分区并替换当前列表', 'Replace with regions from'),
      [
        for (final p in widget.planets)
          if (p['id'] != widget.planet &&
              (a['worlds']['${p["id"]}']?['regions'] as List? ?? []).isNotEmpty)
            (
              p['id'] as int,
              recordName(p, widget.en),
              '#${p["id"]}  ·  ${a['worlds']['${p["id"]}']['regions'].length}',
            ),
      ],
      widget.en,
    );
    if (from != null && mounted) {
      saveRows(_CpvAppState.rows(a['worlds']['$from']['regions']));
    }
  }

  Widget regionList() {
    final list = regions;
    return ListView(
      padding: const EdgeInsets.only(bottom: 20),
      children: [
        Text(
          t('分区 · ${list.length} 项', 'Regions · ${list.length}'),
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 6),
        Text(
          t(
            '城市和工厂共享分区序号。保存后重启游戏，让星图重新读取定义。未改动的星球沿用官方分区。',
            'Cities and factories share region indices. Restart the game after saving definitions. Unedited planets follow official data.',
          ),
        ),
        if (_incompatible(list))
          Text(
            t(
              '当前分区包含尚未支持的参数，已保留原定义。',
              'Unsupported fields. Original regions preserved.',
            ),
          ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 5,
          children: [
            FilledButton.tonalIcon(
              onPressed: () => editRegion(),
              icon: const Icon(Icons.add_business),
              label: Text(t('添加城市', 'Add city')),
            ),
            FilledButton.tonalIcon(
              onPressed: () => editRegion(factory: true),
              icon: const Icon(Icons.factory_outlined),
              label: Text(t('添加工厂', 'Add factory')),
            ),
            if ((a['regions'] as Map).values.any((r) => _otherKind(r[2])))
              OutlinedButton.icon(
                onPressed: () => editRegion(other: true),
                icon: const Icon(Icons.category_outlined),
                label: Text(t('其他分区', 'Other regions')),
              ),
            OutlinedButton(
              onPressed: copyRegions,
              child: Text(t('从其他星球复制', 'Copy regions')),
            ),
            TextButton(
              onPressed: data.containsKey('regions')
                  ? () => update(() => data.remove('regions'))
                  : null,
              child: Text(t('恢复官方分区', 'Restore regions')),
            ),
          ],
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(t('城市分区作战', 'City operations')),
          subtitle: Text(
            t(
              '会同步调整本星球作战模式。需要至少一个可用的敌方分区。',
              'Changes operation mode. Requires at least one available enemy region.',
            ),
          ),
          value: widget.campaign,
          onChanged: (_) => widget.onCampaign(),
        ),
        const Divider(),
        if (list.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              t('当前没有分区，可先添加城市或工厂。', 'No regions. Add a city or factory.'),
            ),
          ),
        for (final (i, r) in list.indexed)
          Card(
            elevation: 0,
            child: ListTile(
              leading: CircleAvatar(child: Text('$i')),
              title: Text(
                _regionName(a, r, widget.en),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(
                '${_kind(a, r, widget.en)} · ${_regionBadge(a, r['settingsHash'], widget.en)} · ${t("规模", "Size")} ${r["regionSize"]} · ${r["health"] ?? r["maxHealth"]}/${r["maxHealth"]}${r["isAvailable"] == false ? t(" · 关闭", " · Closed") : ""}',
              ),
              onTap: () => editRegion(index: i),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: t('上移', 'Up'),
                    onPressed: i == 0
                        ? null
                        : () {
                            list.insert(i - 1, list.removeAt(i));
                            saveRows(list);
                          },
                    icon: const Icon(Icons.arrow_upward, size: 17),
                  ),
                  IconButton(
                    tooltip: t('下移', 'Down'),
                    onPressed: i == list.length - 1
                        ? null
                        : () {
                            list.insert(i + 1, list.removeAt(i));
                            saveRows(list);
                          },
                    icon: const Icon(Icons.arrow_downward, size: 17),
                  ),
                  IconButton(
                    tooltip: t('编辑分区', 'Edit region'),
                    onPressed: () => editRegion(index: i),
                    icon: const Icon(Icons.edit_outlined),
                  ),
                  IconButton(
                    tooltip: t('删除分区', 'Delete region'),
                    onPressed: () {
                      list.removeAt(i);
                      saveRows(list);
                    },
                    icon: const Icon(Icons.delete_outline),
                  ),
                ],
              ),
            ),
          ),
        if (data.containsKey('regions'))
          Text(
            t(
              '已自定义。删除全部后保存会清空本星球分区。',
              'Customized. Saving an empty list removes all regions here.',
            ),
          ),
      ],
    );
  }

  Future<void> editPosition() async {
    final fields = <String, (String, String)>{
      'name': (t('本机星球别名', 'Local label'), data['name'] ?? ''),
      for (final key in ['x', 'y'])
        key: ('$key  ·  −1 … 1', '${data[key] ?? base["position"]?[key] ?? 0}'),
      'maxHealth': (
        t('最大血量', 'Max health'),
        '${data['maxHealth'] ?? base['maxHealth'] ?? 1000000}',
      ),
      'health': (
        t('当前血量 · 可空', 'Health · optional'),
        '${data["health"] ?? ""}',
      ),
      'regen': (
        t('每秒恢复 · 可空', 'Regen/sec · optional'),
        '${data["regen"] ?? ""}',
      ),
      'sector': (
        t('星区编号', 'Sector'),
        '${data["sector"] ?? base["sector"] ?? 0}',
      ),
      'waypoints': (
        t('航线目标编号 · 空格分隔', 'Links · space-separated'),
        (data['waypoints'] ?? base['waypoints'] ?? []).join(' '),
      ),
    };
    final raw = {for (final e in fields.entries) e.key: e.value.$2};
    String? error;
    final result = await showDialog<Json>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) => AlertDialog(
          title: Text(t('位置、血量和航线', 'Position, health and routes')),
          scrollable: true,
          content: SizedBox(
            width: 470,
            child: Column(
              children: [
                for (final entry in fields.entries)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: TextFormField(
                      initialValue: entry.value.$2,
                      onChanged: (s) => raw[entry.key] = s.trim(),
                      decoration: InputDecoration(
                        labelText: entry.value.$1,
                        isDense: true,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ),
                if (error != null)
                  Text(
                    error!,
                    style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(t('取消', 'Cancel')),
            ),
            FilledButton(
              onPressed: () {
                try {
                  final v = Json.from(data);
                  final custom = v['new'] == true;
                  for (final key in raw.keys) {
                    final s = raw[key]!;
                    if (s.isEmpty && key != 'waypoints') {
                      v.remove(key);
                      continue;
                    }
                    final dynamic value = switch (key) {
                      'name' => s,
                      'x' || 'y' || 'regen' => double.parse(s),
                      'waypoints' =>
                        s.isEmpty
                            ? <int>[]
                            : s
                                  .split(RegExp(r'[\s,，、]+'))
                                  .map(int.parse)
                                  .toSet()
                                  .toList(),
                      _ => int.parse(s),
                    };
                    if (value is num && !value.isFinite) {
                      throw const FormatException();
                    }
                    final def = (key == 'x' || key == 'y')
                        ? (base['position']?[key])
                        : base[key];
                    if (!custom &&
                        !['x', 'y'].contains(key) &&
                        jsonEncode(value) == jsonEncode(def)) {
                      v.remove(key);
                    } else {
                      v[key] = value;
                    }
                  }
                  if (!custom &&
                      v['x'] == base['position']?['x'] &&
                      v['y'] == base['position']?['y']) {
                    v.remove('x');
                    v.remove('y');
                  }
                  if ((v['x'] == null) != (v['y'] == null) ||
                      (v['x'] ?? 0).abs() > 1 ||
                      (v['y'] ?? 0).abs() > 1 ||
                      (v['health'] ?? 0) >
                          (v['maxHealth'] ?? base['maxHealth'] ?? 1000000)) {
                    throw const FormatException();
                  }
                  Navigator.pop(ctx, v);
                } catch (_) {
                  refresh(
                    () => error = t(
                      '请检查坐标、血量和编号。',
                      'Check coordinates, health and IDs.',
                    ),
                  );
                }
              },
              child: Text(t('应用', 'Apply')),
            ),
          ],
        ),
      ),
    );
    if (result != null && mounted) update(() => data = result);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.regions) return regionList();
    final world = base;
    final hash = data['terrain'] ?? world['settingsHash'];
    final routes = data['waypoints'] ?? world['waypoints'] ?? [];
    return ListView(
      children: [
        Text(
          t('本机星图 · #${widget.planet}', 'Local map · #${widget.planet}'),
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 6),
        Text(
          t(
            '星图参数在游戏重新读取 WarInfo 时生效。坐标可在星图中点移动按钮后拖动。新增节点和分区需实机验证。',
            'Restart for WarInfo changes. Use Move on the map to drag a planet. New nodes and regions are experimental.',
          ),
        ),
        if (data['new'] == true)
          Text(
            t(
              '自建星球 · 地形随方案保存。可在「位置、血量和航线」修改本机别名。',
              'Custom planet · Terrain is saved with the plan. Change the local label under Position, health and routes.',
            ),
          ),
        ListTile(
          leading: const Icon(Icons.pin_drop_outlined),
          title: Text(t('位置、血量和航线', 'Position, health and routes')),
          subtitle: Text(
            'X ${data["x"] ?? world["position"]?["x"] ?? "?"}   Y ${data["y"] ?? world["position"]?["y"] ?? "?"}\n${t("航线", "Links")} · ${routes.join(", ")}',
          ),
          trailing: const Icon(Icons.edit_outlined),
          onTap: editPosition,
        ),
        ListTile(
          leading: const Icon(Icons.terrain),
          title: Text(t('指定本星球地形', 'Override terrain')),
          subtitle: Text(
            data['new'] == true
                ? widget.terrainSources?.describe(hash) ?? '#$hash'
                : data.containsKey('terrain')
                ? t(
                    '旧星图地形 #$hash，地形切换优先。',
                    'Legacy #$hash. Terrain takes priority.',
                  )
                : t(
                    '与地形切换共用设置，单独保存。',
                    'Shares the Terrain dialog. Saved separately.',
                  ),
          ),
          trailing: data['new'] != true && data.containsKey('terrain')
              ? IconButton(
                  tooltip: t(
                    '清除旧地形，保存星球方案后生效',
                    'Clear legacy terrain, then save the planet',
                  ),
                  icon: const Icon(Icons.clear),
                  onPressed: () => update(() => data.remove('terrain')),
                )
              : const Icon(Icons.chevron_right),
          onTap: () async {
            if (data['new'] != true) {
              await widget.onTerrain?.call(widget.planet);
              return;
            }
            final sources = widget.terrainSources;
            if (sources == null) {
              warn(t('请重新打开方案以加载地形。', 'Reopen this plan to load terrain.'));
              return;
            }
            final id = await sources.choose(context, selected: hash);
            if (id != null && mounted) {
              update(() {
                if (data['name'] == sources.localName(hash)) {
                  final label = sources.localName(id);
                  if (label != null && label.length <= 64) data['name'] = label;
                }
                data['terrain'] = id;
                data.putIfAbsent('syncBiome', () => true);
              });
            }
          },
        ),
        if (data['new'] == true)
          SwitchListTile(
            title: Text(t('同步地形群系', 'Sync terrain biome')),
            value: data['syncBiome'] == true,
            onChanged: (v) => update(() => data['syncBiome'] = v),
          ),
        if (data['new'] != true)
          SwitchListTile(
            value: data['dormant'] == true,
            onChanged: (v) => update(() {
              if (v) {
                data['dormant'] = true;
              } else {
                data.remove('dormant');
              }
            }),
            title: Text(t('缺少节点时补入休眠星', 'Restore a missing map node')),
            subtitle: Text(
              t(
                '作战与阵营在「星球设置」选择。',
                'Choose faction and operations in Planet settings.',
              ),
            ),
          ),
        const Divider(),
        ListTile(
          title: Text(t('本星球停用的官方编号', 'Disabled official IDs here')),
          subtitle: Text((data['blocked'] ?? []).join(', ')),
          leading: const Icon(Icons.block),
          trailing: const Icon(Icons.edit_outlined),
          onTap: () async {
            final ids = await _editIds(
              context,
              t('停用官方词条、全局事件或 DSS 编号', 'Disable official, event or DSS IDs'),
              _readIds(data['blocked']),
              widget.en,
            );
            if (ids != null && mounted) {
              update(() {
                if (ids.isEmpty) {
                  data.remove('blocked');
                } else {
                  data['blocked'] = ids.toList();
                }
              });
            }
          },
        ),
        Text(
          t(
            '只停用这颗星的匹配项。输入 1217 可在本机隐藏该星球的 DSS。',
            'Applies here only. Use 1217 to hide the DSS on this planet locally.',
          ),
        ),
        if (data['new'] != true)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () =>
                  update(() => data.removeWhere((k, v) => k != 'regions')),
              child: Text(t('重置星图参数，保留分区', 'Reset map edits, keep regions')),
            ),
          ),
      ],
    );
  }
}

class _RegionEditor extends StatefulWidget {
  const _RegionEditor({
    required this.initial,
    required this.en,
    required this.atlas,
  });
  final Json initial, atlas;
  final bool en;
  @override
  State<_RegionEditor> createState() => _RegionEditorState();
}

class _RegionEditorState extends State<_RegionEditor> {
  String t(String zh, String en) => _atlasText(widget.en, zh, en);
  late final row = Json.from(widget.initial);
  final form = GlobalKey<FormState>();
  late final Map<String, String> input = {
    for (final key in [
      'label',
      'maxHealth',
      'health',
      'regen',
      'damageMultiplier',
      'availabilityFactor',
      'flags',
    ])
      key: (row[key] ?? '').toString(),
  };
  String? error;
  Widget field(String k, String title, {String? hint}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: TextFormField(
      key: ValueKey('region-$k'),
      initialValue: input[k],
      onChanged: (s) => input[k] = s.trim(),
      decoration: InputDecoration(
        labelText: title,
        hintText: hint,
        isDense: true,
        border: const OutlineInputBorder(),
      ),
      validator: (s) {
        if (k == 'label') {
          return (s ?? '').length > 64 ? t('最多64字', 'Max 64') : null;
        }
        if ((s ?? '').trim().isEmpty &&
            ['health', 'regen', 'availabilityFactor'].contains(k)) {
          return null;
        }
        final n = double.tryParse(s ?? '');
        return n == null ||
                !n.isFinite ||
                (['maxHealth', 'health', 'flags'].contains(k) &&
                    int.tryParse(s!) == null) ||
                n < 0 && k != 'regen' ||
                k == 'maxHealth' && n < 1 ||
                k == 'availabilityFactor' && n > 1 ||
                k == 'flags' && n > 255
            ? t('数值无效', 'Invalid')
            : null;
      },
    ),
  );
  void submit() {
    if (!form.currentState!.validate()) return;
    final out = Json.from(row);
    for (final e in input.entries) {
      if (e.value.isEmpty) {
        out.remove(e.key);
      } else {
        out[e.key] = e.key == 'label' ? e.value : num.parse(e.value);
      }
    }
    if ((out['health'] ?? 0) > out['maxHealth']) {
      setState(() => error = t('当前血量超过最大值', 'Health exceeds maximum'));
      return;
    }
    Navigator.pop(context, out);
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.atlas;
    return AlertDialog(
      scrollable: true,
      title: Text(_regionName(a, row, widget.en)),
      content: SizedBox(
        width: 490,
        child: Form(
          key: form,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('${_kind(a, row, widget.en)} · #${row["settingsHash"]}'),
              Text(_regionBadge(a, row['settingsHash'], widget.en)),
              if (a['templates']['${row["settingsHash"]}'] == null)
                Text(
                  t(
                    '以下为建议参数，尚无官方实装数值。',
                    'Suggested values. No official deployment recorded.',
                  ),
                ),
              const SizedBox(height: 8),
              field('label', t('本机分区别名（可选）', 'Local region label (optional)')),
              Wrap(
                spacing: 5,
                children: [
                  for (final (i, title)
                      in (widget.en
                              ? ['Settlement', 'Town', 'City', 'Metro']
                              : ['聚落', '小镇', '城市', '巨型城市'])
                          .indexed)
                    ChoiceChip(
                      label: Text(title),
                      selected: row['regionSize'] == i,
                      onSelected: (_) => setState(() => row['regionSize'] = i),
                    ),
                ],
              ),
              DropdownButtonFormField<int>(
                initialValue: row['owner'] ?? 0,
                decoration: InputDecoration(labelText: t('控制方', 'Owner')),
                items: [
                  for (final (i, x)
                      in (widget.en
                              ? [
                                  'Auto',
                                  'Super Earth',
                                  'Terminids',
                                  'Automatons',
                                  'Illuminate',
                                ]
                              : ['跟随作战', '超级地球', '终结族', '机器人', '光能者'])
                          .indexed)
                    DropdownMenuItem(value: i, child: Text(x)),
                ],
                onChanged: (v) => setState(() => row['owner'] = v),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: field('maxHealth', t('最大血量', 'Max HP'))),
                  const SizedBox(width: 12),
                  Expanded(
                    child: field(
                      'health',
                      t('当前血量 · 空为满血', 'Health · blank for full'),
                    ),
                  ),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    child: field(
                      'damageMultiplier',
                      t('伤害倍率', 'Damage multiplier'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: field('regen', t('每秒恢复', 'Regen/sec'))),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    child: field(
                      'availabilityFactor',
                      t('开放系数 0–1', 'Availability 0–1'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: field('flags', t('分区标记', 'Flags'))),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: row['isAvailable'] ?? true,
                onChanged: (v) => setState(() => row['isAvailable'] = v),
                title: Text(t('允许进入此分区', 'Open region')),
              ),
              if (error != null)
                Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('取消', 'Cancel')),
        ),
        FilledButton(onPressed: submit, child: Text(t('应用分区', 'Apply region'))),
      ],
    );
  }
}

Future<Set<int>?> _editIds(
  BuildContext ctx,
  String title,
  Set<int> initial,
  bool en, {
  int limit = 64,
}) async {
  var value = initial.join(' ');
  String? error;
  return showDialog<Set<int>>(
    context: ctx,
    builder: (context) => StatefulBuilder(
      builder: (context, refresh) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 430,
          child: TextFormField(
            initialValue: value,
            autofocus: true,
            minLines: 2,
            maxLines: 5,
            decoration: InputDecoration(
              hintText: en ? 'IDs separated by spaces' : '多个编号用空格分隔',
              errorText: error,
            ),
            onChanged: (s) => value = s,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(en ? 'Cancel' : '取消'),
          ),
          FilledButton(
            onPressed: () {
              final ids = _parseEffectIds(value);
              if (ids == null || ids.length > limit) {
                refresh(
                  () => error = en
                      ? 'Check IDs (max $limit)'
                      : '请检查编号，最多 $limit 项',
                );
                return;
              }
              Navigator.pop(context, ids);
            },
            child: Text(en ? 'Apply' : '应用'),
          ),
        ],
      ),
    ),
  );
}

class _GalaxyPanel extends StatefulWidget {
  const _GalaxyPanel({
    required this.decorReport,
    required this.onSave,
    required this.onRewards,
    required this.onDraft,
    required this.saved,
    required this.busy,
    required this.atlas,
    required this.initial,
    required this.en,
    required this.effects,
  });
  final Json atlas, initial;
  final Map? decorReport;
  final bool en, busy;
  final Json saved;
  final ValueChanged<Json?> onDraft;
  final Future<void> Function(Json) onSave;
  final VoidCallback onRewards;
  final List<Json> effects;
  @override
  State<_GalaxyPanel> createState() => _GalaxyPanelState();
}

class _GalaxyPanelState extends State<_GalaxyPanel> {
  Json get data => _data;
  late Json _data;
  Json fields(Json source, {required bool grants}) {
    final result = <String, dynamic>{};
    if (!grants) {
      result.addAll(
        {...source}
          ..remove('blocked')
          ..remove('effects'),
      );
    }
    for (final k in ['effects', 'blocked']) {
      final ids = _readIds(
        source[k],
      ).where((id) => rewards.rows.containsKey(id) == grants).toList();
      if (ids.isNotEmpty) result[k] = ids;
    }
    return result;
  }

  Json combine(Json next) {
    final kept = fields(widget.saved, grants: true);
    final result = fields(next, grants: false);
    for (final k in ['effects', 'blocked']) {
      final ids = {..._readIds(result[k]), ..._readIds(kept[k])};
      if (ids.isNotEmpty) result[k] = ids.toList();
    }
    return result;
  }

  void change(VoidCallback edit) {
    edit();
    widget.onDraft(
      jsonEncode(fields(_data, grants: false)) ==
              jsonEncode(fields(widget.saved, grants: false))
          ? null
          : _data,
    );
  }

  late final extras = _extraRows(widget.atlas);
  _RewardIndex get rewards => _RewardIndex(widget.effects, widget.atlas);
  Map<int, String> get names => {
    for (final x in [...widget.effects, ...extras])
      x['id'] as int: recordName(x, widget.en),
  };
  String t(String zh, String en) => _atlasText(widget.en, zh, en);
  String label(int id) => '${names[id] ?? t("词条", "Effect")}  #$id';
  void toggle(String k, int id) {
    final next = _readIds(data[k]);
    if (!next.remove(id)) {
      if (k == 'effects') {
        rewards.choose(next, id);
      } else {
        next.add(id);
      }
    }
    if (k == 'effects' ? _occupied(next, {}) > 32 : next.length > 64) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(t('已达上限', 'Limit reached'))));
      return;
    }
    final other = k == 'effects' ? 'blocked' : 'effects';
    change(() {
      data[other] = (_readIds(data[other])..remove(id)).toList();
      data[k] = next.toList();
    });
  }

  @override
  Widget build(BuildContext context) {
    _data = fields(widget.initial, grants: false);
    final a = widget.atlas;
    final values = Json.from(data['values'] ?? {});
    final events = <int>{
      for (final e in a['events'] ?? [])
        ...List<int>.from(e['effectIds'] ?? []),
    };
    final dss = <int>{
      for (final e in a['stations'] ?? [])
        ...List<int>.from(e['activeEffectIds'] ?? []),
    };
    final index = rewards;
    final selected = _readIds(data['effects']),
        blocked = _readIds(data['blocked']);

    final globalEvents = _eventIds(
      a,
    ).where((id) => !index.rows.containsKey(id)).toSet();
    final extra = fields(widget.saved, grants: true);
    final dirty =
        jsonEncode(_data) != jsonEncode(fields(widget.saved, grants: false));
    final merged = combine(_data);
    final total = _readIds(merged['effects']).length;
    final overflow = total > 32 || _readIds(merged['blocked']).length > 64;
    void muteEvents(Set<int> ids) {
      change(() {
        final mute = !blocked.containsAll(ids);
        data['blocked'] = (mute ? blocked.union(ids) : blocked.difference(ids))
            .toList();
        if (mute) data['effects'] = selected.difference(ids).toList();
      });
    }

    void save() {
      if (!widget.busy && dirty && !overflow) widget.onSave(merged);
    }

    final colors = Theme.of(context).colorScheme;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): save,
      },
      child: Focus(
        autofocus: true,
        child: Material(
          color: colors.brightness == Brightness.dark
              ? colors.surfaceContainer
              : colors.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 18, 22, 12),
            child: DefaultTabController(
              length: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          t('全星系规则', 'Galaxy rules'),
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 23,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: widget.onRewards,
                        icon: const Icon(
                          Icons.card_giftcard_outlined,
                          size: 17,
                        ),
                        label: Text(t('奖励战备', 'Rewards')),
                      ),
                    ],
                  ),
                  Text(
                    t(
                      '适用于本机所有星球。全部覆盖时仅继承全局奖励。',
                      'Local galaxy settings. Replace all inherits only global rewards.',
                    ),
                    style: TextStyle(
                      fontSize: 13,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TabBar(
                    tabs: [
                      Tab(text: t('战况与事件', 'Status & events')),
                      Tab(text: t('词条数值', 'Values')),
                      Tab(text: t('飞船装饰', 'Ship decor')),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Expanded(
                    child: TabBarView(
                      children: [
                        ListView(
                          children: [
                            WarMeterSettings(
                              en: widget.en,
                              data: data,
                              atlas: widget.atlas,
                              onChange: (key, value) => change(() {
                                if (value == null) {
                                  data.remove(key);
                                } else {
                                  data[key] = value;
                                }
                              }),
                            ),
                            const Divider(height: 32),
                            Text(
                              t(
                                '战况刷新频率 · 重启游戏生效',
                                'Refresh interval · Restart required',
                              ),
                            ),
                            Wrap(
                              spacing: 7,
                              children: [
                                for (final n in [15, 30, 60, 300])
                                  ChoiceChip(
                                    label: Text(
                                      n == 300 ? t('官方默认', 'Default') : '$n s',
                                    ),
                                    selected: (data['poll'] ?? 300) == n,
                                    onSelected: (_) =>
                                        change(() => data['poll'] = n),
                                  ),
                              ],
                            ),
                            Text(
                              t(
                                '快速档复用本机 5 分钟内的原始战况，可更快查看本地修改。',
                                'Fast polling reuses original status locally for up to 5 minutes.',
                              ),
                            ),
                            SwitchListTile(
                              title: Text(
                                t(
                                  '登录时预注册 100 项扩展战备',
                                  'Pre-register 100 extras at login',
                                ),
                              ),
                              subtitle: Text(
                                t(
                                  '注册后可在局间切换。更改此开关后重进游戏。',
                                  'Swap between missions. Restart after changing this option.',
                                ),
                              ),
                              value: data['preRegister'] != false,
                              onChanged: (v) =>
                                  change(() => data['preRegister'] = v),
                            ),
                            SwitchListTile(
                              title: Text(
                                t(
                                  '允许目录外的手动词条（实验）',
                                  'Unlisted manual effects (experimental)',
                                ),
                              ),
                              subtitle: Text(
                                t(
                                  '未知词条可能导致游戏异常。扩展战备与变种组合仍需校验。',
                                  'Unknown effects can be unstable. Extras and variant groups still require validation.',
                                ),
                              ),
                              value: data['allowUnlisted'] == true,
                              onChanged: (v) =>
                                  change(() => data['allowUnlisted'] = v),
                            ),
                            SwitchListTile(
                              title: Text(
                                t(
                                  '追加模式自动补齐 16 对关联词条',
                                  'Auto-pair 16 linked effects in Append',
                                ),
                              ),
                              subtitle: Text(
                                t(
                                  '仅用于单选。保留 HostOps 快选组合与全部覆盖的精确选择。',
                                  'Single choices only. Keep explicit groups and Replace all exact.',
                                ),
                              ),
                              value: data['autoPairs'] == true,
                              onChanged: (v) =>
                                  change(() => data['autoPairs'] = v),
                            ),
                            SwitchListTile(
                              title: Text(
                                t('自动补齐全部休眠星', 'Restore all dormant planets'),
                              ),
                              value: data['dormant'] == true,
                              onChanged: (v) =>
                                  change(() => data['dormant'] = v),
                            ),
                            if (data['dormant'] == true)
                              Wrap(
                                spacing: 8,
                                children: [
                                  for (final e in {
                                    2: t('终结族', 'Terminids'),
                                    3: t('机器人', 'Automatons'),
                                    4: t('光能者', 'Illuminate'),
                                  }.entries)
                                    ChoiceChip(
                                      label: Text(e.value),
                                      selected: (data['race'] ?? 3) == e.key,
                                      onSelected: (_) =>
                                          change(() => data['race'] = e.key),
                                    ),
                                ],
                              ),
                            for (final k in ['effects', 'blocked'])
                              ListTile(
                                leading: Icon(
                                  k == 'effects'
                                      ? Icons.add_circle_outline
                                      : Icons.block,
                                ),
                                title: Text(
                                  k == 'effects'
                                      ? t('全星系追加 ID', 'Global additions')
                                      : t('全星系停用 ID', 'Global exclusions'),
                                ),
                                subtitle: Text(
                                  _readIds(data[k]).map(label).join(' · '),
                                ),
                                trailing: const Icon(Icons.edit_outlined),
                                onTap: () async {
                                  final ids = await _editIds(
                                    context,
                                    k == 'effects'
                                        ? t('全星系追加', 'Add globally')
                                        : t('全星系停用', 'Disable globally'),
                                    _readIds(data[k]),
                                    widget.en,
                                    limit: k == 'effects' ? 32 : 64,
                                  );
                                  if (ids != null && context.mounted) {
                                    if (ids.any(index.rows.containsKey)) {
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            t(
                                              '请在「奖励战备」中编辑配发项。',
                                              'Use Rewards to edit stratagem grants.',
                                            ),
                                          ),
                                        ),
                                      );
                                      return;
                                    }
                                    change(() {
                                      final other = k == 'effects'
                                          ? 'blocked'
                                          : 'effects';
                                      data[k] = ids.toList();
                                      data[other] = (_readIds(
                                        data[other],
                                      )..removeAll(ids)).toList();
                                    });
                                  }
                                },
                              ),
                            OutlinedButton.icon(
                              onPressed: () async {
                                final id = await _chooseRow(
                                  context,
                                  t('添加全星系效果', 'Add global effect'),
                                  [
                                    for (final e in widget.effects)
                                      if (!selected.contains(e['id']) &&
                                          !index.rows.containsKey(e['id']))
                                        (
                                          e['id'] as int,
                                          recordName(e, widget.en),
                                          '#${e["id"]}',
                                        ),
                                  ],
                                  widget.en,
                                );
                                if (mounted && id != null) {
                                  toggle('effects', id);
                                }
                              },
                              icon: const Icon(Icons.add),
                              label: Text(t('从目录选择', 'Browse effects')),
                            ),
                            const Divider(),
                            SwitchListTile(
                              title: Text(t('在本机隐藏 DSS', 'Hide DSS locally')),
                              value: data['stationOff'] == true,
                              onChanged: (v) =>
                                  change(() => data['stationOff'] = v),
                            ),
                            Text(
                              t(
                                '事件及 DSS · 勾选要停用的编号',
                                'Events and DSS · Check IDs to disable',
                              ),
                            ),
                            if (globalEvents.isNotEmpty)
                              TextButton(
                                onPressed: () => muteEvents(globalEvents),
                                child: Text(
                                  blocked.containsAll(globalEvents)
                                      ? t(
                                          '恢复官方全局事件',
                                          'Restore all global events',
                                        )
                                      : t(
                                          '停用全部官方全局事件',
                                          'Mute all global events',
                                        ),
                                ),
                              ),
                            for (final id in {
                              ...events,
                              ...dss,
                            }.where((id) => !index.rows.containsKey(id)))
                              CheckboxListTile(
                                title: Text(label(id)),
                                subtitle: Text(
                                  dss.contains(id)
                                      ? 'DSS'
                                      : t('战况事件', 'War event'),
                                ),
                                value: blocked.contains(id),
                                onChanged: (_) => toggle('blocked', id),
                              ),
                          ],
                        ),
                        ListView(
                          children: [
                            Text(
                              t(
                                '修改作用于使用该编号的所有星球。重启读取目录后生效，定义不符时保持原值。',
                                'Values apply anywhere the ID is used. Restart to reload. Mismatched definitions are kept unchanged.',
                              ),
                            ),
                            for (final k in (a['values'] as Map? ?? {}).keys)
                              Builder(
                                builder: (context) {
                                  final rule = a['values'][k];
                                  return ListTile(
                                    title: Text(label(int.parse(k))),
                                    subtitle: Text(
                                      '${t("原值", "Default")} ${rule[2]}  ·  ${rule[3]} … ${rule[4]}',
                                    ),
                                    trailing: values.containsKey(k)
                                        ? TextButton(
                                            onPressed: () => change(() {
                                              values.remove(k);
                                              data['values'] = values;
                                            }),
                                            child: Text(
                                              '${values[k]} · ${t("还原", "Reset")}',
                                            ),
                                          )
                                        : const Icon(Icons.edit_outlined),
                                    onTap: () async {
                                      final v = await _askNumber(
                                        context,
                                        label(int.parse(k)),
                                        rule[3],
                                        rule[4],
                                        initial: values[k] ?? rule[2],
                                      );
                                      if (mounted && v != null) {
                                        change(() {
                                          values[k] = v;
                                          data['values'] = values;
                                        });
                                      }
                                    },
                                  );
                                },
                              ),
                          ],
                        ),
                        ShipDecorSettings(
                          data: data,
                          atlas: a,
                          en: widget.en,
                          report: widget.decorReport,
                          onChange: (key, value) => change(() {
                            if (value == null) {
                              data.remove(key);
                            } else {
                              data[key] = value;
                            }
                          }),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 18),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 14,
                    runSpacing: 6,
                    children: [
                      TextButton(
                        onPressed: widget.busy
                            ? null
                            : () => widget.onDraft({}),
                        child: Text(t('恢复规则默认值', 'Reset rules')),
                      ),
                      Text(
                        overflow
                            ? t('超出全局容量', 'Over capacity')
                            : t(
                                '追加 $total / 32 · 含 ${_readIds(extra["effects"]).length} 项奖励',
                                '$total / 32 additions · ${_readIds(extra["effects"]).length} grants',
                              ),
                        style: TextStyle(
                          color: overflow
                              ? colors.error
                              : colors.onSurfaceVariant,
                        ),
                      ),
                      if (dirty)
                        TextButton(
                          onPressed: widget.busy
                              ? null
                              : () => widget.onDraft(null),
                          child: Text(t('撤销修改', 'Discard')),
                        ),
                      FilledButton(
                        onPressed: !dirty || overflow || widget.busy
                            ? null
                            : save,
                        child: Text(t('保存全星系设置', 'Save galaxy')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BatchDialog extends StatefulWidget {
  const _BatchDialog({
    required this.ids,
    required this.targets,
    required this.planets,
    required this.en,
    required this.name,
    required this.effects,
    required this.atlas,
  });
  final List<int> ids;
  final List<Json> targets, planets, effects;
  final bool en;
  final String Function(int) name;
  final Json atlas;
  @override
  State<_BatchDialog> createState() => _BatchDialogState();
}

class _BatchDialogState extends State<_BatchDialog> {
  final ids = <int>{};
  bool replace = false;
  int? source;
  String? error;
  int mode = 0;
  String t(String zh, String en) => _atlasText(widget.en, zh, en);
  Json existing(int pid) =>
      widget.targets.where((r) => r['planet'] == pid).firstOrNull ??
      _draftFor(pid);
  void submit() {
    final targets = <Json>[];
    for (final pid in widget.ids) {
      final old = existing(pid);
      final next = Json.from(old);
      if (mode == 0 && ids.isEmpty && !replace) {
        setState(() => error = t('请先添加词条', 'Add effects first'));
        return;
      }
      final merged = _RewardIndex(
        widget.effects,
        widget.atlas,
      ).dedupe({if (!replace) ..._readIds(old['effects']), ...ids});
      if (mode != 2 && _occupied(merged, {}) > 32) {
        setState(
          () => error = t(
            '#$pid 合并后超限，未保存整批',
            '#$pid exceeds 32. Batch unchanged.',
          ),
        );
        return;
      }
      if (mode != 2) {
        next['effects'] = merged.toList();
        if (replace) next.remove('variant_groups');
        next.remove('exclude_effects');
        next['explicit_effects'] = true;
        next['effect_mode'] = replace
            ? 'replace'
            : old['effect_mode'] ?? 'append';
      }
      if (mode == 2) {
        if (source == null) {
          setState(() => error = t('请选择来源星球', 'Select a source planet'));
          return;
        }
        final from = existing(source!);
        for (final k in [
          'campaign',
          'campaign_type',
          'owner',
          'campaign_race',
          'campaign_count',
          'force_open',
          'open_regions',
          'initialize_regions',
          'defense_source',
          'defense_level',
          'defense_hours',
          'defense_count',
          'resource_event',
        ]) {
          if (from.containsKey(k)) {
            next[k] = from[k];
          } else {
            next.remove(k);
          }
        }
      }
      targets.add(next);
    }
    Navigator.pop(context, {'targets': targets});
  }

  Future<void> copy() async {
    final p = await _chooseRow(context, t('选择来源星球', 'Source planet'), [
      for (final p in widget.planets)
        if (mode != 2 || widget.targets.any((v) => v['planet'] == p['id']))
          (p['id'] as int, recordName(p, widget.en), '#${p["id"]}'),
    ], widget.en);
    if (!mounted || p == null) return;
    final row = widget.planets.firstWhere((r) => r['id'] == p),
        plan = existing(p);
    final native = _readIds(row['originalEffects'] ?? row['snapshotEffects']);
    final active = plan['enabled'] != false;
    if (active) {
      native.removeAll(_readIds(plan['atlas']?['blocked']));
      native.removeAll(_readIds(plan['exclude_effects']));
    }
    setState(() {
      source = p;
      ids.clear();
      if (!active || plan['effect_mode'] != 'replace') ids.addAll(native);
      if (active) ids.addAll(_readIds(plan['effects']));
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(
      t('批量编辑 · ${widget.ids.length} 颗星球', 'Edit ${widget.ids.length} planets'),
    ),
    content: SizedBox(
      width: 570,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.ids.map(widget.name).join('、'),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            children: [
              for (final (i, s)
                  in (widget.en
                          ? [
                              'Select effects',
                              'Copy effects',
                              'Copy operations',
                            ]
                          : ['选择词条', '复制词条', '复制作战'])
                      .indexed)
                ChoiceChip(
                  label: Text(s),
                  selected: mode == i,
                  onSelected: (_) => setState(() {
                    mode = i;
                    error = null;
                    source = null;
                    ids.clear();
                  }),
                ),
            ],
          ),
          if (mode > 0)
            OutlinedButton.icon(
              onPressed: copy,
              icon: const Icon(Icons.content_copy),
              label: Text(
                source == null
                    ? t('选择来源星球', 'Choose source')
                    : widget.name(source!),
              ),
            ),
          if (mode != 2) ...[
            Wrap(
              spacing: 6,
              children: [
                OutlinedButton(
                  onPressed: () async {
                    final v = await _editIds(
                      context,
                      t('批量词条编号', 'Batch IDs'),
                      ids,
                      widget.en,
                      limit: 32,
                    );
                    if (v != null && mounted) {
                      setState(() {
                        ids.clear();
                        ids.addAll(v);
                      });
                    }
                  },
                  child: Text(t('按 ID 添加', 'Add by ID')),
                ),
                OutlinedButton(
                  onPressed: () async {
                    final v = await _chooseRow(
                      context,
                      t('选择词条', 'Choose effect'),
                      [
                        for (final r in [
                          ...widget.effects,
                          ..._extraRows(widget.atlas),
                        ])
                          (
                            r['id'] as int,
                            recordName(r, widget.en),
                            '#${r["id"]}',
                          ),
                      ],
                      widget.en,
                    );
                    if (v != null && mounted) setState(() => ids.add(v));
                  },
                  child: Text(t('选择词条', 'Select effect')),
                ),
              ],
            ),
            Wrap(
              spacing: 4,
              children: [
                for (final id in ids)
                  InputChip(
                    label: Text('#$id'),
                    onDeleted: () => setState(() => ids.remove(id)),
                  ),
              ],
            ),
            SwitchListTile(
              title: Text(t('全部覆盖', 'Replace all')),
              subtitle: Text(
                replace && ids.isEmpty
                    ? t('将清空目标星球的活动词条', 'Clears active effects')
                    : t(
                        '关闭时合并去重，保留原保存方式',
                        'Off merges IDs and keeps the previous mode',
                      ),
              ),
              value: replace,
              onChanged: (v) => setState(() => replace = v),
            ),
          ],
          Text(
            t(
              '保留各星球的城市、工厂、地形、独立战备试验和启用开关。',
              'Regions, terrain, separate trials and switches remain independent.',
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
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(t('取消', 'Cancel')),
      ),
      FilledButton(
        onPressed: mode > 0 && source == null ? null : submit,
        child: Text(t('保存整批', 'Save batch')),
      ),
    ],
  );
}
