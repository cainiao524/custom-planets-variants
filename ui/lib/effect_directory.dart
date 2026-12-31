part of 'main.dart';

// The planet editor and the effect directory share the same quick filters.
const _surgePreset = 4;
List<String> _effectShortcuts(bool english) => english
    ? const [
        'Terminids',
        'Automatons',
        'Illuminate',
        'General',
        'All faction surges',
        'Global effects',
        'Temporary stratagems',
      ]
    : const ['终结族变种', '机器人变种', '光能者变种', '通用变种', '全种族激增', '全局效果', '临时战备'];

bool _matchesEffectPreset(Json row, int? preset) => switch (preset) {
  null => true,
  _surgePreset =>
    row['effectType'] == 72 ||
        (row['effectType'] == 71 &&
            row['identityChanged'] != true &&
            variantGroups.any(
              (g) => g.$2 == _surgePreset && g.$3.contains(row['id']),
            )),
  5 => row['effectType'] == 94,
  6 => row['effectType'] == 32,
  _ => variantGroups.any((g) => g.$2 == preset && g.$3.contains(row['id'])),
};

const _surgeFactions = {
  2: ['终结族', 'Terminids'],
  3: ['机器人', 'Automatons'],
  4: ['光能者', 'Illuminate'],
  0: ['未分类', 'Unclassified'],
};

// Type 72 targets an enemy family. Use the live target when it is available
// so a reused effect ID cannot inherit the previous family's faction.
int _surgeFaction(Json row) {
  if (row['effectType'] == 71) return 3;
  final pair = row['identityValues'] ?? row['values'];
  return switch (pair) {
    [
      769209189 ||
          2842755544 ||
          1299714559 ||
          514244534 ||
          2387277009 ||
          3330362068 ||
          3478611010,
      _,
    ] =>
      2,
    [1054068826 || 1925535306 || 819295132 || 2176809320, _] => 3,
    [921769811, _] => 4,
    _ => 0,
  };
}

num? _spawnAdjustment(Json row) {
  if (row['effectType'] != 72) return null;
  return switch (row['identityValues'] ?? row['values']) {
    [_, final num value] => value,
    _ => null,
  };
}

List<Json> _surgeRows(List<Json> matches) {
  // Keep each marker next to its numeric counterpart in catalog order.
  final surges = <Json>[], other = <Json>[];
  for (final row in matches) {
    if (row['effectType'] == 71 || (_spawnAdjustment(row) ?? 0) > 0) {
      surges.add(row);
    } else {
      other.add(row);
    }
  }
  return surges..addAll(other);
}

String _surgeLabel(Json row, bool en) {
  final faction = _surgeFactions[_surgeFaction(row)]![en ? 1 : 0];
  if (row['effectType'] == 71) {
    return en ? '$faction · Map marker' : '$faction · 激增标记';
  }
  final value = _spawnAdjustment(row);
  if (value != null) {
    if (value > 0) {
      return en ? '$faction · Increase +$value' : '$faction · 增加 +$value';
    }
    if (value < 0) {
      return en ? '$faction · Decrease $value' : '$faction · 减少 $value';
    }
    return en ? '$faction · Zero value' : '$faction · 零值';
  }
  return en ? '$faction · Spawn adjustment' : '$faction · 生成调整';
}

String _effectKeywords(Json row) {
  final variant = variantKeywords[row['id']] ?? '';
  if (!_matchesEffectPreset(row, _surgePreset)) return variant.toLowerCase();
  final other = switch (_surgeFaction(row)) {
    2 => '虫族 蟲族 終結族',
    3 => '機器人',
    4 => '光能族',
    _ => '',
  };
  return '$variant $other 激增 增兵 surge rampage ${_surgeLabel(row, false)} ${_surgeLabel(row, true)}'
      .toLowerCase();
}

class EffectDirectory extends StatefulWidget {
  const EffectDirectory({
    super.key,
    required this.effects,
    required this.english,
    required this.refreshing,
    required this.onRefresh,
    required this.surface,
  });
  final List<Json> effects;
  final bool english, refreshing;
  final VoidCallback onRefresh;
  final Widget Function(Widget) surface;
  @override
  State<EffectDirectory> createState() => _EffectDirectoryState();
}

class _EffectDirectoryState extends State<EffectDirectory> {
  final search = TextEditingController();
  final scroll = ScrollController();
  final focus = FocusNode();
  String? category;
  int? preset, selected;
  bool experimental = false;
  String t(String zh, String en) => widget.english ? en : zh;
  late List<(Json, String)> index;
  late Map<String, int> counts;
  String categoryName(String key) =>
      groups[key]?[widget.english ? 1 : 0] ?? key;
  List<String> get shortcuts => _effectShortcuts(widget.english);
  @override
  void initState() {
    super.initState();
    reindex();
  }

