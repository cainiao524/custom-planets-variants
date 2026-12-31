part of 'main.dart';

// Existing routes keep their identity so keyboard focus, settings and the
// persistent planet editor can return to the same scope after navigation.
const _planRoute = 0,
    _catalogRoute = 1,
    _connectionRoute = 2,
    _settingsRoute = 3,
    _armoryRoute = 4,
    _specialRoute = 5,
    _trialRoute = 6,
    _homeRoute = 7,
    _rewardRoute = 8,
    _rulesRoute = 9,
    _libraryRoute = 10;

String _compactTime(dynamic raw, bool en) {
  if (raw is! num || raw <= 0 || !raw.isFinite || raw > 8640000000000) {
    return '—';
  }
  final d = DateTime.fromMillisecondsSinceEpoch((raw * 1000).round());
  String two(int n) => n.toString().padLeft(2, '0');
  final date = DateUtils.isSameDay(d, DateTime.now())
      ? ''
      : '${two(d.month)}/${two(d.day)} ';
  return '$date${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
}

extension _Workspace on _CpvAppState {
  String routeTitle(int route) => switch (route) {
    _homeRoute => t('总览', 'Overview'),
    _planRoute => t('星图与星球', 'Map & planets'),
    _catalogRoute => t('效果列表', 'Effect library'),
    _rewardRoute => t('奖励战备', 'Rewards'),
    _rulesRoute => t('全星系规则', 'Galaxy rules'),
    _libraryRoute => t('方案库', 'Plan library'),
    _armoryRoute => t('军械库与试验', 'Armory & trials'),
    _trialRoute => t('战备试验', 'Stratagem trial'),
    _connectionRoute => t('连接与诊断', 'Connection & logs'),
    _specialRoute => t('特殊功能', 'Special'),
    _ => t('设置', 'Settings'),
  };
  int get parentPage => switch (page) {
    _catalogRoute => _planRoute,
    _trialRoute => _armoryRoute,
    _ => page,
  };
  void go(int next, {int? planet, bool local = false}) {
    if (!mounted || (next == _specialRoute && !hiddenUnlocked)) return;
    messenger.currentState?.removeCurrentSnackBar();
    redraw(() {
      if (planet != null) selectedPlanet = planet;
      if (next == _trialRoute) trialPlanet = planet;
      if (next == _rewardRoute) localRewards = local || planet != null;
      pageDirection = next > page ? 1 : -1;
      page = next;
    });
    if (next == _rewardRoute || next == _rulesRoute || next == _homeRoute) {
      unawaited(updateAtlas());
    }
  }

  String get sourceText {
    if (atlas['events'] is! List) return t('暂无战况数据', 'No event data');
    if (atlas['eventsUpdated'] is num) {
      final time = _compactTime(atlas['eventsUpdated'], en);
      if (atlas['eventSource'] == 'public') {
        return t('官方公开 $time', 'Public $time');
      }
      return state['active'] == true &&
              state['health']?['statuses'] is num &&
              (state['health']['statuses'] as num) > 0
          ? t('战况快照 $time', 'Status $time')
          : t('上次读取 $time', 'Last read $time');
    }
    if (atlas['captured'] != null) {
      return '${t("离线样本", "Offline sample")} · ${atlas["captured"]}';
    }
    return t('本机快照', 'Local snapshot');
  }

  String get deliveryLabel {
    if (state['active'] != true) return t('已保存到本机', 'Saved locally');
    if (state['planApplied'] == true) return t('已送达战况响应', 'Applied to status');
    return t('等待下次战况拉取', 'Awaiting status refresh');
  }

