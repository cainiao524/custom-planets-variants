part of 'terrain_preview.dart';

enum _TerrainScope { all, hidden, uniqueRegion }

const _regionNames = {
  'arctic_glacier_base': '冰川',
  'arctic_glacier_coldrocky': '冰川岩地',
  'bug_hiveworld': '虫窝世界',
  'coniferous_base': '针叶林',
  'cyberstan': '生化斯坦',
  'deciduous_autumn': '秋季落叶林',
  'deciduous_base': '落叶林',
  'deciduous_crimson': '绯红落叶林',
  'generation_testing': '地形生成测试',
  'magma_base': '熔岩',
  'moor_arid': '干旱荒原',
  'moor_baseplanet': '荒原',
  'moor_red': '红色荒原',
  'moor_tundra': '苔原',
  'oasis_base': '绿洲',
  'oasis_bleak': '荒凉绿洲',
  'primordial_base': '原始地貌',
  'primordial_blue': '蓝色原始地貌',
  'primordial_bug': '虫族原始地貌',
  'primordial_dead': '死寂原始地貌',
  'primordial_purple': '紫色原始地貌',
  'primordial_tutorial': '原始地貌教程',
  'rift_active': '寂域裂隙',
  'sandy_acid': '酸性沙漠',
  'sandy_base': '沙漠',
  'sandy_mineral': '矿物沙漠',
  'sandy_moon': '月球沙地',
  'sandy_spiky': '尖岩沙漠',
  'sandy_tutorial': '沙漠教程',
  'superearth': '超级地球',
  'swamp_base': '沼泽',
  'swamp_haunted': '幽魂沼泽',
};

String _regionLabel(String region, bool english) => region
    .split(' / ')
    .map((part) {
      final key = part.replaceFirst('region_', '');
      return english ? key.replaceAll('_', ' ') : _regionNames[key] ?? part;
    })
    .join(' / ');

class TerrainDialog extends StatefulWidget {
  const TerrainDialog({
    super.key,
    required this.core,
    required this.english,
    required this.planetName,
    required this.preferredPlanets,
    this.initialPlanet,
    this.legacyTerrain = const {},
  });
  final CpvApi core;
  final bool english;
  final String Function(int) planetName;
  final List<int> preferredPlanets;
  final int? initialPlanet;
  final Map<int, int> legacyTerrain;

  @override
  State<TerrainDialog> createState() => _TerrainDialogState();
}

class _TerrainDialogState extends State<TerrainDialog> {
  _Snapshot? snapshot;
  Map<int, _Terrain> catalog = {};
  Map<int, int> changes = {};
  Map<int, int> nativeIndex = {};
  Set<int> hidden = {};
  Set<int> uniqueRegions = {};
  int? target;
  int? source;
  bool busy = false;
  bool stale = false;
  bool captured = false;
  String? message;
  Map? report;

  String t(String zh, String en) => widget.english ? en : zh;
  String entry(int i) => '${widget.planetName(i)} · #$i';
  String terrainName(int hash) {
    final index = nativeIndex[hash];
    final name = catalog[hash]?.name ?? _hex(hash);
    if (index == null && catalog.containsKey(hash)) {
      return '${_regionLabel(catalog[hash]!.region, widget.english)} · $name';
    }
    return index == null || widget.english
        ? name
        : '${widget.planetName(index)} · $name';
  }

  @override
  void initState() {
    super.initState();
    load();
  }

  void select(int index) {
    target = index;
    source = changes[index];
  }

