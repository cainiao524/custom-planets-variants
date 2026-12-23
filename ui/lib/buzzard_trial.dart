part of 'main.dart';

const _manualItemBase = 0x100000000;
// Only count companions CPV grants. The game handles Buzzard rearm itself.
const _trialCompanion = <int, int>{
  3: 54,
  19: 54,
  33: 54,
  38: 54,
  41: 54,
  53: 54,
  72: 54,
  139: 54,
  148: 54,
  157: 54,
  164: 54,
};
const _extensionTypes = <int>[
  125,
  109,
  156,
  79,
  46,
  115,
  140,
  20,
  9,
  30,
  75,
  152,
  105,
  1,
  141,
  64,
  97,
  108,
  14,
  96,
  56,
  144,
  74,
  38,
  164,
  19,
  72,
  33,
  49,
  42,
  8,
  89,
  82,
  62,
  25,
  17,
  100,
  133,
  121,
  86,
  90,
  129,
  70,
  151,
  92,
  5,
  130,
  68,
  136,
  36,
  58,
  98,
  124,
  113,
  147,
  45,
  34,
  93,
  11,
  94,
  135,
  163,
  22,
  99,
  120,
  40,
  161,
  76,
  91,
  16,
  15,
  138,
  77,
  39,
  103,
  18,
  80,
  153,
  52,
  143,
  107,
  166,
  43,
  7,
  81,
  122,
  112,
  78,
  102,
  95,
  119,
  31,
  128,
  21,
  134,
  88,
  85,
  87,
  71,
  142,
];
// Keep official grants aligned with assets/stratagem_trials.json and Rust occupied_slots.
const _officialGrantTypes = <int, int>{
  1127: 3,
  1128: 3,
  1129: 118,
  1130: 35,
  1133: 48,
  1137: 61,
  1139: 148,
  1142: 3,
  1143: 101,
  1145: 118,
  1147: 37,
  1148: 29,
  1149: 149,
  1150: 111,
  1152: 158,
  1153: 61,
  1154: 63,
  1155: 27,
  1156: 157,
  1160: 37,
  1161: 148,
  1162: 29,
  1163: 157,
  1165: 149,
  1166: 3,
  1167: 123,
  1168: 167,
  1169: 165,
  1170: 59,
  1171: 12,
  1172: 44,
  1173: 10,
  1174: 48,
  1178: 24,
  1179: 27,
  1181: 6,
  1194: 117,
  1200: 114,
  1207: 162,
  1226: 84,
  1227: 101,
  1231: 50,
  1233: 106,
  1235: 12,
  1237: 137,
  1247: 50,
  1254: 35,
  1256: 65,
  1263: 13,
  1267: 44,
  1274: 13,
  1276: 24,
  1277: 117,
  1279: 116,
  1280: 83,
  1281: 41,
  1284: 145,
  1301: 73,
  1302: 127,
  1328: 59,
  1331: 126,
  1332: 26,
  1334: 69,
  1335: 23,
  1343: 148,
  1347: 60,
  1348: 146,
  1349: 2,
  1351: 132,
  1383: 4,
  1388: 126,
  1389: 32,
  1390: 110,
  1392: 28,
  1393: 150,
  1397: 160,
  1398: 57,
  1399: 67,
  1416: 47,
  1419: 139,
  1420: 131,
  1421: 154,
  1422: 50,
  1423: 55,
  1426: 53,
  1427: 159,
  1437: 148,
  1438: 62,
  1439: 156,
  1440: 46,
};
const _extendedBuzzards = [125, 109, 156, 79, 46, 115, 140, 20];
Set<int> _trialSelection(Map? row) => <int>{
  ...List<int>.from(row?['types'] ?? []),
  for (final n in row?['itemIds'] ?? []) _manualItemBase + (n as int),
};
Set<int> _withRearm(Set<int> ids) => <int>{
  ...ids,
  for (final i in ids)
    if (_trialCompanion[i] != null) _trialCompanion[i]!,
};
int _trialSlots(Set<int> types) => _withRearm(types).length;
int _occupied(Set<int> selected, Set<int> trial) {
  final grants = _withRearm(trial);
  var other = 0;
  for (final n in selected) {
    if (n >= 9001 && n <= 9100) {
      grants.add(_extensionTypes[n - 9001]);
    } else if (_officialGrantTypes[n] case final int type) {
      grants.add(type);
    } else {
      other++;
    }
  }
  return grants.length + other;
}

