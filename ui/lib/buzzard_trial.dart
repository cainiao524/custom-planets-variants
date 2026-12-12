part of 'main.dart';

class _BuzzardTrialPage extends StatefulWidget {
  const _BuzzardTrialPage({
    required this.core,
    required this.en,
    required this.planets,
    required this.proxy,
    required this.surface,
    required this.heading,
  });

  final CpvApi core;
  final bool en;
  final ValueListenable<List<Json>> planets;
  final Json proxy;
  final Widget Function(Widget) surface;
  final Widget Function(String, String, List<Widget>) heading;

  @override
  State<_BuzzardTrialPage> createState() => _BuzzardTrialPageState();
}

class _BuzzardTrialPageState extends State<_BuzzardTrialPage> {
  List<Json> options = [];
  Json? saved;
  int? planet;
  final selected = <int>{};
  bool busy = false;
  bool failed = false;

  String t(String zh, String en) => widget.en ? en : zh;
  bool get enabled => saved?['enabled'] == true;
  bool get changed =>
      saved?['planet'] != planet ||
      !setEquals(selected, Set<int>.from(saved?['types'] ?? []));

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
      final raw = jsonDecode(
        await rootBundle.loadString('assets/armory_catalog.json'),
      );
      final rows = _CpvAppState.rows(raw['hiddenStratagems'])
          .where(
            (item) =>
                item['key'].toString().startsWith('buzzard-') &&
                item['extraStratagemId'] == 155,
          )
          .toList();
      final config = Json.from(await widget.core.call('buzzard_trial'));
      if (!mounted) return;
      setState(() {
        options = rows;
        saved = config;
        planet = config['planet'] as int?;
        selected
          ..clear()
          ..addAll(List<int>.from(config['types']));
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
          'types': selected.toList()..sort(),
        }),
      );
      if (!mounted) return;
      setState(() => saved = plan);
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
    if (mounted && result != null) setState(() => planet = result['id'] as int);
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
    if (report?['planet'] != planet ||
        !setEquals(selected, Set<int>.from(report?['types'] ?? []))) {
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
    return switch (report?['status']) {
      'missing_planet' => t(
        '本次战况没有这颗星球。',
        'Planet missing from the current war status.',
      ),
      'full' => t(
        '合并后超过 32 项，已跳过本次试验。',
        'Over 32 effects after merging. Trial skipped.',
      ),
      'local_response' => t(
        '已加入本机战况。请在游戏中确认是否出现。',
        'Added to the local response. Check availability in the game.',
      ),
      _ => t('两个目录已就绪，等待战况刷新。', 'Both catalogs ready. Waiting for war status.'),
    };
  }

  Widget choice(Json item) {
    final id = item['stratagemTypeId'] as int;
    final checked = selected.contains(id);
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: checked ? colors.secondaryContainer : colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(16),
      child: CheckboxListTile(
        key: ValueKey('buzzard-$id'),
        value: checked,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        controlAffinity: ListTileControlAffinity.leading,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        title: Text(item[widget.en ? 'name' : 'zh'] as String),
        subtitle: Text(
          [
            '#$id',
            if (item['nameStatus'] == 'internal_name_translation')
              t('内部名暂译', 'Provisional name'),
          ].join('  ·  '),
        ),
        onChanged: busy
            ? null
            : (value) => setState(() {
                if (value == true) {
                  selected.add(id);
                } else {
                  selected.remove(id);
                }
              }),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ready =
        planet != null && selected.isNotEmpty && (!enabled || changed);
    final target = widget.planets.value
        .where((p) => p['id'] == planet)
        .firstOrNull;
    final colors = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        widget.heading(
          t('自定义战备试验 · 秃鹫', 'Custom stratagem trial · Buzzard'),
          t(
            '只对自己有效。仅修改本机收到的目录和战况，不会给队友配发，也不会永久解锁。',
            'For you only. Local catalog and status changes grant nothing to teammates and do not unlock items permanently.',
          ),
          [],
        ),
        const SizedBox(height: 16),
        if (saved == null)
          Center(
            child: busy
                ? const CircularProgressIndicator()
                : TextButton(
                    onPressed: load,
                    child: Text(t('读取失败，点击重试', 'Could not load. Retry')),
                  ),
          )
        else ...[
          widget.surface(
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      key: const ValueKey('trial-planet'),
                      onPressed: busy ? null : choosePlanet,
                      icon: const Icon(Icons.public, size: 18),
                      label: Text(
                        planet == null
                            ? t('选择星球', 'Choose a planet')
                            : target == null
                            ? '#$planet'
                            : '${recordName(target, widget.en)} · #$planet',
                      ),
                    ),
                    FilledButton.icon(
                      key: const ValueKey('trial-apply'),
                      onPressed: busy || !ready ? null : () => save(true),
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
                        child: Text(t('关闭试验', 'Disable trial')),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  status(),
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
                if (failed)
                  Text(
                    t(
                      '保存失败，原设置保持不变。请重试。',
                      'Could not save. Previous settings remain in effect. Retry.',
                    ),
                    style: TextStyle(color: colors.error),
                  ),
                const SizedBox(height: 6),
                Text(
                  t(
                    '游戏内能否选用仍待验证。更换战备或关闭试验后，重新进入游戏可刷新缓存。',
                    'Experimental. In-game availability is unverified. Restart the game to refresh cached entries after changing or disabling the trial.',
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          widget.surface(
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        t(
                          '秃鹫战备  ${selected.length} / ${options.length}',
                          'Buzzard  ${selected.length} / ${options.length}',
                        ),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    TextButton(
                      onPressed: busy
                          ? null
                          : () => setState(() {
                              selected.addAll(
                                options.map(
                                  (row) => row['stratagemTypeId'] as int,
                                ),
                              );
                            }),
                      child: Text(t('全选', 'Select all')),
                    ),
                    TextButton(
                      onPressed: busy || selected.isEmpty
                          ? null
                          : () => setState(selected.clear),
                      child: Text(t('清空', 'Clear')),
                    ),
                  ],
                ),
                Text(
                  t(
                    '共用重新武装 #155，无需单独选择。',
                    'Shared REARM #155 requires no separate selection.',
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (context, box) {
                    final width = box.maxWidth >= 600
                        ? (box.maxWidth - 10) / 2
                        : box.maxWidth;
                    return Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        for (final item in options)
                          SizedBox(width: width, child: choice(item)),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