  Future<void> load() async {
    setState(() {
      busy = true;
      message = null;
    });
    try {
      final data = await widget.core.call('terrain');
      final state = await widget.core.call('state');
      final original = _readSnapshot(data['snapshot']);
      final entries = _readCatalog(data['catalog'], _planetIdentitySha256);
      if (!mounted) return;
      setState(() {
        snapshot = original;
        nativeIndex = {
          for (final row in original.planets.entries) row.value: row.key,
        };
        catalog = {for (final row in entries) row.hash: row};
        // WarInfo identifies terrain by settings hash, not by planet index.
        final mappedRegions = {
          for (final row in entries)
            if (nativeIndex.containsKey(row.hash)) row.region,
        };
        hidden = catalog.keys.toSet().difference(nativeIndex.keys.toSet());
        uniqueRegions = {
          for (final id in hidden)
            if (!mappedRegions.contains(catalog[id]!.region)) id,
        };
        captured = data['captured'] == true;
        stale = data['stale'] == true;
        report = state['health']?['terrain'] as Map?;
        changes = {
          for (final row in data['plan']?['changes'] ?? [])
            row['targetIndex'] as int: row['sourceSettingsHash'] as int,
        };
        select(
          [
            ?target,
            ?widget.initialPlanet,
            ...changes.keys,
            ...widget.preferredPlanets,
            ...original.planets.keys,
          ].firstWhere(original.planets.containsKey),
        );
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => message = t(
            '读取失败，请刷新地形。',
            'Could not load terrain. Refresh to retry.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Map<String, dynamic> plan(Map<int, int> selected) => {
    'build': _build,
    'warId': snapshot!.war,
    'layoutVersion': snapshot!.layout,
    'changes': [
      for (final index in selected.keys.toList()..sort())
        {
          'targetIndex': index,
          'expectedSettingsHash': snapshot!.planets[index],
          'sourceSettingsHash': selected[index],
        },
    ],
  };

  Future<void> save(Map<int, int> selected) async {
    setState(() {
      busy = true;
      message = null;
    });
    try {
      await widget.core.call('terrain', {
        'plan': selected.isEmpty ? null : plan(selected),
      });
      if (!mounted) return;
      setState(() {
        changes = selected;
        stale = false;
        report = null;
        select(target!);
        message = selected.isEmpty
            ? t(
                '已清除地形切换。请重新进入游戏，旧星图地形仍会生效。',
                'Cleared. Restart the game. Any legacy map terrain still applies.',
              )
            : t(
                '已保存。请开启代理并重新进入游戏，刷新后查看应用状态。',
                'Saved. Run the proxy, restart the game and refresh to check status.',
              );
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => message = t(
            '保存失败。请刷新并核对原地形和布局，最多可设 64 颗星球。',
            'Save failed. Refresh and check native terrain, layout and the 64-planet limit.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> pick(
    bool isEntry, {
    _TerrainScope scope = _TerrainScope.all,
  }) async {
    final preferred = {...changes.keys, ...widget.preferredPlanets};
    final entries = {
      ...preferred.where(snapshot!.planets.containsKey),
      ...snapshot!.planets.keys,
    };
    String query = '';
    final chosen = await showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (_, update) {
          final words = query.trim().toLowerCase().split(RegExp(r'\s+'));
          final sources = switch (scope) {
            _TerrainScope.all => catalog.keys,
            _TerrainScope.hidden => hidden,
            _TerrainScope.uniqueRegion => uniqueRegions,
          };
          final list = (isEntry ? entries : sources).where((id) {
            final label = isEntry
                ? entry(id)
                : '${terrainName(id)} ${catalog[id]!.search} ${_regionLabel(catalog[id]!.region, false)} ${hidden.contains(id) ? "隐藏 hidden" : ""}';
            return words.every(label.toLowerCase().contains);
          }).toList();
          return AlertDialog(
            title: Text(
              isEntry ? t('入口星球', 'Entry planet') : t('地形来源', 'Terrain source'),
            ),
            content: SizedBox(
              width: 565,
              height: math.min(490, MediaQuery.sizeOf(ctx).height * .60),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    autofocus: true,
                    onChanged: (s) => update(() => query = s),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      hintText: isEntry
                          ? t('星球名或编号', 'Name or index')
                          : t(
                              '名称、地区、内部名或哈希',
                              'Name, region, internal name or hash',
                            ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (!isEntry) ...[
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final item in [
                          (_TerrainScope.all, t('全部', 'All'), catalog.length),
                          (
                            _TerrainScope.hidden,
                            t('隐藏地形', 'Hidden'),
                            hidden.length,
                          ),
                          (
                            _TerrainScope.uniqueRegion,
                            t('独有地貌', 'Unique regions'),
                            uniqueRegions.length,
                          ),
                        ])
                          ChoiceChip(
                            key: ValueKey('terrain-scope-${item.$1.name}'),
                            label: Text('${item.$2} ${item.$3}'),
                            selected: scope == item.$1,
                            showCheckmark: false,
                            onSelected: (_) => update(() => scope = item.$1),
                          ),
                      ],
                    ),
                    if (scope != _TerrainScope.all)
                      Text(
                        scope == _TerrainScope.hidden
                            ? t(
                                '当前星图未使用的地形来源，部分与现有星球地貌相同。',
                                'Unused by the current map. Some share the same landscape.',
                              )
                            : t(
                                '当前星图没有相同的高低地区域组合。部分为测试或教程地形。',
                                'No matching lowland and highland pair on the map. Includes test and tutorial terrain.',
                              ),
                        style: Theme.of(ctx).textTheme.bodySmall,
                      ),
                  ],
                  if (list.isEmpty) Text(t('无匹配项', 'No matches')),
                  Expanded(
                    child: ListView.builder(
                      key: ValueKey((scope, query)),
                      itemCount: list.length,
                      itemBuilder: (_, i) {
                        final id = list[i];
                        return ListTile(
                          key: ValueKey('terrain-choice-$id'),
                          selected: isEntry ? id == target : id == source,
                          title: Text(isEntry ? entry(id) : terrainName(id)),
                          subtitle: Text(
                            isEntry
                                ? _hex(snapshot!.planets[id]!)
                                : [
                                    if (hidden.contains(id)) t('隐藏', 'Hidden'),
                                    if (catalog[id]!.internal !=
                                        catalog[id]!.name)
                                      catalog[id]!.internal,
                                    catalog[id]!.region,
                                    '$id',
                                    _hex(id),
                                  ].join(' · '),
                          ),
                          trailing: isEntry && changes.containsKey(id)
                              ? const Icon(Icons.landscape_outlined)
                              : null,
                          onTap: () => Navigator.pop(ctx, id),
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
                child: Text(t('取消', 'Cancel')),
              ),
            ],
          );
        },
      ),
    );
    if (mounted && chosen != null) {
      setState(() {
        message = null;
        if (isEntry) {
          select(chosen);
        } else {
          source = chosen == snapshot!.planets[target] ? null : chosen;
        }
      });
    }
  }

  String status() {
    if (message != null) return message!;
    if (stale) {
      return t(
        '战局或原地形已变化，旧方案已跳过。请重新选择。',
        'Previous settings no longer match. Choose terrain again.',
      );
    }
    if (report?['status'] == 'not_modified') {
      return t(
        'WarInfo 返回 304，没有收到地形数据。请开启代理后重进游戏。',
        'WarInfo returned 304 without data. Restart the game with the proxy on.',
      );
    }
    if (report?['status'] == 'http_error') {
      return t(
        'WarInfo 请求失败，HTTP ${report?["http"]}。',
        'WarInfo request failed with HTTP ${report?["http"]}.',
      );
    }
    if (['invalid', 'incompatible', 'stale'].contains(report?['status'])) {
      return t(
        '上次 WarInfo 或方案未匹配，已跳过地形切换。请刷新。',
        'WarInfo or plan mismatch. Terrain changes skipped. Refresh.',
      );
    }
    final active = (report?['returned'] ?? report?['applied']) as Map?;
    if (changes.isEmpty) {
      final legacy = widget.legacyTerrain[target];
      if (legacy == null) return t('保留原地形。', 'Using native terrain.');
      if (active?['$target'] == legacy) {
        return t(
          '上次 WarInfo 返回旧星图地形。',
          'Last WarInfo used legacy map terrain.',
        );
      }
    }
    final matches =
        changes.isNotEmpty &&
        report?['status'] == 'local_response' &&
        report?['warId'] == snapshot!.war &&
        report?['layoutVersion'] == snapshot!.layout &&
        changes.entries.every((e) => active?['${e.key}'] == e.value);
    if (matches) {
      return t(
        '本机 WarInfo 已替换 ${changes.length} 颗星球的地形哈希。请新开行动验证。',
        'Local WarInfo updated for ${changes.length} planets. Verify in a new operation.',
      );
    }
    return t(
      '已保存，等待本机收到 WarInfo。请开启代理并重新进入游戏。',
      'Saved. Start the proxy and restart the game to load WarInfo.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = snapshot;
    final index = target;
    final original = current?.planets[index];
    final legacy = widget.legacyTerrain[index];
    final received = report?['original']?['$index'];
    final returned = report?['returned']?['$index'];
    final dirty = source != changes[index];
    return AlertDialog(
      title: Row(
        children: [
          Expanded(child: Text(t('地形切换', 'Terrain'))),
          IconButton(
            tooltip: t('刷新', 'Refresh'),
            onPressed: busy ? null : load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      content: SizedBox(
        width: 610,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (busy) const LinearProgressIndicator(),
              if (current != null && index != null && original != null) ...[
                Text(
                  '${captured ? t("最近采集", "Captured") : t("内置快照", "Built-in snapshot")} · War ${current.war} / ${current.layout} · ${catalog.length} ${t("个地形", "terrains")}',
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                const SizedBox(height: 8),
                ListTile(
                  key: const ValueKey('terrain-entry'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.public),
                  trailing: const Icon(Icons.expand_more),
                  title: Text(entry(index)),
                  subtitle: Text(
                    '${t("入口星球", "Entry planet")} · ${_hex(original)}',
                  ),
                  onTap: busy ? null : () => pick(true),
                ),
                ListTile(
                  key: const ValueKey('terrain-source'),
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.landscape_outlined),
                  trailing: const Icon(Icons.expand_more),
                  title: Text(
                    source == null
                        ? t('选择地形来源', 'Select terrain source')
                        : terrainName(source!),
                  ),
                  subtitle: Text(
                    source == null
                        ? legacy == null
                              ? t('保留原地形', 'Keep original terrain')
                              : terrainName(legacy)
                        : '${catalog[source]!.region} · ${_hex(source!)}',
                  ),
                  onTap: busy ? null : () => pick(false),
                ),
                if (legacy != null)
                  Text(
                    t(
                      '旧星图地形 #$legacy。地形切换优先，恢复后沿用旧地形。要恢复原版，请在星图参数中清除旧地形并保存。',
                      'Legacy terrain #$legacy. Terrain takes priority. Restoring falls back to the legacy setting. Clear it in Map edits and save to use native terrain.',
                    ),
                  ),
                if (received is int && returned is int)
                  Text(
                    t(
                      '上次 WarInfo #$index · 收到 $received → 返回 $returned · ${terrainName(returned)}',
                      'Last WarInfo #$index · Received $received → returned $returned · ${terrainName(returned)}',
                    ),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    key: const ValueKey('terrain-hidden'),
                    icon: const Icon(Icons.landscape_outlined, size: 18),
                    onPressed: busy || hidden.isEmpty
                        ? null
                        : () => pick(false, scope: _TerrainScope.hidden),
                    label: Text(
                      '${t("隐藏地形", "Hidden terrain")} (${hidden.length})',
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                if (changes.isNotEmpty)
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final id in changes.keys)
                        ActionChip(
                          label: Text('#$id'),
                          onPressed: busy
                              ? null
                              : () => setState(() {
                                  select(id);
                                  message = null;
                                }),
                        ),
                    ],
                  ),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    FilledButton(
                      onPressed: busy || !dirty || source == null
                          ? null
                          : () => save({...changes, index: source!}),
                      child: Text(t('应用地形', 'Apply terrain')),
                    ),
                    TextButton(
                      onPressed:
                          busy ||
                              (source == null && !changes.containsKey(index))
                          ? null
                          : () {
                              if (changes.containsKey(index)) {
                                save({...changes}..remove(index));
                              } else {
                                setState(() => source = null);
                              }
                            },
                      child: Text(
                        legacy == null
                            ? t('恢复本星球', 'Restore planet')
                            : t('恢复旧星图地形', 'Restore legacy terrain'),
                      ),
                    ),
                    if (stale)
                      TextButton(
                        onPressed: busy ? null : () => save({}),
                        child: Text(t('清除失效方案', 'Clear stale plan')),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  t(
                    '已保存的地形可在「方案库 → 导出方案」中单独导出，也可随星球一起导出。',
                    'Use Plan library → Export plans to share terrain alone or with planet settings.',
                  ),
                ),
                const SizedBox(height: 8),
              ],
              if (!busy)
                Text(
                  status(),
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy
              ? null
              : () => showDialog<void>(
                  context: context,
                  builder: (_) => TerrainPreviewDialog(
                    english: widget.english,
                    planetName: widget.planetName,
                  ),
                ),
          child: Text(t('离线预览与导出', 'Preview & export')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('关闭', 'Close')),
        ),
      ],
    );
  }
}