Iterable<Json> _trialRows(Json? config) sync* {
  if (config == null) return;
  yield config;
  for (final row in config['others'] ?? []) {
    yield Json.from(row);
  }
}

Json? _trialFor(Json? config, int? planet) =>
    _trialRows(config).where((row) => row['planet'] == planet).firstOrNull;

// Keep type numbers out of the regular effect ID set, even in a draft.
class BuzzardDraft {
  BuzzardDraft(Json config, int planet)
    : initial = Set<int>.from(
        _trialRows(config)
                .where(
                  (row) => row['enabled'] == true && row['planet'] == planet,
                )
                .firstOrNull?['types'] ??
            [],
      );

  final Set<int> initial;
  late final Set<int> selected = {...initial};
  bool get changed => !setEquals(initial, selected);
}

class _BuzzardTrialPage extends StatefulWidget {
  final List<Json> effects;
  const _BuzzardTrialPage({
    required this.effects,
    this.initialPlanet,
    required this.core,
    required this.en,
    required this.planets,
    required this.proxy,
    required this.surface,
    required this.heading,
    required this.options,
    required this.targets,
    required this.onSaved,
  });

  final int? initialPlanet;
  final CpvApi core;
  final bool en;
  final ValueListenable<List<Json>> planets;
  final Json proxy;
  final Widget Function(Widget) surface;
  final Widget Function(String, String, List<Widget>) heading;
  final List<Json> options, targets;
  final ValueChanged<Json> onSaved;

  @override
  State<_BuzzardTrialPage> createState() => _BuzzardTrialPageState();
}

class _BuzzardTrialPageState extends State<_BuzzardTrialPage> {
  late List<Json> options = widget.options;
  final search = TextEditingController();
  final scroll = ScrollController();
  String category = 'all';
  bool onlySelected = false;
  String? feedback;
  bool feedbackError = false;
  final drafts = <int, Set<int>>{};
  final liveItems = <int, int>{};
  @override
  void dispose() {
    search.dispose();
    scroll.dispose();
    super.dispose();
  }

  Json? saved;
  int? planet;
  final selected = <int>{};
  bool busy = false;
  bool failed = false;

  String t(String zh, String en) => widget.en ? en : zh;
  Json? get current => _trialFor(saved, planet);
  bool get enabled => current?['enabled'] == true;
  bool get changed => !setEquals(selected, _trialSelection(current));

