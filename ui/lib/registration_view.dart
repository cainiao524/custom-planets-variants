part of 'main.dart';

Future<Json?> showRegistrations(
  BuildContext context,
  CpvApi core,
  bool en,
  List<Json> effects, {
  required bool trial,
  Set<int> selected = const {},
  Set<int> selectedLocal = const {},
}) => showDialog<Json>(
  context: context,
  builder: (_) => _Registrations(
    core: core,
    en: en,
    effects: effects,
    trial: trial,
    selected: selected,
    selectedLocal: selectedLocal,
  ),
);

class _Registrations extends StatefulWidget {
  const _Registrations({
    required this.core,
    required this.en,
    required this.effects,
    required this.trial,
    required this.selected,
    required this.selectedLocal,
  });
  final CpvApi core;
  final bool en, trial;
  final List<Json> effects;
  final Set<int> selected, selectedLocal;
  @override
  State<_Registrations> createState() => _RegistrationsState();
}

class _RegistrationsState extends State<_Registrations> {
  final search = TextEditingController();
  final scroll = ScrollController();
  List<Json> rows = [];
  Json data = {};
  Json? chosen;
  String filter = 'all';
  String? error, notice;
  final Set<int> staged = {};
  final Map<int, List<int>> generated = {};
  String t(String zh, String en) => widget.en ? en : zh;
  String name(Json row) => (widget.en ? row['name'] : row['zh']) ?? row['name'];
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    search.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> load() async {
    try {
      final raw = Json.from(await widget.core.call('registration_index'));
      final armory = Json.from(await widget.core.call('armory_catalog'));
      final list = buildRegistrationIndex(raw, armory, widget.effects);
      if (!mounted) return;
      setState(() {
        data = raw;
        rows = list;
        chosen =
            list.where((x) => x['stratagemTypeId'] == 156).firstOrNull ??
            list.first;
      });
    } catch (e) {
      if (mounted) {
        setState(
          () => error = t('无法读取战备对照表。', 'Cannot load the registration index.'),
        );
      }
    }
  }

  bool matches(Json r) =>
      registrationMatches(r, search.text) &&
      switch (filter) {
        'local' => r['localPermit'] != null,
        'hidden' => r['hidden'] == true,
        'links' => r['registered'] == true,
        'unknown' => r['stratagemTypeId'] == null,
        'active' => (r['effectIds'] as List).isNotEmpty,
        _ => true,
      };
  void refresh() {
    if (scroll.hasClients) scroll.jumpTo(0);
    setState(() {
      chosen = rows.where(matches).firstOrNull;
      notice = null;
    });
  }

  List<int> identifiers(Json r) {
    if (r['stratagemTypeId'] == null) return [];
    if (widget.trial) return [r['stratagemTypeId']];
    if (r['licenseMixId'] == null || r['childMixId'] == null) return [];
    return [r['licenseMixId'], r['childMixId']];
  }