  Widget workspaceBreadcrumb() => LayoutBuilder(
    builder: (ctx, box) {
      final text = [
        if (box.maxWidth > 600) t('工作台', 'Workspace'),
        routeTitle(page),
        if (box.maxWidth > 345)
          '${t("战局", "War")} ${state["health"]?["war_id"] ?? atlas["warId"] ?? "—"}',
        if (box.maxWidth > 435) sourceText,
      ];
      return Row(
        children: [
          for (final (i, label) in text.indexed) ...[
            if (i > 0)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Icon(
                  Icons.chevron_right_rounded,
                  size: 15,
                  color: appTheme.colorScheme.outline,
                ),
              ),
            Flexible(
              flex: i == text.length - 1 ? 2 : 1,
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: label == routeTitle(page)
                      ? FontWeight.w600
                      : FontWeight.w400,
                  color: label == routeTitle(page)
                      ? appTheme.colorScheme.onSurface
                      : appTheme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ],
      );
    },
  );

  Widget sidebar(double progress, bool wide, {required bool canToggle}) {
    final colors = appTheme.colorScheme;
    final labels = progress >= .8;
    Widget button(int id, IconData icon, IconData filled) {
      final active = parentPage == id;
      final label = routeTitle(id);
      final foreground = active ? colors.onPrimary : colors.onSurface;
      final pending =
          id == _rewardRoute && rewardDrafts.values.any((d) => d.dirty) ||
          id == _rulesRoute && ruleDraft != null;
      return Padding(
        padding: const EdgeInsets.only(bottom: 3),
        child: Tooltip(
          message: label,
          excludeFromSemantics: true,
          child: Semantics(
            button: true,
            selected: active,
            label: labels ? null : label,
            child: Material(
              color: active ? colors.primary : Colors.transparent,
              borderRadius: BorderRadius.circular(11),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: ValueKey('nav-$id'),
                onTap: () => go(id),
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: labels ? 12 : 0,
                    vertical: 10,
                  ),
                  child: Row(
                    mainAxisAlignment: labels
                        ? MainAxisAlignment.start
                        : MainAxisAlignment.center,
                    children: [
                      Badge(
                        isLabelVisible: pending,
                        backgroundColor: active
                            ? colors.onPrimary
                            : colors.primary,
                        child: Icon(
                          active ? filled : icon,
                          size: 20,
                          color: foreground,
                        ),
                      ),
                      if (labels) ...[
                        const SizedBox(width: 11),
                        Expanded(
                          child: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              color: foreground,
                              fontWeight: active
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    Widget section(String title) => labels
        ? Padding(
            padding: const EdgeInsets.fromLTRB(13, 14, 6, 7),
            child: Text(
              title,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                letterSpacing: .3,
                color: colors.onSurfaceVariant,
              ),
            ),
          )
        : const Divider(height: 16, indent: 8, endIndent: 8);
    return glass(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (labels)
                Expanded(
                  child: windowDrag(
                    Row(
                      children: [
                        const SizedBox(width: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(9),
                          child: Image.asset(
                            'assets/cpv.png',
                            width: 33,
                            height: 33,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            'CPV',
                            maxLines: 1,
                            style: TextStyle(
                              color: colors.onSurface,
                              fontSize: 21,
                              fontWeight: FontWeight.w800,
                              letterSpacing: .3,
                            ),
                          ),
                        ),
                      ],
                    ),
                    key: const ValueKey('window-logo-drag-zone'),
                    height: 42,
                  ),
                ),
              if (canToggle)
                IconButton(
                  tooltip: wide
                      ? t('收起侧边栏', 'Collapse sidebar')
                      : t('展开侧边栏', 'Expand sidebar'),
                  icon: Icon(
                    wide ? Icons.menu_open_rounded : Icons.menu_rounded,
                    size: 21,
                  ),
                  onPressed: () => setting({'sidebarCollapsed': wide}),
                )
              else if (!labels)
                Expanded(
                  child: windowDrag(
                    Center(
                      child: Image.asset(
                        'assets/cpv.png',
                        width: 29,
                        height: 29,
                      ),
                    ),
                    key: const ValueKey('window-logo-drag-zone'),
                    height: 40,
                  ),
                ),
            ],
          ),
          Expanded(
            child: SingleChildScrollView(
              key: const PageStorageKey('cpv-sidebar'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  section(t('工作区', 'Workspace')),
                  button(
                    _homeRoute,
                    Icons.dashboard_outlined,
                    Icons.dashboard_rounded,
                  ),
                  button(_planRoute, Icons.public_outlined, Icons.public),
                  button(
                    _rewardRoute,
                    Icons.card_giftcard_outlined,
                    Icons.card_giftcard_rounded,
                  ),
                  button(_rulesRoute, Icons.tune_outlined, Icons.tune),
                  button(
                    _libraryRoute,
                    Icons.folder_open_outlined,
                    Icons.folder_rounded,
                  ),
                  section(t('本机工具', 'Local tools')),
                  button(
                    _armoryRoute,
                    Icons.inventory_2_outlined,
                    Icons.inventory_2_rounded,
                  ),
                  if (hiddenUnlocked)
                    button(
                      _specialRoute,
                      Icons.extension_outlined,
                      Icons.extension,
                    ),
                  section(t('系统', 'System')),
                  button(
                    _connectionRoute,
                    Icons.cable_outlined,
                    Icons.cable_rounded,
                  ),
                  button(
                    _settingsRoute,
                    Icons.settings_outlined,
                    Icons.settings,
                  ),
                ],
              ),
            ),
          ),
          const Divider(height: 16),
          Row(
            mainAxisAlignment: labels
                ? MainAxisAlignment.spaceBetween
                : MainAxisAlignment.center,
            children: [
              if (labels)
                Flexible(
                  child: InkWell(
                    onTap: () => tapVersion(overlayCtx),
                    key: const ValueKey('version-label'),
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.all(9),
                      child: Text(
                        currentVersion.isEmpty ? 'CPV' : 'v$currentVersion',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              IconButton(
                key: themeToggle,
                tooltip: dark
                    ? t('切换浅色模式', 'Use light mode')
                    : t('切换深色模式', 'Use dark mode'),
                icon: Icon(
                  dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
                  size: 19,
                ),
                onPressed: () =>
                    changeTheme(dark ? 'light' : 'dark', trigger: themeToggle),
              ),
            ],
          ),
        ],
      ),
      padding: EdgeInsets.symmetric(horizontal: 8 + 4 * progress, vertical: 12),
    );
  }

  Widget planetWorkspace() => plansPage();
  Widget catalogWorkspace() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Wrap(
        spacing: 16,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          TextButton.icon(
            onPressed: () => go(0),
            icon: const Icon(Icons.chevron_left_rounded),
            label: Text(routeTitle(0)),
          ),
          _SegmentStrip(
            labels: [
              t('效果图鉴', 'Effect directory'),
              t('战备与变种', 'Trials & variants'),
            ],
            index: showLibrary ? 1 : 0,
            onSelect: (i) => redraw(() => showLibrary = i == 1),
          ),
          TextButton.icon(
            onPressed: showSync,
            icon: const Icon(Icons.history),
            label: Text(t('同步与历史', 'Sync & history')),
          ),
        ],
      ),
      const SizedBox(height: 6),
      Expanded(
        child: !showLibrary
            ? catalogPage()
            : EffectLibrary(
                effects: effects,
                en: en,
                selected: const {},
                onToggle: null,
                buzzardOptions: buzzardOptions,
                variantGroups: this.variantGroups,
                onOpenTrial: () => go(_trialRoute),
              ),
      ),
    ],
  );
  Widget armoryWorkspace(bool trial) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Align(
        alignment: Alignment.centerLeft,
        child: _SegmentStrip(
          labels: [t('军械库', 'Armory'), t('战备试验', 'Stratagem trial')],
          index: trial ? 1 : 0,
          onSelect: (i) => go(i == 0 ? _armoryRoute : _trialRoute),
        ),
      ),
      const SizedBox(height: 12),
      Expanded(child: trial ? trialPage() : inventoryPage()),
    ],
  );

  Widget _surface(
    Widget child, {
    EdgeInsets padding = const EdgeInsets.all(20),
  }) {
    final c = appTheme.colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: dark ? c.surfaceContainer : c.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: c.outlineVariant.withValues(alpha: .54)),
      ),
      child: Padding(padding: padding, child: child),
    );
  }

  Widget _rowLink(
    IconData icon,
    String title,
    String subtitle,
    VoidCallback? tap, {
    Widget? trailing,
    Key? key,
  }) {
    final c = appTheme.colorScheme;
    return Material(
      color: Colors.transparent,
      child: ListTile(
        key: key,
        contentPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        leading: Container(
          width: 36,
          height: 36,
          decoration: BoxDecoration(
            color: c.primary.withValues(alpha: .10),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 19, color: c.primary),
        ),
        title: Text(
          title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          subtitle,
          style: TextStyle(fontSize: 13, color: c.onSurfaceVariant),
        ),
        trailing:
            trailing ??
            (tap == null
                ? null
                : const Icon(Icons.chevron_right_rounded, size: 20)),
        onTap: tap,
      ),
    );
  }

  Widget _blockTitle(String title, {Widget? action}) => Row(
    children: [
      Expanded(
        child: Text(
          title,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
      ),
      ?action,
    ],
  );

  Future<void> sourceSheet() => showDialog<void>(
    context: overlayCtx,
    builder: (ctx) {
      final h = state['health'] ?? {};
      final pending = _readIds(h['extended_pending']);
      final clashes = _readIds(h['extended_collisions']);
      final events = atlas['events'];
      final warId = h['war_id'] ?? atlas['warId'];
      return AlertDialog(
        title: Text(t('数据来源与送达状态', 'Sources & delivery')),
        scrollable: true,
        content: SizedBox(
          width: 490,
          child: SelectionArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('$sourceText  ·  ${t("战局", "War")} ${warId ?? "—"}'),
                const SizedBox(height: 12),
                Text(
                  events is! List
                      ? t(
                          '还未读取活动数据。暂无数据时不会把官方试用数计为零。',
                          'Event data has not been read. Trial counts are unavailable.',
                        )
                      : atlas['eventsUpdated'] == null
                      ? t(
                          '当前展示随工具附带的离线样本。连接后读取战况可更新官方试用列表。',
                          'Bundled event sample. Refresh status after connecting to read official trials.',
                        )
                      : t(
                          '来自上一次有效的战况响应。局部事件和空间站只在适用星球计入。',
                          'From the last valid status. Local events and stations only count on affected planets.',
                        ),
                ),
                const Divider(height: 28),
                Text(
                  '${t("上次本机拉取", "Last local request")}   ${_compactTime(h["last_status_at"], en)}',
                ),
                Text(
                  '${t("上次官方响应", "Last server response")}   ${_compactTime(atlas["eventsUpdated"], en)}',
                ),
                Text('${t("读取间隔", "Interval")}   ${galaxy["poll"] ?? 300} s'),
                if ((galaxy["poll"] ?? 300) < 300)
                  Text(
                    t(
                      '短间隔可能复用 5 分钟内的缓存。',
                      'Short intervals can reuse a response for up to 5 minutes.',
                    ),
                  ),
                const Divider(height: 28),
                Text(
                  '${t("扩展战备", "Extended grants")}   ${h["extended_ready"] ?? "—"} / ${h["extended_total"] ?? _extraRows(atlas).length}',
                ),
                if (pending.isNotEmpty)
                  Text('${t("待注册", "Pending")}   #${pending.join(", #")}'),
                if (clashes.isNotEmpty)
                  Text('${t("编号冲突", "Conflicts")}   #${clashes.join(", #")}'),
                if (h['extended_ready'] == null)
                  Text(
                    t(
                      '等物品和效果目录都读取后才能确认注册状态。',
                      'Waiting for both the item and effect catalogs.',
                    ),
                  ),
                const SizedBox(height: 10),
                Text(
                  deliveryLabel,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(
                  t(
                    '送达表示当前方案已用于处理战况响应。实际配发需进入任务确认。',
                    'Delivery means the current plan was used to process a status response. Check actual grants in a mission.',
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              go(2);
            },
            child: Text(t('连接与诊断', 'Connection & logs')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(t('完成', 'Done')),
          ),
        ],
      );
    },
  );

  Widget overviewPage() {
    final c = appTheme.colorScheme;
    final h = state['health'] ?? {};
    final index = _RewardIndex(effects, atlas);
    final ids = _eventIds(atlas).where(index.rows.containsKey).toSet();
    final muted = ids.intersection(_readIds(galaxy['blocked']));
    final picked = _readIds(
      galaxy['effects'],
    ).where(index.rows.containsKey).length;
    final active = targets.where((r) => r['enabled'] != false).length;
    final ready = h['extended_ready'];
    final total = h['extended_total'] ?? _extraRows(atlas).length;
    final collision = _readIds(h['extended_collisions']).length;
    final pending = _readIds(h['extended_pending']).length;
    final drafts =
        rewardDrafts.values.where((d) => d.dirty).length +
        (ruleDraft == null ? 0 : 1) +
        savedDrafts.length;
    final have = atlas['events'] is List;
    String label(int id) => _grantName(index.rows[id]!, en);
    final locations = targets
        .where((r) => r['enabled'] != false)
        .map((r) => r['planet'] as int)
        .toSet();
    final hero = Material(
      borderRadius: BorderRadius.circular(19),
      clipBehavior: Clip.antiAlias,
      color: const Color(0xff102944),
      child: Stack(
        children: [
          Positioned.fill(child: CustomPaint(painter: _SkyMap(locations))),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    const Color(0xff102844),
                    const Color(0xf2173558),
                    const Color(0x10173558),
                  ],
                  stops: const [0, .42, 1],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(24),
            child: FractionallySizedBox(
              widthFactor: .78,
              alignment: Alignment.centerLeft,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t('星图与星球', 'Map & planets'),
                    style: const TextStyle(
                      color: Color(0xffb5dcfe),
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    t('$active 颗星球已启用方案', '$active active planet plans'),
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 25,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    '${planets.length} ${t("颗星球", "planets")}   ·   $deliveryLabel',
                    style: const TextStyle(
                      color: Color(0xffd3e8ff),
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      FilledButton.icon(
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: const Color(0xff104e90),
                        ),
                        onPressed: openAtlas,
                        icon: const Icon(Icons.public_rounded, size: 18),
                        label: Text(t('打开星图', 'Open map')),
                      ),
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                        ),
                        onPressed: () => go(0),
                        icon: const Icon(Icons.view_list_rounded, size: 18),
                        label: Text(t('管理星球', 'Manage planets')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
    final grants = _surface(
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _blockTitle(
            t('官方试用', 'Official trials'),
            action: TextButton(
              onPressed: () => go(_rewardRoute),
              child: Text(t('管理奖励战备', 'Manage rewards')),
            ),
          ),
          Text(
            have
                ? t(
                    '官方 ${ids.length} 项  ·  本机已停用 ${muted.length} 项  ·  自选全局 $picked 项',
                    '${ids.length} official  ·  ${muted.length} muted  ·  $picked custom',
                  )
                : t('暂无数据', 'No data'),
            style: TextStyle(color: c.onSurfaceVariant, fontSize: 13),
          ),
          const SizedBox(height: 10),
          if (ids.isEmpty)
            _rowLink(
              Icons.info_outline,
              have
                  ? t('当前没有全局试用', 'No global trials')
                  : t('尚未读取活动', 'Events unavailable'),
              sourceText,
              sourceSheet,
            ),
          for (final id in ids.take(4))
            _rowLink(
              Icons.card_giftcard_rounded,
              label(id),
              '#$id  ·  ${muted.contains(id) ? t("已停用", "Muted") : t("本机保留", "Included")}',
              () => go(8),
            ),
          if (ids.length > 4)
            TextButton(
              onPressed: () => go(8),
              child: Text(t('查看全部试用', 'Show all trials')),
            ),
        ],
      ),
    );
    final status = _surface(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _blockTitle(t('本机状态', 'Local status')),
          const SizedBox(height: 8),
          _rowLink(
            Icons.cable_rounded,
            state['ready'] == true
                ? t('代理就绪', 'Proxy ready')
                : t('连接与诊断', 'Connection & logs'),
            state['active'] == true ? deliveryLabel : t('代理未开启', 'Proxy off'),
            () => go(2),
          ),
          _rowLink(
            Icons.fact_check_outlined,
            t('扩展战备注册', 'Extended grants'),
            galaxy['preRegister'] == false
                ? t('预注册已关闭', 'Preregistration off')
                : ready == null
                ? t('等待目录  ·  $total 项', 'Waiting for catalogs  ·  $total')
                : t(
                    '就绪 $ready / $total  ·  待注册 $pending  ·  冲突 $collision',
                    '$ready / $total ready  ·  $pending pending  ·  $collision conflicts',
                  ),
            sourceSheet,
          ),
          _rowLink(
            Icons.schedule_outlined,
            t('战况数据', 'War data'),
            sourceText,
            sourceSheet,
          ),
          _rowLink(
            Icons.edit_note_rounded,
            t('未保存的草稿', 'Drafts'),
            t('$drafts 项', '$drafts drafts'),
            () => go(10),
          ),
        ],
      ),
    );
    final recent = _surface(
      Column(
        children: [
          _blockTitle(
            t('星球方案', 'Planet plans'),
            action: IconButton(
              tooltip: t('添加星球', 'Add planet'),
              onPressed: working ? null : addPlanet,
              icon: const Icon(Icons.add_rounded),
            ),
          ),
          if (targets.isEmpty)
            _rowLink(
              Icons.add_circle_outline,
              t('添加第一颗星球', 'Add your first planet'),
              t('选择星球并配置词条', 'Choose a planet and its effects'),
              addPlanet,
            ),
          for (final x in targets.take(4))
            _rowLink(
              Icons.public,
              planetName(x['planet']),
              '#${x["planet"]}  ·  ${x["enabled"] == false ? t("未启用", "Off") : t("已启用", "Active")}',
              () => edit(x),
            ),
          if (targets.length > 4)
            TextButton(
              onPressed: () => go(0),
              child: Text(t('全部方案', 'All plans')),
            ),
        ],
      ),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 800;
        return ListView(
          key: const PageStorageKey('cpv-overview'),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    t('总览', 'Overview'),
                    style: const TextStyle(
                      fontSize: 25,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (atlas['grantArchive'] is Map)
                  TextButton.icon(
                    key: const ValueKey('archive-grants-open'),
                    onPressed: showPublicGrants,
                    icon: const Icon(Icons.military_tech_outlined, size: 17),
                    label: Text(t('官方配发', 'Official grants')),
                  ),
                TextButton.icon(
                  key: const ValueKey('official-open'),
                  onPressed: showSync,
                  icon: Icon(
                    syncError != null
                        ? Icons.cloud_off_outlined
                        : Icons.sync_rounded,
                    size: 17,
                  ),
                  label: Text(
                    refreshingEffects
                        ? t('同步中', 'Syncing')
                        : syncError != null
                        ? t('同步失败', 'Sync failed')
                        : t('官方同步', 'Official sync'),
                  ),
                ),
                TextButton.icon(
                  onPressed: sourceSheet,
                  icon: const Icon(Icons.info_outline_rounded, size: 17),
                  label: Text(t('查看数据来源', 'View data source')),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 7,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [hero, const SizedBox(height: 16), grants],
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    flex: 5,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [status, const SizedBox(height: 16), recent],
                    ),
                  ),
                ],
              )
            else ...[
              hero,
              const SizedBox(height: 14),
              grants,
              const SizedBox(height: 14),
              status,
              const SizedBox(height: 14),
              recent,
            ],
            const SizedBox(height: 16),
          ],
        );
      },
    );
  }

  Widget planLibrary() {
    final entries = rewardDrafts.entries.where((e) => e.value.dirty).toList();
    final drafts =
        entries.length + savedDrafts.length + (ruleDraft == null ? 0 : 1);
    return ListView(
      key: const PageStorageKey('plan-library'),
      children: [
        Text(
          routeTitle(10),
          style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 16),
        _surface(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _blockTitle(t('方案文件', 'Plan files')),
              const SizedBox(height: 8),
              Text(
                t(
                  '导入前先预览新增和覆盖的星球、全局设置及地形。只导出已经保存的内容。',
                  'Preview planet, galaxy and terrain changes before importing. Only saved data is exported.',
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: working
                        ? null
                        : () => transferPlans(importing: true),
                    icon: const Icon(Icons.file_download_outlined, size: 18),
                    label: Text(t('导入 JSON', 'Import JSON')),
                  ),
                  OutlinedButton.icon(
                    onPressed: working
                        ? null
                        : () => transferPlans(importing: false),
                    icon: const Icon(Icons.ios_share_rounded, size: 18),
                    label: Text(t('导出方案', 'Export plans')),
                  ),
                  TextButton.icon(
                    onPressed: working ? null : restorePlans,
                    icon: const Icon(Icons.history_rounded, size: 18),
                    label: Text(t('恢复上一版', 'Restore previous')),
                  ),
                  TextButton.icon(
                    onPressed: working
                        ? null
                        : () async {
                            if (!await confirm(
                              t('撤销上次导入？', 'Undo last import?'),
                              t(
                                '如果导入后保存过其他改动，将保留当前方案并提示冲突。',
                                'If you saved other changes since importing, your current plan will be kept.',
                              ),
                            )) {
                              return;
                            }
                            if (!mounted) return;
                            final old = await action('undo_import');
                            if (old is List && mounted) {
                              await reloadTransfer(old);
                            }
                          },
                    icon: const Icon(Icons.undo_rounded, size: 18),
                    label: Text(t('撤销导入', 'Undo import')),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _surface(
          Column(
            children: [
              _blockTitle(t('本机草稿 · $drafts', 'Local drafts · $drafts')),
              const SizedBox(height: 6),
              if (drafts == 0)
                _rowLink(
                  Icons.check_circle_outline,
                  t('没有待保存的草稿', 'No pending drafts'),
                  t(
                    '未保存的修改不会配发给游戏。',
                    'Unsaved changes are never applied to the game.',
                  ),
                  null,
                ),
              for (final e in entries)
                _rowLink(
                  Icons.card_giftcard_outlined,
                  e.key < 0
                      ? t('全局奖励战备', 'Global rewards')
                      : '${planetName(e.key)} · #${e.key}',
                  t('奖励战备 · 本次会话', 'Rewards · Current session'),
                  () => go(8, planet: e.key < 0 ? null : e.key),
                ),
              if (ruleDraft != null)
                _rowLink(
                  Icons.tune,
                  routeTitle(9),
                  t('本次会话', 'Current session'),
                  () => go(9),
                ),
              for (final id in savedDrafts)
                _rowLink(
                  Icons.edit_note,
                  '${planetName(id)} · #$id',
                  t('星球编辑器 · 已暂存', 'Planet editor · Saved draft'),
                  () => openPlanet(id),
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _surface(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _blockTitle(
                t(
                  '星球模板 · ${targets.length}',
                  'Planet templates · ${targets.length}',
                ),
                action: TextButton.icon(
                  onPressed: working ? null : addPlanet,
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(t('添加星球', 'Add planet')),
                ),
              ),
              Text(
                t(
                  '打开目标星球，在「套用模板」里选来源。可合并或替换词条，确认后再保存。',
                  'Open a target planet and select a source under Templates. Review merged or replaced effects before saving.',
                ),
                style: TextStyle(
                  color: appTheme.colorScheme.onSurfaceVariant,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 10),
              for (final x in targets)
                _rowLink(
                  Icons.public_rounded,
                  '${planetName(x["planet"])} · #${x["planet"]}',
                  t(
                    '${_readIds(x["effects"]).length} 项词条',
                    '${_readIds(x["effects"]).length} effects',
                  ),
                  () => edit(x),
                ),
            ],
          ),
        ),
        const SizedBox(height: 15),
      ],
    );
  }

  Widget rulesPage() => _GalaxyPanel(
    decorReport: state['health']?['effect_report']?['ship_decor'] as Map?,
    en: en,
    atlas: atlas,
    effects: effects,
    initial: ruleDraft ?? galaxy,
    saved: galaxy,
    busy: working,
    onRewards: () => go(_rewardRoute),
    onDraft: (value) => redraw(() => ruleDraft = value),
    onSave: (next) async {
      final decorChanged = next['shipDecor'] != galaxy['shipDecor'];
      final restart =
          (next['preRegister'] != false) != (galaxy['preRegister'] != false) ||
          (next['poll'] ?? 300) != (galaxy['poll'] ?? 300) ||
          !mapEquals(
            Json.from(next['values'] ?? {}),
            Json.from(galaxy['values'] ?? {}),
          );
      final value = await action('galaxy', {'options': next});
      if (value is Map && mounted) {
        redraw(() {
          galaxy = Json.from(value);
          ruleDraft = null;
        });
        note(
          restart
              ? t(
                  '规则已保存。目录、数值或刷新频率的变化需重进游戏。',
                  'Saved. Restart to reload the catalog, values or refresh interval.',
                )
              : decorChanged
              ? t(
                  '已保存。等待战况刷新，若装饰未更新，请重新进入舰桥。',
                  'Saved. Wait for a war update, then reload the bridge if needed.',
                )
              : t('全星系规则已保存', 'Galaxy rules saved'),
        );
      }
    },
  );
}

class _SegmentStrip extends StatelessWidget {
  const _SegmentStrip({
    required this.labels,
    required this.index,
    required this.onSelect,
  });
  final List<String> labels;
  final int index;
  final ValueChanged<int> onSelect;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(11),
        color: c.surfaceContainerHigh,
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, label) in labels.indexed)
              Semantics(
                selected: i == index,
                button: true,
                child: Material(
                  elevation: i == index ? 1.5 : 0,
                  shadowColor: c.shadow.withValues(alpha: .3),
                  color: i == index
                      ? c.surfaceContainerLowest
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(8),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => onSelect(i),
                    child: Container(
                      constraints: const BoxConstraints(minWidth: 64),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 13,
                        vertical: 7,
                      ),
                      child: Text(
                        label,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: i == index
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: i == index ? c.onSurface : c.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// Small overview of the actual map, using the same projection and routes as
// the offline atlas. It never changes the stored coordinates.
class _SkyMap extends CustomPainter {
  const _SkyMap(this.enabled);
  final Set<int> enabled;
  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * .82, size.height * .54);
    final radius = math.min(size.height * .72, size.width * .32);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..color = const Color(0x305ac8ff)
      ..strokeWidth = .8;
    final glow = Paint()
      ..shader = ui.Gradient.radial(center, radius * 1.42, [
        const Color(0xff286ba5),
        const Color(0xff133153),
      ]);
    canvas.drawRect(Offset.zero & size, glow);
    for (int i = 1; i < 6; i++) {
      canvas.drawCircle(center, radius * i / 5, line);
    }
    Offset here(Offset p) => center + Offset(p.dx, -p.dy) * radius;
    for (final (a, b) in supplyRoutes) {
      final p = planetPositions[a], q = planetPositions[b];
      if (p == null || q == null) continue;
      canvas.drawLine(here(p), here(q), line);
    }
    for (final e in planetPositions.entries) {
      final active = enabled.contains(e.key);
      final p = here(e.value);
      if (active) {
        canvas.drawCircle(p, 6, Paint()..color = const Color(0x50fff2b6));
      }
      canvas.drawCircle(
        p,
        active
            ? 2.9
            : e.key == 0
            ? 3
            : 1.25,
        Paint()
          ..color = active ? const Color(0xffffe591) : const Color(0xffb0dbfa),
      );
    }
  }

  @override
  bool shouldRepaint(_SkyMap old) => !setEquals(enabled, old.enabled);
}