  void selectPlanet(int? id) {
    if (planet != null) drafts[planet!] = {...selected};
    final previous = {...selected};
    final first = planet == null && id != null;
    planet = id;
    failed = false;
    feedback = null;
    selected
      ..clear()
      ..addAll(
        drafts[id] ??
            (first && current == null ? previous : _trialSelection(current)),
      );
    resetScroll();
  }

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      final config = Json.from(await widget.core.call('buzzard_trial'));
      final fetched = await widget.core.call('trial_catalog');
      if (fetched is Map && fetched['entries'] is List) {
        options = _CpvAppState.rows(fetched['entries']);
        for (final row in fetched['live'] ?? []) {
          if (row is List &&
              row.length == 2 &&
              row[0] is int &&
              row[1] is int) {
            liveItems[row[0] as int] = row[1] as int;
          }
        }
      }
      if (!mounted) return;
      setState(() {
        saved = config;
        selectPlanet(widget.initialPlanet ?? config['planet'] as int?);
      });
    } catch (_) {
      if (mounted) setState(() => failed = true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save(bool active) async {
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      final plan = Json.from(
        await widget.core.call('buzzard_trial', {
          'enabled': active,
          'planet': planet,
          'types': selected.where((n) => n < _manualItemBase).toList()..sort(),
          if (selected.any((n) => n >= _manualItemBase))
            'itemIds':
                selected
                    .where((n) => n >= _manualItemBase)
                    .map((n) => n - _manualItemBase)
                    .toList()
                  ..sort(),
        }),
      );
      widget.onSaved(plan);
      if (mounted) {
        setState(() {
          saved = plan;
          feedback = null;
          feedbackError = false;
          selected
            ..clear()
            ..addAll(_trialSelection(current));
          drafts.remove(planet);
        });
      }
    } catch (_) {
      if (mounted) setState(() => failed = true);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> choosePlanet() async {
    final result = await showDialog<Json>(
      context: context,
      builder: (_) => PlanetPicker(
        planets: widget.planets.value,
        live: widget.planets,
        en: widget.en,
      ),
    );
    if (mounted && result != null && result['id'] != planet) {
      setState(() => selectPlanet(result['id'] as int));
    }
  }

  String status() {
    if (!enabled) {
      return t(
        '试验已关闭。选择星球和战备后启用。',
        'Off. Choose a planet and at least one entry to start.',
      );
    }
    if (changed) {
      return t(
        '更改尚未保存，仍使用上次的试验设置。',
        'Unsaved changes. The previous selection is still active.',
      );
    }
    if (widget.proxy['active'] != true) {
      return t(
        '已保存。请在「连接游戏」开启代理，再重新进入游戏。',
        'Saved. Enable the proxy in Connect game, then restart the game.',
      );
    }
    final report = widget.proxy['health']?['buzzard_trial'] as Map?;
    if (report?['status'] == 'invalid') {
      return t(
        '无法读取本地试验设置，请关闭后重新启用。',
        'Invalid local trial settings. Disable and re-enable the trial.',
      );
    }
    final local =
        report?['planets']?['$planet'] as Map? ??
        (report?['planet'] == planet ? report : null);
    if (local == null || !setEquals(selected, _trialSelection(local))) {
      return t(
        '已启用，等待游戏重新读取目录。',
        'Enabled. Waiting for the game to reload its catalogs.',
      );
    }
    for (final key in ['items', 'effects']) {
      final label = key == 'items'
          ? t('物品目录', 'Item catalog')
          : t('战况词条目录', 'War effect catalog');
      if (report?[key] == 'collision') {
        return t(
          '$label 存在 ID 冲突，已跳过试验。',
          '$label ID conflict. Trial skipped.',
        );
      }
      if (report?[key] == 'incompatible') {
        return t('$label 不兼容，已跳过试验。', '$label incompatible. Trial skipped.');
      }
    }
    if (report?['items'] != 'ready' || report?['effects'] != 'ready') {
      final waiting = [
        if (report?['items'] != 'ready') t('物品目录', 'item catalog'),
        if (report?['effects'] != 'ready') t('战况词条目录', 'war effect catalog'),
      ].join(widget.en ? ' / ' : '、');
      return t(
        '等待读取$waiting。若未刷新，请重新进入游戏。',
        'Waiting for $waiting. Restart the game if needed.',
      );
    }
    return switch (local['status']) {
      'missing_planet' => t(
        '本次战况没有这颗星球。',
        'Planet missing from the current war status.',
      ),
      'full' => t(
        '合并后超过 32 项，已跳过本次试验。',
        'Over 32 effects after merging. Trial skipped.',
      ),
      'pending_items' => t(
        '物品 ${local["pendingItems"]} 等待目录匹配，其他已确认项已处理。',
        'Waiting for items ${local["pendingItems"]}. Verified entries processed.',
      ),
      'local_response' => t(
        '已加入本机战况。请在游戏中确认使用次数和补给。',
        'Added to local status. Verify charges and rearming in game.',
      ),
      _ => t('两个目录已就绪，等待战况刷新。', 'Both catalogs ready. Waiting for war status.'),
    };
  }

  static const categories = {
    'all': ('全部战备', 'All'),
    'buzzard': ('秃鹫', 'Buzzard'),
    'eagle': ('飞鹰', 'Eagle'),
    'orbital': ('轨道', 'Orbital'),
    'support': ('支援', 'Support'),
    'backpack': ('背包', 'Backpacks'),
    'vehicle': ('载具', 'Vehicles'),
    'defense': ('防御', 'Defense'),
    'mission': ('任务', 'Mission'),
    'special': ('特殊', 'Special'),
    'manual': ('物品 ID', 'Item IDs'),
  };
  String groupName(String id) {
    final g = categories[id] ?? categories['special']!;
    return t(g.$1, g.$2);
  }

  void resetScroll() {
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  Set<int> get planned {
    final plan = widget.targets
        .where((p) => p['planet'] == planet && p['enabled'] != false)
        .firstOrNull;
    return _readIds(plan?['effects']);
  }

  List<Json> get allOptions {
    final known = {for (final row in options) row['itemId']};
    final manual = {
      ...liveItems.keys.where((k) => !known.contains(k)),
      for (final key in selected)
        if (key >= _manualItemBase) key - _manualItemBase,
    };
    return [
      ...options,
      for (final n in manual)
        {
          'stratagemTypeId': _manualItemBase + n,
          'itemId': n,
          'mixId': liveItems[n],
          'category': 'manual',
          'zh': '物品 #$n',
          'name': 'Item #$n',
          'pending': !liveItems.containsKey(n),
        },
    ];
  }

  void info(String msg, {bool bad = false}) {
    setState(() {
      feedback = msg;
      feedbackError = bad;
    });
  }

  bool change(
    Iterable<int> keys, {
    bool remove = false,
    bool fromInput = false,
  }) {
    final next = {...selected};
    if (remove) {
      next.removeAll(keys);
    } else {
      next.addAll(keys);
    }
    final used = _occupied(planned, next);
    if (used > 32 && !remove) {
      info(
        t(
          '合并后共 $used 项，超过 32 项。本次未添加。',
          'This would use $used of 32 slots. Nothing added.',
        ),
        bad: true,
      );
      return false;
    }
    final added = next.length - selected.length;
    setState(() {
      selected
        ..clear()
        ..addAll(next);
      feedbackError = false;
      feedback = null;
      if (fromInput) {
        search.clear();
        category = 'all';
        onlySelected = true;
        resetScroll();
        feedback = added == 0
            ? t('输入的战备均已选中。', 'Already selected.')
            : t('已加入 $added 项，重复编号已跳过。', 'Added $added. Duplicates skipped.');
      }
    });
    return true;
  }

  int? resolve(int n, String kind) {
    for (final row in options) {
      final key = row['stratagemTypeId'] as int;
      if (kind == 'auto' && key == n) return key;
      if (kind != 'effect' &&
          (row['itemId'] == n ||
              row['mixId'] == n ||
              row['licenseMixId'] == n ||
              (row['aliases'] as List? ?? []).contains(n))) {
        return key;
      }
      if (kind != 'item' &&
          (row['extendedId'] == n ||
              (row['effectIds'] as List? ?? []).contains(n))) {
        return key;
      }
    }
    if (kind == 'effect') return null;
    if (liveItems.containsKey(n)) return _manualItemBase + n;
    for (final entry in liveItems.entries) {
      if (entry.value == n) {
        final match = options
            .where((r) => r['itemId'] == entry.key)
            .firstOrNull;
        return match?['stratagemTypeId'] as int? ?? _manualItemBase + entry.key;
      }
    }
    if (kind == 'item') return _manualItemBase + n;
    return null;
  }

  ({Set<int> ids, String? error}) parse(String raw, String kind) {
    final ids = <int>{};
    for (final part in raw.split(RegExp(r'[\s,，、;；]+'))) {
      if (part.isEmpty) continue;
      final s = part.replaceFirst(RegExp(r'^[#＃]'), '');
      final n = RegExp(r'^(?:[0-9]+|0[xX][0-9a-fA-F]+)$').hasMatch(s)
          ? int.tryParse(s)
          : null;
      if (n == null || n < 1 || n > 0xffffffff) {
        return (
          ids: <int>{},
          error: t(
            '请输入 1 至 4294967295 的十进制或十六进制编号。',
            'Enter a decimal or hex ID between 1 and 4294967295.',
          ),
        );
      }
      final id = resolve(n, kind);
      if (id == null) {
        return (
          ids: <int>{},
          error: t(
            '未匹配 #$n。未收录的物品请选「物品 ID」预存。',
            'No match for #$n. Select Item ID to save an unlisted item.',
          ),
        );
      }
      ids.add(id);
    }
    if (ids.isEmpty) {
      return (ids: ids, error: t('请输入战备 ID。', 'Enter a stratagem ID.'));
    }
    final slots = _occupied(planned, {...selected, ...ids});
    if (slots > 32) {
      return (
        ids: <int>{},
        error: t('合计 $slots / 32，未添加。', 'Needs $slots / 32. Nothing added.'),
      );
    }
    return (ids: ids, error: null);
  }

  void quickAdd() {
    final result = parse(search.text, 'auto');
    if (result.error != null) {
      info(result.error!, bad: true);
      return;
    }
    change(result.ids, fromInput: true);
  }

  Future<void> inputIds() async {
    String kind = 'auto',
        raw = RegExp(r'^[#＃0-9]').hasMatch(search.text.trim())
            ? search.text.trim()
            : '';
    final all = {for (final r in allOptions) r['stratagemTypeId']: r};

    final values = await showDialog<Set<int>>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) {
          final result = parse(raw, kind);
          final pending = result.ids
              .where(
                (n) =>
                    n >= _manualItemBase &&
                    !liveItems.containsKey(n - _manualItemBase),
              )
              .length;
          return AlertDialog(
            scrollable: true,
            title: Text(t('按战备 ID 添加', 'Add stratagem IDs')),
            content: SizedBox(
              width: 520,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SegmentedButton<String>(
                    showSelectedIcon: false,
                    selected: {kind},
                    onSelectionChanged: (s) => refresh(() => kind = s.first),
                    segments: [
                      ButtonSegment(
                        value: 'auto',
                        label: Text(t('自动识别', 'Auto')),
                      ),
                      ButtonSegment(
                        value: 'item',
                        label: Text(t('物品 ID', 'Item ID')),
                      ),
                      ButtonSegment(
                        value: 'effect',
                        label: Text(t('配发 ID', 'Grant ID')),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    kind == 'item'
                        ? t(
                            '可预存未收录物品。游戏目录确认该物品属于战备后才会应用。',
                            'Unlisted item IDs are saved and wait for a match in the game catalog.',
                          )
                        : kind == 'effect'
                        ? t(
                            '支持扩展编号 9001–9100 和有明确对应关系的官方临时配发编号。',
                            'Use #9001–9100 or a mapped official grant ID.',
                          )
                        : t(
                            '支持战备编号、物品 ID、混合 ID 和配发编号。多个编号用空格、逗号或换行分隔。',
                            'Types, item IDs, mix IDs and grant IDs. Separate using spaces, commas or newlines.',
                          ),
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    key: const ValueKey('trial-ids'),
                    initialValue: raw,
                    autofocus: true,
                    minLines: 2,
                    maxLines: 4,
                    decoration: InputDecoration(
                      labelText: t('战备 ID', 'Stratagem IDs'),
                      hintText: '20, #46, 167, 0xC39ACF8C',
                      errorText: raw.trim().isEmpty ? null : result.error,
                      errorMaxLines: 3,
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (s) => refresh(() => raw = s),
                  ),
                  if (result.error == null) ...[
                    const SizedBox(height: 12),
                    Text(
                      t(
                        '识别 ${result.ids.length} 项 · 新增 ${result.ids.difference(selected).length} 项',
                        '${result.ids.length} matched · ${result.ids.difference(selected).length} new',
                      ),
                    ),
                    if (pending > 0)
                      Text(
                        t(
                          '$pending 项等待目录匹配',
                          '$pending awaiting the game catalog',
                        ),
                      ),
                    const SizedBox(height: 6),
                    for (final id in result.ids.take(6))
                      Text(
                        all[id] == null
                            ? '#${id - _manualItemBase}'
                            : all[id]![widget.en ? 'name' : 'zh'] as String,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text(t('取消', 'Cancel')),
              ),
              FilledButton(
                key: const ValueKey('trial-add-confirm'),
                onPressed: result.error == null
                    ? () => Navigator.pop(context, result.ids)
                    : null,
                child: Text(t('加入已选', 'Add to selection')),
              ),
            ],
          );
        },
      ),
    );
    if (!mounted) return;
    if (values != null) change(values, fromInput: true);
  }

  Widget choice(Json item) {
    final id = item['stratagemTypeId'] as int;
    final checked = selected.contains(id);
    final colors = Theme.of(context).colorScheme;
    final manual = id >= _manualItemBase;
    final use = item['uses'] as int?;
    final extra = _trialCompanion[id] ?? 0;
    final title = item[widget.en ? 'name' : 'zh'] as String;
    final details = [
      if (!manual) '#$id',
      if (manual) ...[
        if (item['pending'] == true)
          t('等待目录匹配', 'Pending catalog')
        else
          t('游戏目录', 'Live catalog'),
      ] else
        groupName(item['category'] ?? 'buzzard'),
      if (use != null && use > 0) t('$use 次', '$use uses'),
      if (extra > 0) t('补给 #$extra', 'Rearm #$extra'),
      if (item['experimental'] == true && extra == 0) t('实验', 'Trial'),
    ];
    return Material(
      color: checked ? colors.secondaryContainer : colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(15),
      child: Tooltip(
        message: [
          title,
          if (item['itemId'] != null) 'Item ID  ${item["itemId"]}',
          if (item['licenseMixId'] != null)
            '${t("许可", "Permit")}  ${item["licenseMixId"]}',
          if (item['mixId'] != null) 'Mix ID  ${item["mixId"]}',
          if (item['extendedId'] != null)
            '${t("扩展配发", "Extended")}  #${item["extendedId"]}',
          if ((item['effectIds'] as List? ?? []).isNotEmpty)
            '${t("官方配发", "Official")}  ${(item['effectIds'] as List).join(", ")}',
        ].join('\n'),
        child: CheckboxListTile(
          key: ValueKey('buzzard-$id'),
          value: checked,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(15),
          ),
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: const EdgeInsets.symmetric(horizontal: 10),
          title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            details.join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          onChanged: busy
              ? null
              : (value) => change([id], remove: value != true),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final ready =
        planet != null && selected.isNotEmpty && (!enabled || changed);
    final target = widget.planets.value
        .where((r) => r['id'] == planet)
        .firstOrNull;
    final source = allOptions;
    final term = search.text.trim().toLowerCase().replaceFirst(
      RegExp(r'^[#＃]'),
      '',
    );
    final single = int.tryParse(term);
    final chosenId = single == null ? null : resolve(single, 'auto');
    final filtered = source.where((x) {
      final id = x['stratagemTypeId'] as int;
      if (onlySelected && !selected.contains(id)) return false;
      if (category != 'all' && (x['category'] ?? 'buzzard') != category) {
        return false;
      }
      if (term.isEmpty) return true;
      if (chosenId != null) return id == chosenId;
      return [
        x['zh'],
        x['name'],
        x['rawName'],
        x['names'],
        x['itemId'],
        x['mixId'],
        x['licenseMixId'],
        x['extendedId'],
        x['effectIds'],
        id,
        groupName(x['category'] ?? 'buzzard'),
      ].join(' ').toLowerCase().contains(term);
    }).toList();
    final slots = _occupied(planned, selected);
    final companion = _withRearm(selected).difference(selected);
    final others = _trialRows(
      saved,
    ).where((r) => r['enabled'] == true && r['planet'] != planet).toList();
    final short = MediaQuery.sizeOf(context).height < 745;
    final visibleIds = filtered.map((e) => e['stratagemTypeId'] as int).toSet();
    final msg = failed
        ? t(
            '保存失败，原设置保留。请检查容量和编号。',
            'Save failed. Check slots and IDs. Previous settings retained.',
          )
        : feedback ?? status();
    if (saved == null) {
      return Center(
        child: busy
            ? const CircularProgressIndicator()
            : TextButton(
                onPressed: load,
                child: Text(t('读取失败，点击重试', 'Could not load. Retry')),
              ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!short) ...[
          widget.heading(
            t('自定义战备试验', 'Custom stratagem trial'),
            t(
              '只对自己有效。各星球独立保存，不给队友配发，也不会永久解锁。保存后请重进游戏刷新目录。',
              'For you only. Each planet saves independently. Restart the game to refresh. No teammate grants or permanent unlocks.',
            ),
            [],
          ),
          const SizedBox(height: 14),
        ],
        widget.surface(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Flexible(
                    child: OutlinedButton.icon(
                      key: const ValueKey('trial-planet'),
                      onPressed: busy ? null : choosePlanet,
                      icon: const Icon(Icons.public, size: 18),
                      label: Text(
                        planet == null
                            ? t('选择星球', 'Choose planet')
                            : target == null
                            ? '#$planet'
                            : '${recordName(target, widget.en)} · #$planet',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('registration-trial'),
                    tooltip: t('战备对照与自选', 'Stratagem index'),
                    icon: const Icon(Icons.account_tree_outlined),
                    onPressed: busy
                        ? null
                        : () async {
                            final result = await showRegistrations(
                              context,
                              widget.core,
                              widget.en,
                              widget.effects,
                              trial: true,
                              selected: selected,
                            );
                            if (!mounted || result == null) return;
                            change(
                              (result['ids'] as List).cast<int>(),
                              fromInput: true,
                            );
                          },
                  ),
                  FilledButton.icon(
                    key: const ValueKey('trial-apply'),
                    onPressed: busy || !ready || slots > 32
                        ? null
                        : () => save(true),
                    icon: const Icon(Icons.science_outlined, size: 18),
                    label: Text(
                      enabled
                          ? t('保存更改', 'Save changes')
                          : t('启用试验', 'Enable trial'),
                    ),
                  ),
                  if (enabled)
                    TextButton(
                      key: const ValueKey('trial-disable'),
                      onPressed: busy ? null : () => save(false),
                      child: Text(t('关闭本星球试验', 'Disable here')),
                    ),
                  const Spacer(),
                  Text(
                    t('占用 $slots / 32', 'Slots $slots / 32'),
                    style: TextStyle(
                      color: slots > 32 ? c.error : c.primary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 7),
              Text(
                [if (short) t('只对自己有效', 'Local only'), msg].join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: failed || feedbackError ? c.error : c.onSurfaceVariant,
                ),
              ),
              if (others.isNotEmpty)
                SizedBox(
                  height: 40,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: others.length,
                    separatorBuilder: (_, i) => const SizedBox(width: 6),
                    itemBuilder: (_, i) {
                      final row = others[i];
                      return ActionChip(
                        key: ValueKey('trial-planet-${row["planet"]}'),
                        label: Text(
                          '#${row["planet"]} · ×${_trialSelection(row).length}',
                        ),
                        onPressed: busy
                            ? null
                            : () => setState(
                                () => selectPlanet(row['planet'] as int),
                              ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: widget.surface(
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const ValueKey('trial-search'),
                        controller: search,
                        onChanged: (_) => setState(() {
                          if (search.text.isNotEmpty) onlySelected = false;
                          feedback = null;
                          resetScroll();
                        }),
                        onSubmitted: (_) => quickAdd(),
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.search_rounded),
                          isDense: true,
                          border: const OutlineInputBorder(),
                          hintText: t(
                            '搜索战备名称或输入 ID，回车添加',
                            'Search names or enter IDs to add',
                          ),
                          suffixIcon: search.text.isEmpty
                              ? null
                              : IconButton(
                                  icon: const Icon(Icons.close),
                                  onPressed: () => setState(() {
                                    search.clear();
                                    resetScroll();
                                    feedback = null;
                                  }),
                                ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    FilledButton.tonalIcon(
                      key: const ValueKey('trial-manual'),
                      onPressed: busy ? null : inputIds,
                      icon: const Icon(Icons.add, size: 18),
                      label: Text(t('按战备 ID 添加', 'Add by ID')),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        key: const ValueKey('trial-category'),
                        value: category,
                        items: [
                          for (final g in categories.keys)
                            DropdownMenuItem(
                              value: g,
                              child: Text(groupName(g)),
                            ),
                        ],
                        onChanged: (v) => setState(() {
                          category = v ?? 'all';
                          onlySelected = false;
                          feedback = null;
                          resetScroll();
                        }),
                      ),
                    ),
                    const SizedBox(width: 10),
                    FilterChip(
                      label: Text(t('仅已选', 'Selected')),
                      selected: onlySelected,
                      onSelected: (v) => setState(() {
                        onlySelected = v;
                        resetScroll();
                      }),
                    ),
                    const Spacer(),
                    Text(
                      t(
                        '已选 ${selected.length} / ${source.length}',
                        '${selected.length} / ${source.length} selected',
                      ),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    TextButton(
                      onPressed: busy || visibleIds.isEmpty
                          ? null
                          : () => change(visibleIds),
                      child: Text(t('全选', 'Select all')),
                    ),
                    TextButton(
                      onPressed: busy || selected.isEmpty
                          ? null
                          : () => setState(() {
                              selected.clear();
                              feedback = null;
                              onlySelected = false;
                            }),
                      child: Text(t('清空', 'Clear')),
                    ),
                  ],
                ),
                Text(
                  companion.isEmpty
                      ? t(
                          '秃鹫使用游戏自带的重新装填，飞鹰共用 #54。悬停查看编号。',
                          'The game handles Buzzard rearm. Eagles share #54. Hover for IDs.',
                        )
                      : t(
                          '已自动添加「飞鹰重新武装」#54，占 1 个效果位。',
                          'Eagle Rearm #54 added automatically. It uses one slot.',
                        ),
                  style: Theme.of(context).textTheme.bodySmall,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: filtered.isEmpty
                      ? Center(
                          child: TextButton(
                            onPressed: () => setState(() {
                              onlySelected = false;
                              search.clear();
                              category = 'all';
                              feedback = null;
                            }),
                            child: Text(
                              t(
                                '没有匹配项，查看全部战备',
                                'No matches. Show all stratagems',
                              ),
                            ),
                          ),
                        )
                      : LayoutBuilder(
                          builder: (context, bounds) => Scrollbar(
                            controller: scroll,
                            thumbVisibility: true,
                            child: GridView.builder(
                              key: const ValueKey('trial-grid'),
                              controller: scroll,
                              padding: const EdgeInsets.only(
                                right: 12,
                                bottom: 8,
                              ),
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: bounds.maxWidth >= 620
                                        ? 2
                                        : 1,
                                    mainAxisExtent: 79,
                                    mainAxisSpacing: 7,
                                    crossAxisSpacing: 9,
                                  ),
                              itemCount: filtered.length,
                              itemBuilder: (_, i) => choice(filtered[i]),
                            ),
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