  Future<void> export() async {
    try {
      final target = await getSaveLocation(
        suggestedName: 'CPV-stratagems.json',
        acceptedTypeGroups: const [
          XTypeGroup(label: 'JSON', extensions: ['json']),
        ],
      );
      if (target == null || !mounted) return;
      final doc = {
        'schema': 1,
        'catalogBuild': 27243501,
        'cpv': readReleaseVersion(),
        'publicUpdated': data['publicUpdated'],
        'gameUpdated': data['gameUpdated'],
        'sources': data['history']['sources'],
        'records': [
          for (final row in rows) Json.from(row)..remove('localPermit'),
        ],
      };
      await File(target.path).writeAsString(
        const JsonEncoder.withIndent('  ').convert(doc),
        flush: true,
      );
      if (mounted) {
        setState(
          () => notice = t(
            '已导出 ${rows.length} 条。',
            'Exported ${rows.length} records.',
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => notice = t(
            '导出失败，请检查目录。',
            'Export failed. Check the destination.',
          ),
        );
      }
    }
  }

  String showId(dynamic n) {
    if (n == null) return '—';
    final hex = BigInt.parse('$n').toRadixString(16).toUpperCase();
    return '$n  ·  0x${hex.padLeft(8, "0")}';
  }

  String src(String source) => switch (source) {
    'game' =>
      '${t('游戏实收', 'Game capture')}  ${_snapshotTime(data['gameUpdated'])}',
    'public' =>
      '${t('官方公开', 'Public')}  ${_snapshotTime(data['publicUpdated'])}',
    _ => source,
  };
  Widget field(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: widget.en ? 132 : 100,
          child: Text(label, style: Theme.of(context).textTheme.bodySmall),
        ),
        Expanded(child: Text(value)),
      ],
    ),
  );
  Widget detail(Json r) {
    final c = Theme.of(context).colorScheme;
    final link = identifiers(r);
    final type = r['stratagemTypeId'] as int?;
    final local = widget.trial ? null : r['localPermit'] as List<int>?;
    final done = local != null
        ? widget.selectedLocal.contains(type)
        : link.isNotEmpty && link.every(widget.selected.contains);
    final queued = local != null
        ? generated.containsKey(type)
        : link.isNotEmpty && link.every(staged.contains);
    final eligible = r['loadoutReference'];
    final label = widget.trial
        ? t('加入试验草稿', 'Stage for trial')
        : local != null
        ? t('生成自选许可', 'Generate local permit')
        : t('加入配装草稿', 'Stage for armory');
    return SingleChildScrollView(
      key: ValueKey(r['itemId']),
      child: SelectionArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(name(r), style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 4),
            Text(
              widget.en ? r['zh'] : r['name'],
              style: TextStyle(color: c.onSurfaceVariant),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 6,
              children: [
                FilledButton.tonalIcon(
                  key: ValueKey('permit-stage-${type ?? 0}'),
                  onPressed: (local == null && link.isEmpty) || done
                      ? null
                      : () {
                          setState(() {
                            if (local != null) {
                              if (queued) {
                                generated.remove(type);
                              } else {
                                generated[local.first] = local;
                              }
                            } else if (queued) {
                              staged.removeAll(link);
                            } else {
                              staged.addAll(link);
                            }
                          });
                        },
                  icon: Icon(
                    done || queued
                        ? Icons.check
                        : local != null
                        ? Icons.key_outlined
                        : Icons.add,
                    size: 17,
                  ),
                  label: Text(
                    done
                        ? t('已选', 'Selected')
                        : queued
                        ? t('撤回本项', 'Unstage')
                        : label,
                  ),
                ),
                if (type != null) Chip(label: Text('Type #$type')),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              widget.trial
                  ? t(
                      '按战备类型选择，之后在试验页指定星球并保存。',
                      'Choose a planet and save on the trial page.',
                    )
                  : local != null
                  ? t(
                      '本地实验许可仅供配装测试。确认加入草稿后，在军械库保存。不会同步到 GitHub，游戏四格能否选用待验证。',
                      'Local test only. Stage and save in Armory. Never synced to GitHub. In-game selection is unverified.',
                    )
                  : type == null
                  ? t(
                      '缺少已确认的战备类型或物品编号，无法生成许可。',
                      'No verified type or item ID to bind.',
                    )
                  : t(
                      '只把已关联的许可和子项加入本机草稿。需在军械库确认保存，实际出卡待验证。',
                      'Stages a linked permit and its child. Save separately in Armory. Card visibility is unverified.',
                    ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const Divider(height: 24),
            if (local != null && (queued || done)) ...[
              field(t('本地许可', 'Local permit'), showId(local[2])),
              field(t('本地子项', 'Local child'), showId(local[3])),
              const Divider(height: 18),
            ],
            field(
              local == null
                  ? t('许可 MixID', 'Permit MixID')
                  : t('官方许可', 'Official permit'),
              showId(r['licenseMixId']),
            ),
            field(t('稳定 ItemID', 'Stable ItemID'), showId(r['itemId'])),
            field(
              local == null
                  ? t('子项 MixID', 'Child MixID')
                  : t('官方子项', 'Official child'),
              showId(r['childMixId']),
            ),
            if (r['trialMixId'] != r['childMixId'])
              field(t('试验 MixID', 'Trial MixID'), showId(r['trialMixId'])),
            field(
              t('官方词条', 'Official effects'),
              _idsText(r['effectIds']).isEmpty ? '—' : _idsText(r['effectIds']),
            ),
            if ((r['historicalEffects'] as List).isNotEmpty)
              field(
                t('历史词条', 'Past effects'),
                _idsText(r['historicalEffects']),
              ),
            if (r['extendedId'] != null)
              field(t('本机扩展', 'Local grant'), '#${r["extendedId"]}'),
            if ((r['extraStratagemId'] ?? 0) > 0)
              field(t('附属战备', 'Companion'), '#${r["extraStratagemId"]}'),
            if (r['rawName'] != null)
              field(t('内部名', 'Internal name'), r['rawName']),
            for (final loc in r['locIds']) field('LocID', showId(loc)),
            for (final hash in r['entities'])
              field(t('实体键', 'Entity key'), showId(hash)),
            const Divider(height: 24),
            Text(
              t('登记历史', 'Registration history'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(
              t(
                '父许可 → 子项 MixID · 按 ItemID 精确核对',
                'Permit → child MixID · exact ItemID only',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            for (final e in (r['links'] as Map).entries)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                  '${src(e.key)}   ${e.value.isEmpty ? "—" : e.value.map((p) => "${p[2]} → ${p[1]}").join(", ")}',
                ),
              ),
            const Divider(height: 24),
            field(
              t('原生目录', 'Registration'),
              r['ambiguous'] == true
                  ? t('多重关联', 'Ambiguous')
                  : r['registered'] == true
                  ? t('有父子记录', 'Linked')
                  : t('未确认', 'Unconfirmed'),
            ),
            if (eligible != null)
              field(
                t('历史可选标记', 'Old loadout flag'),
                '${r["referenceBuild"]} · $eligible',
              ),
            if (r['archivedCard'] != null)
              field(
                t('第三方出卡', 'Third-party card'),
                '26926980 · ${r["archivedCard"] == true ? t("显示", "Shown") : t("未显示", "Not shown")}',
              ),
            if (type == null && r['hidden'] == true)
              Text(
                t(
                  '撕裂者只有文本线索，尚无独立类型与实体证据。',
                  'Shredder has text references only. No confirmed type or entity.',
                ),
              ),
            if (type == 155)
              Text(
                t(
                  '随秃鹫重新武装。单独勾选会占用额外名额。',
                  'Buzzard includes Rearm. Selecting it separately uses a slot.',
                ),
              ),
            field(
              t('CPV 局内验收', 'Game verification'),
              t(
                '军械库、四格、落地呼叫、临时配发与客机同步均待验证。',
                'Armory, slots, calls, temporary grants and guest sync unverified.',
              ),
            ),
            field(t('战备表版本', 'Trial table'), '27243501'),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final found = rows.where(matches).toList();
    final c = Theme.of(context).colorScheme;
    final numSelected =
        generated.length +
        rows.where((r) {
          final ids = identifiers(r);
          return ids.isNotEmpty && ids.every(staged.contains);
        }).length;
    final remaining = found
        .map((r) => r['localPermit'])
        .whereType<List<int>>()
        .where(
          (p) =>
              !widget.selectedLocal.contains(p[0]) &&
              !generated.containsKey(p[0]),
        )
        .toList();
    final narrow = MediaQuery.sizeOf(context).width < 850;
    final results = ListView.builder(
      controller: scroll,
      itemCount: found.length,
      itemBuilder: (_, i) {
        final r = found[i];
        final type = r['stratagemTypeId'];
        final ids = identifiers(r);
        return ListTile(
          dense: true,
          selected: identical(chosen, r),
          selectedTileColor: c.secondaryContainer,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          title: Text(name(r), maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            [
              if (type != null) '#$type',
              if (r['licenseMixId'] != null)
                '${r["licenseMixId"]}'
              else if (!widget.trial && r['localPermit'] != null)
                widget.selectedLocal.contains(type)
                    ? t('本地已选', 'Local permit')
                    : generated.containsKey(type)
                    ? t('已生成', 'Generated')
                    : t('可生成许可', 'Local option')
              else
                t('未确认许可', 'No permit'),
            ].join(' · '),
          ),
          trailing:
              generated.containsKey(type) ||
                  (ids.isNotEmpty && ids.every(staged.contains))
              ? const Icon(Icons.check_circle, size: 18)
              : null,
          onTap: () => setState(() => chosen = r),
        );
      },
    );
    return AlertDialog(
      title: Text(
        widget.trial
            ? t('战备对照 · 星球试验', 'ID index · Trial')
            : t('战备对照 · 配装自选', 'ID index · Armory'),
      ),
      content: SizedBox(
        width: 920,
        height: 610,
        child: error != null
            ? Center(child: Text(error!))
            : rows.isEmpty
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: search,
                          onChanged: (_) => refresh(),
                          decoration: InputDecoration(
                            prefixIcon: const Icon(Icons.search),
                            hintText: t(
                              '名称、许可、本体、词条或 0x 编号',
                              'Name, permit, item, effect or hex ID',
                            ),
                            suffixIcon: IconButton(
                              onPressed: () {
                                search.clear();
                                refresh();
                              },
                              icon: const Icon(Icons.clear),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      DropdownButton<String>(
                        value: filter,
                        items: [
                          for (final entry in {
                            'all': t('全部', 'All'),
                            if (!widget.trial &&
                                rows.any((r) => r['localPermit'] != null))
                              'local': t('可生成许可', 'Local options'),
                            'hidden': t('隐藏战备', 'Hidden'),
                            'links': t('已关联', 'Linked'),
                            'active': t('官方配发', 'Grants'),
                            'unknown': t('未绑定', 'Unbound'),
                          }.entries)
                            DropdownMenuItem(
                              value: entry.key,
                              child: Text(entry.value),
                            ),
                        ],
                        onChanged: (v) {
                          filter = v ?? 'all';
                          refresh();
                        },
                      ),
                      const SizedBox(width: 12),
                      Text('${found.length}/${rows.length}'),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (filter == 'local' && !widget.trial)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            t(
                              '仅生成筛选结果中的未选项，确认后再保存。',
                              'Only unselected matches. Review before saving.',
                            ),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                        TextButton.icon(
                          key: const ValueKey('local-generate-matches'),
                          onPressed: remaining.isEmpty
                              ? null
                              : () => setState(() {
                                  for (final row in remaining) {
                                    generated[row.first] = row;
                                  }
                                }),
                          icon: const Icon(Icons.playlist_add),
                          label: Text(
                            t(
                              '批量生成 (${remaining.length})',
                              'Generate (${remaining.length})',
                            ),
                          ),
                        ),
                      ],
                    ),
                  if (notice != null) Text(notice!),
                  Expanded(
                    child: found.isEmpty
                        ? Center(child: Text(t('无匹配记录', 'No matches')))
                        : narrow
                        ? Column(
                            children: [
                              SizedBox(height: 110, child: results),
                              const Divider(),
                              Expanded(child: detail(chosen!)),
                            ],
                          )
                        : Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(flex: 4, child: results),
                              const VerticalDivider(width: 30),
                              Expanded(flex: 6, child: detail(chosen!)),
                            ],
                          ),
                  ),
                ],
              ),
      ),
      actions: [
        TextButton.icon(
          onPressed: rows.isEmpty ? null : export,
          icon: const Icon(Icons.download_outlined),
          label: Text(t('导出对照表', 'Export table')),
        ),
        TextButton(
          onPressed: () {
            filter = 'all';
            search.clear();
            staged.clear();
            generated.clear();
            refresh();
          },
          child: Text(t('恢复默认', 'Reset')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('取消', 'Cancel')),
        ),
        FilledButton(
          onPressed: staged.isEmpty && generated.isEmpty
              ? null
              : () => Navigator.pop(context, {
                  'ids': staged.toList(),
                  if (generated.isNotEmpty)
                    'localPermits': generated.values.toList(),
                }),
          child: Text(t('加入草稿 ($numSelected)', 'Stage ($numSelected)')),
        ),
      ],
    );
  }
}