  @override
  void didUpdateWidget(EffectDirectory old) {
    super.didUpdateWidget(old);
    if (old.effects != widget.effects) reindex();
  }

  void reindex() {
    counts = {};
    index = widget.effects.map((row) {
      final key = row['groupKey'] as String? ?? 'unknown';
      counts.update(key, (n) => n + 1, ifAbsent: () => 1);
      final words = [
        row['id'],
        row['name'],
        row['englishName'],
        row['native'],
        row['nameHash'],
        row['mixId'],
        row['itemId'],
        row['licenseMixId'],
        if (row['effectType'] != null)
          'type ${row['effectType']} 类型 ${row['effectType']}',
        row['aliases'],
        row['reference_note'],
        if (row['onlineText'] == true) ...[
          row['description'],
          row['englishDescription'],
        ],
        _effectKeywords(row),
      ].whereType<Object>().join(' ').toLowerCase();
      return (row, words);
    }).toList();
    if (!counts.containsKey(category)) category = null;
  }

  @override
  void dispose() {
    search.dispose();
    scroll.dispose();
    focus.dispose();
    super.dispose();
  }

  void change(VoidCallback update) {
    setState(() {
      update();
      selected = null;
    });
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  void reset() => change(() {
    category = null;
    preset = null;
    experimental = false;
    search.clear();
  });
  bool accepts(Json row) {
    if (experimental && row['experimental'] != true) return false;
    if (category != null && (row['groupKey'] ?? 'unknown') != category) {
      return false;
    }
    return _matchesEffectPreset(row, preset);
  }

  Widget parameters(Json row) {
    final kind = row['effectType'];
    final evidence = row[widget.english ? 'evidenceEn' : 'evidence'];
    final fields = <String, Object?>{
      t('效果类型', 'Effect type'): kind,
      t('参数类型', 'Value types'): row['valueTypes'] ?? row['identityTypes'],
      t('原始数值', 'Raw values'): row['values'] ?? row['identityValues'],
      if (row['native'] != null)
        (kind == 71 ? t('内部名', 'Internal name') : t('原始标题', 'Source title')):
            row['native'],
      t('战备类型', 'Stratagem type'): row['stratagemTypeId'],
      'MixID': row['mixId'],
      'ItemID': row['itemId'],
      t('许可 MixID', 'License MixID'): row['licenseMixId'],
      t('名称哈希', 'Name hash'): row['nameHash'],
      t('短说明哈希', 'Short text hash'): row['descriptionGamePlayShortHash'],
      t('长说明哈希', 'Long text hash'): row['descriptionGamePlayLongHash'],
      t('标志位', 'Flags'): row['flags'],
    }..removeWhere((_, value) => value == null);
    return ExpansionTile(
      key: ValueKey('effect-parameters-${row['id']}'),
      tilePadding: EdgeInsets.zero,
      childrenPadding: const EdgeInsets.only(bottom: 12),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      expandedAlignment: Alignment.centerLeft,
      title: Text(
        t('原始参数与依据', 'Parameters and evidence'),
        style: Theme.of(context).textTheme.titleSmall,
      ),
      children: [
        SelectableText(
          fields.entries.map((e) => '${e.key}   ${e.value}').join('\n'),
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.6),
        ),
        if (evidence is String && evidence.isNotEmpty) ...[
          const SizedBox(height: 8),
          SelectableText(evidence),
        ],
        const SizedBox(height: 8),
        Text(
          t(
            '两组参数按位置对应。原始数值可能是资源编号，不能一律当作次数或百分比。',
            'Read the two lists in pairs. A raw value may identify a resource rather than a count or percentage.',
          ),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget details(Json row) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final en = widget.english;
    final key = row['groupKey'] as String? ?? 'unknown';
    final description =
        row['stratagemDetails']?[en ? 'en' : 'zh'] ??
        (en
            ? row['englishDescription']
            : row['description'] ?? row['reference_note']);
    final title = recordName(row, en);
    final alternate = recordName(row, !en);
    return ListView(
      key: ValueKey(row['id']),
      padding: const EdgeInsets.all(6),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                row['effectType'] == 32
                    ? '${categoryName(key)} · ${_GrantKind.of(row).label(en)}'
                    : categoryName(key),
                style: theme.textTheme.labelLarge?.copyWith(
                  color: colors.primary,
                ),
              ),
            ),
            Text('#${row['id']}', style: theme.textTheme.labelLarge),
            IconButton(
              tooltip: t('复制编号', 'Copy ID'),
              icon: const Icon(Icons.copy_rounded, size: 17),
              onPressed: () async {
                final messenger = ScaffoldMessenger.of(context);
                await Clipboard.setData(
                  ClipboardData(text: row['id'].toString()),
                );
                if (mounted) {
                  messenger.showSnackBar(
                    SnackBar(
                      content: Text(t('已复制编号', 'ID copied')),
                      duration: const Duration(seconds: 1),
                    ),
                  );
                }
              },
            ),
          ],
        ),
        SelectableText(
          title,
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        if (alternate != title) ...[
          const SizedBox(height: 6),
          SelectableText(
            alternate,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
        const Divider(height: 32),
        Text(t('效果说明', 'Description'), style: theme.textTheme.titleSmall),
        if (row['onlineText'] == true)
          Text(
            t(
              '名称与说明来自 CPV 在线词条库',
              'Name and description from the CPV repository',
            ),
            style: theme.textTheme.bodySmall,
          ),
        const SizedBox(height: 8),
        SelectableText(
          description is String && description.trim().isNotEmpty
              ? description
              : t('暂时没有详细说明。', 'No description available.'),
          style: theme.textTheme.bodyMedium?.copyWith(height: 1.6),
        ),
        if (row['effectType'] == 32 || row['experimental'] == true) ...[
          const SizedBox(height: 16),
          Container(
            decoration: BoxDecoration(
              color: colors.secondaryContainer.withValues(alpha: .65),
              borderRadius: BorderRadius.circular(14),
            ),
            padding: const EdgeInsets.all(14),
            child: Text(
              [
                if (row['effectType'] == 32)
                  t(
                    '临时战备的可用数量有限，超出时部分选项可能不会出现。',
                    'The game limits temporary stratagems. Extra selections may not appear.',
                  ),
                if (row['experimental'] == true)
                  t(
                    '实验性效果，实际表现仍待验证。',
                    'Experimental effect. Availability is unverified.',
                  ),
              ].join('\n'),
            ),
          ),
        ],
        if (row['valueTypes'] != null || row['identityTypes'] != null)
          parameters(row),
        if (groupHelp[key] case final help?) ...[
          const SizedBox(height: 22),
          Text(
            t('分类说明', 'About this category'),
            style: theme.textTheme.labelLarge,
          ),
          const SizedBox(height: 6),
          Text(
            help[en ? 1 : 0],
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
              height: 1.5,
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context), colors = theme.colorScheme;
    final query = search.text.trim().toLowerCase();
    final exact = query.startsWith('#')
        ? int.tryParse(query.substring(1))
        : null;
    final matches = [
      for (final (row, words) in index)
        if ((exact != null
                ? row['id'] == exact
                : (row['effectType'] == 32
                          ? _GrantKind.of(row).matchesSource(query)
                          : null) ??
                      words.contains(query)) &&
            accepts(row))
          row,
    ];
    final rows = preset == _surgePreset ? _surgeRows(matches) : matches;
    final current =
        rows.where((r) => r['id'] == selected).firstOrNull ?? rows.firstOrNull;
    final menu = PopupMenuButton<String>(
      tooltip: t('选择分类', 'Choose category'),
      initialValue: category ?? 'all',
      itemBuilder: (_) => [
        for (final key in [
          'all',
          ...groups.keys.where(counts.containsKey),
          ...counts.keys.where((k) => !groups.containsKey(k)),
        ])
          PopupMenuItem(
            value: key,
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    key == 'all'
                        ? t('全部分类', 'All categories')
                        : categoryName(key),
                  ),
                ),
                const SizedBox(width: 10),
                Text((key == 'all' ? index.length : counts[key]).toString()),
              ],
            ),
          ),
      ],
      onSelected: (key) => change(() {
        category = key == 'all' ? null : key;
        preset = null;
      }),
      child: _DirectoryFilter(
        label: category == null
            ? t('全部分类', 'All categories')
            : categoryName(category!),
        active: category != null,
      ),
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () {
          focus.requestFocus();
          search.selection = TextSelection(
            baseOffset: 0,
            extentOffset: search.text.length,
          );
        },
      },
      child: Focus(
        autofocus: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            widget.surface(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          t('效果目录', 'Effect library'),
                          style: theme.textTheme.titleLarge,
                        ),
                      ),
                      Text(
                        '${rows.length} / ${index.length}',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(width: 10),
                      IconButton(
                        tooltip: t('更新效果目录', 'Refresh effects'),
                        onPressed: widget.refreshing ? null : widget.onRefresh,
                        icon: widget.refreshing
                            ? const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.sync_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: search,
                    focusNode: focus,
                    onChanged: (_) => change(() {}),
                    decoration: InputDecoration(
                      isDense: true,
                      prefixIcon: const Icon(Icons.search_rounded),
                      hintText: t(
                        '搜索中英文名称、别名或 #编号',
                        'Search names, aliases or #ID',
                      ),
                      suffixIcon: search.text.isEmpty
                          ? const Center(
                              widthFactor: 1,
                              child: Text('Ctrl + F  '),
                            )
                          : IconButton(
                              tooltip: t('清空搜索', 'Clear search'),
                              onPressed: () => change(search.clear),
                              icon: const Icon(Icons.close_rounded),
                            ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      menu,
                      PopupMenuButton<int>(
                        tooltip: t('快捷筛选', 'Quick filters'),
                        initialValue: preset ?? -1,
                        itemBuilder: (_) => [
                          PopupMenuItem(value: -1, child: Text(t('不限', 'Any'))),
                          for (final (i, name) in shortcuts.indexed)
                            PopupMenuItem(value: i, child: Text(name)),
                        ],
                        onSelected: (i) => change(() {
                          preset = i < 0 ? null : i;
                          category = null;
                        }),
                        child: _DirectoryFilter(
                          label: preset == null
                              ? t('快捷筛选', 'Quick filters')
                              : shortcuts[preset!],
                          active: preset != null,
                        ),
                      ),
                      FilterChip(
                        label: Text(t('仅实验性', 'Experimental')),
                        selected: experimental,
                        onSelected: (v) => change(() => experimental = v),
                      ),
                      if (category != null ||
                          preset != null ||
                          experimental ||
                          query.isNotEmpty)
                        TextButton(
                          onPressed: reset,
                          child: Text(t('重置', 'Reset')),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  final wide =
                      box.maxWidth >=
                      720 * MediaQuery.textScalerOf(context).scale(1);
                  if (current == null) {
                    return widget.surface(
                      Center(
                        child: TextButton.icon(
                          onPressed: index.isEmpty
                              ? widget.refreshing
                                    ? null
                                    : widget.onRefresh
                              : reset,
                          icon: const Icon(Icons.search_off),
                          label: Text(
                            index.isEmpty
                                ? t('目录为空，重新加载', 'Empty library · Reload')
                                : t(
                                    '没有匹配的效果，重置筛选',
                                    'No matches · Reset filters',
                                  ),
                          ),
                        ),
                      ),
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        flex: 5,
                        child: widget.surface(
                          ListView.builder(
                            controller: scroll,
                            itemCount: rows.length,
                            itemBuilder: (context, i) {
                              final row = rows[i];
                              final key =
                                  row['groupKey'] as String? ?? 'unknown';
                              final category = row['effectType'] == 32
                                  ? '${_GrantKind.of(row).label(widget.english)} · ${categoryName(key)}'
                                  : categoryName(key);
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Material(
                                  color: Colors.transparent,
                                  child: ListTile(
                                    key: ValueKey('effect-${row['id']}'),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    selected: wide && row == current,
                                    selectedColor: colors.onSecondaryContainer,
                                    selectedTileColor:
                                        colors.secondaryContainer,
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                    ),
                                    title: Text(
                                      recordName(row, widget.english),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    subtitle: Text(
                                      '#${row['id']}  ·  ${preset == _surgePreset ? _surgeLabel(row, widget.english) : category}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    trailing: row['experimental'] == true
                                        ? Tooltip(
                                            message: t('实验性', 'Experimental'),
                                            child: const Icon(
                                              Icons.science_outlined,
                                              size: 19,
                                            ),
                                          )
                                        : !wide
                                        ? const Icon(Icons.chevron_right)
                                        : null,
                                    onTap: () {
                                      setState(
                                        () => selected = row['id'] as int,
                                      );
                                      if (!wide) {
                                        showDialog<void>(
                                          context: context,
                                          builder: (ctx) => Dialog(
                                            child: SizedBox(
                                              width: 480,
                                              height: 510,
                                              child: Padding(
                                                padding: const EdgeInsets.all(
                                                  16,
                                                ),
                                                child: Column(
                                                  children: [
                                                    const Align(
                                                      alignment:
                                                          Alignment.centerRight,
                                                      child: CloseButton(),
                                                    ),
                                                    Expanded(
                                                      child: details(row),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
                                        );
                                      }
                                    },
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      if (wide) ...[
                        const SizedBox(width: 14),
                        Expanded(
                          flex: 4,
                          child: widget.surface(
                            MotionEntrance(
                              key: ValueKey(current['id']),
                              child: details(current),
                            ),
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DirectoryFilter extends StatelessWidget {
  const _DirectoryFilter({required this.label, required this.active});
  final String label;
  final bool active;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      constraints: const BoxConstraints(maxWidth: 230, minHeight: 40),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: active ? colors.secondaryContainer : colors.surface,
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          const SizedBox(width: 6),
          const Icon(Icons.expand_more, size: 18),
        ],
      ),
    );
  }
}
