part of 'main.dart';

String _grantName(Json row, bool en) => recordName(row, en).replaceFirst(
  RegExp(r'^(临时配发[：:]|Temporary stratagem:)\s*', caseSensitive: false),
  '',
);

const _globalScope = -1;

/// Only the selected scope owns these changes. Never turn inherited effects or
/// the unrelated fields in a planet plan into editable global values.
class _GrantDraft {
  _GrantDraft(Set<int> selected, Set<int> muted)
    : initial = {...selected},
      originalMuted = {...muted},
      picks = {...selected},
      blocked = {...muted};
  final Set<int> initial, originalMuted, picks, blocked;
  bool get dirty =>
      !setEquals(initial, picks) || !setEquals(originalMuted, blocked);
  int get changes =>
      initial.difference(picks).length +
      picks.difference(initial).length +
      originalMuted.difference(blocked).length +
      blocked.difference(originalMuted).length;
}

class _GrantOrigin {
  const _GrantOrigin(this.title, this.id, this.name, {this.trial = false});
  final String title, name;
  final int id;
  final bool trial;
}

extension _Rewards on _CpvAppState {
  Future<void> selectRewardPlanet() async {
    final planIds = targets.map((x) => x['planet'] as int).toSet();
    final ids = {...planIds, ...planets.map((x) => x['id'] as int)};
    final choice = await _chooseRow(overlayCtx, t('选择星球', 'Choose planet'), [
      for (final id in ids)
        (
          id,
          planetName(id),
          '#$id${planIds.contains(id) ? t(" · 已有方案", " · Existing plan") : ""}',
        ),
    ], en);
    if (choice != null && mounted) go(_rewardRoute, planet: choice);
  }

  Widget rewardsPage() {
    final colors = appTheme.colorScheme;
    final index = _RewardIndex(effects, atlas);
    final local = localRewards;
    final availablePlanets = {
      for (final target in targets) target['planet'] as int,
      for (final p in planets) p['id'] as int,
    };
    final chosen = availablePlanets.contains(selectedPlanet)
        ? selectedPlanet
        : availablePlanets.firstOrNull;
    final planet = local ? chosen : null;
    final scope = planet ?? _globalScope;
    final target = local
        ? targets.where((r) => r['planet'] == planet).firstOrNull
        : null;
    final base = local ? (target ?? _draftFor(scope)) : galaxy;
    final selected = _readIds(base['effects']);
    final original = selected.where(index.rows.containsKey).toSet();
    final priorBlocked = local
        ? <int>{}
        : _readIds(galaxy['blocked']).where(index.rows.containsKey).toSet();
    final draft = rewardDrafts[scope] ?? _GrantDraft(original, priorBlocked);
    final stale =
        !setEquals(original, draft.initial) ||
        !setEquals(priorBlocked, draft.originalMuted);
    final otherIds = selected.difference(original);
    final selections = {...otherIds, ...draft.picks};
    final globalBlocked = _readIds(galaxy['blocked']);
    final blocked = local
        ? globalBlocked
        : {...globalBlocked.difference(priorBlocked), ...draft.blocked};
    final effectiveGalaxy = {
      ...galaxy,
      'blocked': blocked.toList(),
      if (!local) 'effects': selections.toList(),
    };
    final globalIds = _readIds(effectiveGalaxy['effects']);
    final globalPicks = globalIds.where(index.rows.containsKey).toSet();
    final permanent = _eventIds(atlas).where(index.rows.containsKey).toSet();
    final planetBlock = _readIds(target?['atlas']?['blocked']);
    final replaced = target?['effect_mode'] == 'replace';
    final native = planets.where((x) => x['id'] == planet).firstOrNull;
    final kept = !local || replaced
        ? <int>{}
        : _readIds(
            native?['originalEffects'] ?? native?['snapshotEffects'],
          ).difference({
            ...planetBlock,
            ...globalBlocked,
            ..._readIds(target?['exclude_effects']),
          });
    final trial = _trialFor(buzzardTrial, planet);
    final types = local && trial?['enabled'] == true
        ? _readIds(trial?['types'])
        : <int>{};
    final manual = local && trial?['enabled'] == true
        ? _readIds(trial?['itemIds'])
        : <int>{};
    final preview = _RewardPreview(
      index: index,
      atlas: atlas,
      galaxy: effectiveGalaxy,
      selected: draft.picks,
      planet: planet,
      native: kept,
      blocked: planetBlock,
      trials: types,
      trialOptions: buzzardOptions,
      manualItems: manual,
    );
    final slots = _occupied(selections, types) + manual.length;
    final combined = index.dedupe({
      ...kept,
      ...selections,
      if (local)
        for (final id in globalIds)
          if ((!replaced || index.rows.containsKey(id)) &&
              !planetBlock.contains(id) &&
              !blocked.contains(id))
            id,
    });
    final mergedSlots = _occupied(combined, types) + manual.length;
    final official = t('官方全局事件', 'Official event'),
        custom = t('全局自选', 'Global picks');
    final localLabel = t('单星自选', 'This planet');
    final inherited = <int, (String, int)>{};
    final origins = <int, List<_GrantOrigin>>{};
    String text(int id) =>
        index.rows.containsKey(id) ? _grantName(index.rows[id]!, en) : '#$id';
    String originLabel(int id, {bool trial = false}) {
      if (trial) return _GrantKind.trial.label(en);
      final row = index.rows[id];
      if (row == null) return t('来源待确认', 'Unknown source');
      return [
        _GrantKind.of(row).label(en),
        if (row['archived'] == true && row['sourceIds'] is List)
          _grantOriginal(row, en),
      ].join(' · ');
    }

    void register(
      Iterable<int> ids,
      String source, {
      bool fromGlobal = false,
      bool force = false,
    }) {
      for (final id in ids) {
        if (!index.rows.containsKey(id) ||
            (!force && (blocked.contains(id) || planetBlock.contains(id)))) {
          continue;
        }
        final k = index.key(id);
        if (fromGlobal) inherited.putIfAbsent(k, () => (source, id));
        (origins[k] ??= []).add(_GrantOrigin(source, id, text(id)));
      }
    }

    register(permanent, official, fromGlobal: true);
    if (local) {
      register(
        _eventIds(atlas, planet: planet).difference(permanent),
        t('星球事件', 'Local event'),
      );
      if (galaxy['stationOff'] != true &&
          !{...blocked, ...planetBlock}.contains(1217)) {
        for (final entry in atlas['stations'] ?? []) {
          if (entry['planetIndex'] == planet) {
            register(_readIds(entry['activeEffectIds']), 'DSS');
          }
        }
      }
      register(kept, t('星球原生', 'Native'));
      register(draft.picks, localLabel, force: true);
    }
    register(globalPicks, custom, fromGlobal: true);
    for (final id in _withRearm(types)) {
      final row = buzzardOptions
          .where((e) => e['stratagemTypeId'] == id)
          .firstOrNull;
      final extension = _extensionTypes.indexOf(id);
      final key =
          (row?['mixId'] as int?) ??
          (extension < 0 ? null : index.mix(9001 + extension)) ??
          -(_manualItemBase + id);
      final name = (row?[en ? 'name' : 'zh'] ?? row?['name'] ?? '#$id')
          .toString();
      (origins[key] ??= []).add(
        _GrantOrigin(t('独立试验', 'Trial'), id, name, trial: true),
      );
    }
    final duplicateCount = origins.values.fold<int>(
      0,
      (a, b) => a + b.length - 1,
    );
    final activeOfficial = permanent.difference(blocked);
    final known = atlas['events'] is List;
    final health = state['health'] ?? {};
    final conflicts = _readIds(
      health['extended_collisions'],
    ).intersection(combined);
    final pending = _readIds(health['extended_pending']).intersection(combined);
    final unverified = combined
        .where(
          (x) =>
              index.rows[x]?['catalogMissing'] == true ||
              (!effects.any((e) => e['id'] == x) && !index.rows.containsKey(x)),
        )
        .toList();
    final invalid = slots > 32 || (!local && blocked.length > 64);
    void update(VoidCallback edit) {
      if (working || stale) return;
      redraw(() {
        edit();
        if (draft.dirty) {
          rewardDrafts[scope] = draft;
        } else {
          rewardDrafts.remove(scope);
        }
      });
    }

    void reset() => redraw(() => rewardDrafts.remove(scope));
    void switchOfficial(int id, bool keep) => update(() {
      if (keep) {
        draft.blocked.remove(id);
      } else {
        draft.blocked.add(id);
        draft.picks.remove(id);
      }
    });
    Future<void> pick() async {
      final v = await showDialog<Set<int>>(
        context: overlayCtx,
        builder: (ctx) => _PickRewards(
          en: en,
          index: index,
          local: local,
          selected: draft.picks,
          disabled: local ? {} : draft.blocked,
          capacity: 32 - otherIds.length,
        ),
      );
      if (v == null || !mounted) return;
      update(() {
        draft.picks
          ..clear()
          ..addAll(v);
      });
    }

    Future<void> review() => showDialog<void>(
      context: overlayCtx,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(t('查看修改', 'Review changes')),
        content: SizedBox(
          width: 455,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                local
                    ? '#$planet · ${planetName(scope)}'
                    : t('本机所有星球', 'All local planets'),
              ),
              const Divider(height: 24),
              for (final (label, ids) in [
                (t('添加', 'Add'), draft.picks.difference(draft.initial)),
                (t('移除', 'Remove'), draft.initial.difference(draft.picks)),
                (
                  t('停用', 'Mute'),
                  draft.blocked.difference(draft.originalMuted),
                ),
                (
                  t('恢复', 'Restore'),
                  draft.originalMuted.difference(draft.blocked),
                ),
              ])
                for (final id in ids)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 9),
                    child: Text(
                      '$label  ·  ${text(id)}  #$id  ·  ${originLabel(id)}',
                    ),
                  ),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(t('关闭', 'Close')),
          ),
        ],
      ),
    );
    Future<void> save() async {
      if (working ||
          stale ||
          !draft.dirty ||
          invalid ||
          local && planet == null) {
        return;
      }
      if (local) {
        final excluded = _readIds(
          base['exclude_effects'],
        ).difference(selections);
        final next = Json.from(base)
          ..['effects'] = selections.toList()
          ..['explicit_effects'] = true;
        if (base.containsKey('exclude_effects')) {
          next['exclude_effects'] = excluded.toList();
        }
        final value = await action('save_target', {'target': next});
        if (value is! List || !mounted) return;
        redraw(() {
          targets = _CpvAppState.rows(value);
          selectedPlanet = planet;
          rewardDrafts.remove(scope);
        });
      } else {
        final value = await action('galaxy', {'options': effectiveGalaxy});
        if (value is! Map || !mounted) return;
        redraw(() {
          galaxy = Json.from(value);
          rewardDrafts.remove(scope);
        });
      }
      note(
        state['active'] == true
            ? t('已保存，等待下一次战况拉取。', 'Saved. Waiting for the next refresh.')
            : t('已保存到本机', 'Saved locally'),
      );
    }

    final canSave = draft.dirty && !working && !invalid && !stale;
    Future<void> showOrigins() => showDialog<void>(
      context: overlayCtx,
      builder: (ctx) => AlertDialog(
        title: Text(t('战备来源', 'Reward sources')),
        scrollable: true,
        content: SizedBox(
          width: 525,
          child: SelectionArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final entry in origins.entries) ...[
                  Text(
                    entry.value.first.name,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  Text(
                    entry.key > 0
                        ? 'MixID ${entry.key}'
                        : t(
                            '未匹配 MixID，按编号区分',
                            'No MixID. Kept separate by ID.',
                          ),
                  ),
                  for (final row in entry.value)
                    Text(
                      '${row.title}  ·  ${row.trial ? "T" : "#"}${row.id}  ·  ${originLabel(row.id, trial: row.trial)}  ·  ${row.name}',
                    ),
                  const Divider(height: 24),
                ],
                for (final id in manual)
                  Text(t('CPV 试验物品 $id · 待匹配', 'CPV trial item $id · Pending')),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(t('关闭', 'Close')),
          ),
        ],
      ),
    );

    Widget stat(String label, Object value, {bool warning = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(color: colors.onSurfaceVariant, fontSize: 14),
            ),
          ),
          Text(
            '$value',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: warning ? colors.error : colors.onSurface,
            ),
          ),
        ],
      ),
    );
    Widget labelLine(String label) => Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 5),
      child: Text(
        label,
        style: TextStyle(
          color: colors.onSurfaceVariant,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
    Widget warn(String message) => Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, size: 17, color: colors.error),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 13, color: colors.error),
            ),
          ),
        ],
      ),
    );
    Widget inspector() {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            local
                ? t('预计配发', 'Expected rewards')
                : t('预计全局配发', 'Global estimate'),
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '${preview.count}',
                key: const ValueKey('grant-total'),
                style: TextStyle(
                  fontSize: 36,
                  fontWeight: FontWeight.w700,
                  color: preview.count > 6 ? colors.error : colors.primary,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  t('项 · 已去重', 'items · unique'),
                  style: TextStyle(
                    fontSize: 13,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (local) ...[
            stat(t('继承全局', 'Inherited'), inherited.length),
            stat(t('单星自选', 'Planet picks'), draft.picks.length),
            if (kept.any(index.rows.containsKey))
              stat(
                t('星球原生', 'Native'),
                kept.where(index.rows.containsKey).length,
              ),
            if (types.isNotEmpty)
              stat(t('独立试验', 'Trial picks'), _withRearm(types).length),
            stat(t('已合并重复', 'Duplicates merged'), duplicateCount),
            stat(
              t('预计效果槽', 'Estimated slots'),
              '$mergedSlots / 32',
              warning: mergedSlots > 32,
            ),
          ] else ...[
            stat(
              t('官方正在试用', 'Official trials'),
              known ? permanent.length : '—',
            ),
            stat(
              t('本机保留', 'Kept locally'),
              known ? activeOfficial.length : '—',
            ),
            stat(
              t('本机已停用', 'Muted locally'),
              known ? permanent.intersection(blocked).length : '—',
            ),
            stat(t('自选全局', 'Global picks'), draft.picks.length),
            stat(
              t('全局效果槽', 'Global slots'),
              '$slots / 32',
              warning: slots > 32,
            ),
            if (duplicateCount > 0)
              stat(t('已合并重复', 'Duplicates merged'), duplicateCount),
          ],
          if (stale)
            warn(
              t(
                '已保存的战备已更改。请撤销此草稿，重新核对。',
                'Saved rewards changed. Discard this draft and review the current selection.',
              ),
            ),
          if (invalid)
            warn(
              t(
                '超过容量。每组最多 32 个效果，最多停用 64 项。',
                'Limit exceeded. Up to 32 effects and 64 muted entries.',
              ),
            )
          else if (mergedSlots > 32)
            warn(
              t(
                '合并后超过 32 个效果槽，部分项目可能跳过。',
                'Merged effects exceed 32 slots. Some entries may be skipped.',
              ),
            ),
          if (preview.count > 6)
            warn(
              t(
                '超过 6 项奖励可能导致游戏崩溃，建议减少数量。',
                'More than 6 rewards may cause a crash. Consider fewer items.',
              ),
            ),
          if (!known)
            warn(
              t(
                '暂无活动数据，预计数量未包括官方试用。',
                'Official trials were not read and are excluded from the estimate.',
              ),
            ),
          if (local && target?['enabled'] == false)
            warn(
              t(
                '此方案未启用。这里显示启用后的预计结果。',
                'Plan disabled. This is the estimate if enabled.',
              ),
            ),
          if (local && rewardDrafts[_globalScope]?.dirty == true)
            warn(
              t(
                '全局有未保存的修改。这里只预览已保存的全局项。',
                'A global draft exists. This estimate uses saved global picks.',
              ),
            ),
          if (manual.isNotEmpty)
            warn(
              t(
                '另有 ${manual.length} 个试验物品待匹配。',
                '${manual.length} more trial items await matching.',
              ),
            ),
          if (unverified.isNotEmpty)
            warn('${t("待匹配编号", "Unverified")} #${unverified.join(", #")}'),
          if (pending.isNotEmpty)
            warn('${t("待注册", "Pending")} #${pending.join(", #")}'),
          if (conflicts.isNotEmpty)
            warn('${t("编号冲突", "Conflict")} #${conflicts.join(", #")}'),
          for (final id in permanent.intersection(blocked))
            if (origins.containsKey(index.key(id))) ...[
              labelLine(t('为什么还有${text(id)}？', 'Why is ${text(id)} present?')),
              Text(
                t(
                  '官方 #$id 已停用。${origins[index.key(id)]!.first.title} #${origins[index.key(id)]!.first.id} 仍然提供同一战备。',
                  'Official #$id is muted. ${origins[index.key(id)]!.first.title} #${origins[index.key(id)]!.first.id} still supplies it.',
                ),
                style: const TextStyle(fontSize: 13),
              ),
            ],
          if (origins.isNotEmpty || manual.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: showOrigins,
                icon: const Icon(Icons.layers_outlined, size: 17),
                label: Text(t('查看战备来源', 'View sources')),
              ),
            ),
          const Divider(height: 24),
          if (!local) ...[
            _blockTitle(t('按星球核对', 'Check by planet')),
            const SizedBox(height: 6),
            for (final row in targets)
              Material(
                color: Colors.transparent,
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(
                    '#${row["planet"]}  ${planetName(row["planet"])}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    t(
                      '单星自选 ${_readIds(row["effects"]).where(index.rows.containsKey).length} 项',
                      '${_readIds(row["effects"]).where(index.rows.containsKey).length} local picks',
                    ),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded, size: 17),
                  onTap: () => go(8, planet: row['planet']),
                ),
              ),
            if (targets.isEmpty)
              TextButton(
                onPressed: selectRewardPlanet,
                child: Text(t('选择星球', 'Choose planet')),
              ),
            for (final station in atlas['stations'] ?? [])
              if (station['planetIndex'] is int)
                Text(
                  'DSS · #${station["planetIndex"]} ${planetName(station["planetIndex"])}\n${t("只影响驻留星球。", "Only affects its current planet.")}',
                  style: TextStyle(
                    fontSize: 13,
                    color: colors.onSurfaceVariant,
                  ),
                ),
          ] else ...[
            _blockTitle(t('本星球其他来源', 'Other sources')),
            const SizedBox(height: 8),
            for (final v in origins.values.expand((x) => x))
              if (!{official, custom, localLabel}.contains(v.title))
                Text(
                  '${v.title} · ${originLabel(v.id, trial: v.trial)} · ${v.name}',
                  style: const TextStyle(fontSize: 13),
                ),
            TextButton.icon(
              onPressed: () => go(6, planet: planet),
              icon: const Icon(Icons.science_outlined, size: 16),
              label: Text(t('查看独立试验', 'Open trials')),
            ),
            TextButton.icon(
              onPressed: openAtlas,
              icon: const Icon(Icons.public, size: 16),
              label: Text(t('返回星图', 'Back to map')),
            ),
          ],
          const Divider(height: 24),
          Text(
            deliveryLabel,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Text(
            galaxy['preRegister'] == false
                ? t(
                    '预注册已关闭。新扩展需重新进入游戏。',
                    'Preregistration off. Restart to load new extras.',
                  )
                : t(
                    '目录注册就绪后，可在局间切换。',
                    'Swap between missions after registration.',
                  ),
            style: TextStyle(color: colors.onSurfaceVariant, fontSize: 13),
          ),
          TextButton(
            onPressed: sourceSheet,
            child: Text(t('查看数据来源', 'View data source')),
          ),
        ],
      );
    }

    Widget entry(
      int id,
      String source, {
      bool owned = false,
      bool toggle = false,
    }) {
      final off = toggle && blocked.contains(id);
      final row = index.rows[id];
      final title = Text(
        text(id),
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      );
      return ListTile(
        key: ValueKey(
          '${toggle
              ? "official"
              : owned
              ? "chosen"
              : "inherited"}-$id',
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        leading: Container(
          width: 35,
          height: 35,
          decoration: BoxDecoration(
            color: (off ? colors.outline : colors.primary).withValues(
              alpha: .10,
            ),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(
            toggle
                ? Icons.campaign_outlined
                : owned
                ? Icons.card_giftcard_outlined
                : Icons.layers_outlined,
            size: 20,
            color: off ? colors.onSurfaceVariant : colors.primary,
          ),
        ),
        title: row == null
            ? title
            : _grantTitle(context, _GrantKind.of(row), en, title),
        subtitle: Text(
          [
            source,
            '#$id',
            if (row != null &&
                row['archived'] == true &&
                row['sourceIds'] is List)
              _grantOriginal(row, en),
            if (off) t('已停用', 'Muted'),
          ].join('  ·  '),
          style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
        ),
        trailing: toggle
            ? Switch.adaptive(
                value: !off,
                onChanged: working || stale
                    ? null
                    : (value) => switchOfficial(id, value),
              )
            : owned
            ? IconButton(
                tooltip: t('移除', 'Remove'),
                icon: const Icon(Icons.remove_circle_outline_rounded, size: 19),
                onPressed: working || stale
                    ? null
                    : () => update(() => draft.picks.remove(id)),
              )
            : Text(
                t('继承', 'Inherited'),
                style: TextStyle(color: colors.primary, fontSize: 13),
              ),
        onTap: toggle && !working && !stale
            ? () => switchOfficial(id, off)
            : null,
      );
    }

    Widget table(List<Widget> items, String empty) => Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        border: Border.all(color: colors.outlineVariant.withValues(alpha: .7)),
        borderRadius: BorderRadius.circular(13),
      ),
      child: Material(
        color: colors.surface,
        child: items.isEmpty
            ? Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  empty,
                  style: TextStyle(
                    fontSize: 14,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              )
            : Column(
                children: [
                  for (final (i, item) in items.indexed) ...[
                    if (i > 0)
                      Divider(
                        height: 1,
                        indent: 12,
                        endIndent: 12,
                        color: colors.outlineVariant.withValues(alpha: .6),
                      ),
                    item,
                  ],
                ],
              ),
      ),
    );
    Widget content(bool narrow) => SingleChildScrollView(
      key: PageStorageKey('reward-body-$scope'),
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!local) ...[
            _blockTitle(
              t(
                '官方试用 · ${known ? permanent.length : "—"}',
                'Official trials · ${known ? permanent.length : "—"}',
              ),
              action: TextButton(
                onPressed:
                    activeOfficial.length == permanent.length ||
                        working ||
                        stale
                    ? null
                    : () => update(() => draft.blocked.removeAll(permanent)),
                child: Text(t('全部恢复', 'Restore all')),
              ),
            ),
            table(
              [for (final id in permanent) entry(id, official, toggle: true)],
              known
                  ? t('当前快照没有官方全局试用。', 'No official trials in this snapshot.')
                  : t('暂无活动数据。连接后读取战况。', 'Connect to read events.'),
            ),
          ] else ...[
            _blockTitle(
              t(
                '来自全局 · ${inherited.length}',
                'Inherited · ${inherited.length}',
              ),
              action: TextButton(
                onPressed: () => go(8),
                child: Text(t('查看全局来源', 'View global')),
              ),
            ),
            table([
              for (final (name, id) in inherited.values) entry(id, name),
            ], t('本星球没有继承的奖励。', 'No inherited grants here.')),
          ],
          const SizedBox(height: 16),
          _blockTitle(
            local
                ? t(
                    '本星球自选 · ${draft.picks.length}',
                    'Planet picks · ${draft.picks.length}',
                  )
                : t(
                    '自选全局 · ${draft.picks.length}',
                    'Global picks · ${draft.picks.length}',
                  ),
            action: TextButton.icon(
              key: const ValueKey('add-reward'),
              onPressed: working || stale ? null : pick,
              icon: const Icon(Icons.add, size: 18),
              label: Text(
                local
                    ? t('添加单星战备', 'Add planet picks')
                    : t('添加全局战备', 'Add global picks'),
              ),
            ),
          ),
          table(
            [
              for (final id in draft.picks)
                entry(id, local ? localLabel : custom, owned: true),
            ],
            local
                ? t(
                    '尚未添加单星战备。已继承的奖励仍保留。',
                    'No planet picks. Inherited rewards are kept.',
                  )
                : t(
                    '还没有自选全局战备。使用「全部覆盖」的星球也会继承。',
                    'No global picks. Even Replace all planets inherit them.',
                  ),
          ),
          if (!local && draft.blocked.difference(permanent).isNotEmpty) ...[
            const SizedBox(height: 20),
            _blockTitle(t('其他已停用奖励', 'Other muted grants')),
            table([
              for (final id in draft.blocked.difference(permanent))
                entry(id, t('历史或局部活动', 'Previous or regional'), toggle: true),
            ], ''),
          ],
          if (local &&
              target?['atlas']?['blocked'] != null &&
              planetBlock.any(index.rows.containsKey))
            TextButton(
              onPressed: () => edit(target!, initialTab: 5),
              child: Text(t('检查本星球的额外屏蔽项', 'Review planet exclusions')),
            ),
          if (narrow) ...[const Divider(height: 24), inspector()],
        ],
      ),
    );

    final toggle = _SegmentStrip(
      labels: [t('全局', 'Global'), t('单星', 'Planet')],
      index: local ? 1 : 0,
      onSelect: (i) => go(8, local: i == 1),
    );
    final header = Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.spaceBetween,
      children: [
        Text(
          t('奖励战备', 'Rewards'),
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
        ),
        toggle,
      ],
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): save,
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            go(local ? 0 : 7),
      },
      child: Focus(
        autofocus: true,
        child: LayoutBuilder(
          builder: (context, box) {
            final narrow =
                box.maxWidth <
                790 * MediaQuery.textScalerOf(context).scale(1).clamp(1, 1.15);
            final rail = (box.maxWidth * .30).clamp(265.0, 335.0);
            final footer = Wrap(
              spacing: 8,
              runSpacing: 5,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.end,
              children: [
                if (draft.dirty) ...[
                  TextButton(
                    onPressed: review,
                    child: Text(
                      t(
                        '查看 ${draft.changes} 项修改',
                        'Review ${draft.changes} changes',
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: t('撤销修改', 'Discard'),
                    onPressed: working ? null : reset,
                    icon: const Icon(Icons.undo_rounded, size: 19),
                  ),
                ] else
                  Text(
                    local
                        ? t('本页只改 #$scope', 'Only #$scope')
                        : t('没有待保存的改动', 'No unsaved changes'),
                    style: TextStyle(
                      color: colors.onSurfaceVariant,
                      fontSize: 13,
                    ),
                  ),
                FilledButton(
                  key: const ValueKey('save-rewards'),
                  onPressed: canSave ? save : null,
                  child: Text(
                    local
                        ? t('保存单星战备', 'Save planet')
                        : t('保存全局设置', 'Save global'),
                  ),
                ),
              ],
            );
            return Material(
              color: dark
                  ? colors.surfaceContainer
                  : colors.surfaceContainerLowest,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
                side: BorderSide(
                  color: colors.outlineVariant.withValues(alpha: .62),
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        narrow ? 16 : 24,
                        18,
                        narrow ? 16 : 24,
                        14,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          header,
                          const SizedBox(height: 6),
                          if (local)
                            Wrap(
                              spacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                OutlinedButton.icon(
                                  key: const ValueKey('choose-grant-planet'),
                                  onPressed: selectRewardPlanet,
                                  icon: const Icon(
                                    Icons.arrow_drop_down_rounded,
                                    size: 20,
                                  ),
                                  iconAlignment: IconAlignment.end,
                                  label: Text(
                                    planet == null
                                        ? t('选择星球', 'Choose planet')
                                        : '#$planet  ${planetName(scope)}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Text(
                                  replaced
                                      ? t(
                                          '全部覆盖 · 继承全局奖励',
                                          'Replace all · Inherits global rewards',
                                        )
                                      : t(
                                          '追加 · 继承全局奖励',
                                          'Append · Inherits global rewards',
                                        ),
                                  style: TextStyle(
                                    color: colors.onSurfaceVariant,
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            )
                          else
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    '${t("本机所有星球", "All local planets")}  ·  $sourceText',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: colors.onSurfaceVariant,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                                IconButton(
                                  onPressed: sourceSheet,
                                  tooltip: t('查看数据来源', 'View data source'),
                                  icon: const Icon(
                                    Icons.info_outline,
                                    size: 18,
                                  ),
                                ),
                              ],
                            ),
                          if (narrow)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 5),
                              child: Text(
                                t(
                                  '预计 ${preview.count} 项  ·  合并重复 $duplicateCount 项',
                                  '${preview.count} expected  ·  $duplicateCount duplicates',
                                ),
                                style: TextStyle(
                                  color: preview.count > 6
                                      ? colors.error
                                      : colors.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          const SizedBox(height: 4),
                          const Divider(height: 1),
                          const SizedBox(height: 8),
                          if (local && planet == null)
                            Expanded(
                              child: Center(
                                child: Text(
                                  t('没有可选择的星球', 'No planets available'),
                                ),
                              ),
                            )
                          else
                            Expanded(child: content(narrow)),
                          const Divider(height: 16),
                          footer,
                        ],
                      ),
                    ),
                  ),
                  if (!narrow) ...[
                    const VerticalDivider(width: 1),
                    SizedBox(
                      width: rail,
                      child: ColoredBox(
                        color: dark
                            ? colors.surface
                            : colors.surfaceContainerLow,
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(20),
                          child: inspector(),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _PickRewards extends StatefulWidget {
  const _PickRewards({
    required this.en,
    required this.index,
    required this.local,
    required this.selected,
    required this.disabled,
    required this.capacity,
  });
  final bool en, local;
  final _RewardIndex index;
  final Set<int> selected, disabled;
  final int capacity;
  @override
  State<_PickRewards> createState() => _PickRewardsState();
}

class _PickRewardsState extends State<_PickRewards> {
  late final picked = {...widget.selected};
  String q = '';
  int filter = 0;
  String t(String zh, String en) => widget.en ? en : zh;
  @override
  Widget build(BuildContext context) {
    final needle = q.toLowerCase().trim();
    final index = widget.index;
    final matchesList = index.rows.entries.where((e) {
      final kind = _GrantKind.of(e.value);
      if (filter == 1 && kind == _GrantKind.official) return false;
      if (filter == 2 && kind != _GrantKind.official) return false;
      if (filter == 3 && !picked.contains(e.key)) return false;
      if (filter == 4 && e.value['archived'] != true) return false;
      return index.matchesGrant(e.key, needle);
    }).toList();
    return AlertDialog(
      title: Text(
        widget.local
            ? t('添加单星战备', 'Planet picks')
            : t('添加全局战备', 'Global picks'),
      ),
      content: SizedBox(
        width: 570,
        height: 495,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('reward-search'),
              autofocus: true,
              decoration: InputDecoration(
                hintText: t(
                  '搜名称、#编号、MixID 或来源（官方 / CPV）',
                  'Name, #ID, MixID, Official or CPV',
                ),
                prefixIcon: const Icon(Icons.search_rounded),
              ),
              onChanged: (s) => setState(() => q = s),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (i, name) in [
                  t('全部', 'All'),
                  t('CPV 扩展', 'CPV extras'),
                  _GrantKind.official.label(widget.en),
                  t('已选', 'Selected'),
                  if (index.rows.values.any((r) => r['archived'] == true))
                    t('永久归档', 'Archive'),
                ].indexed)
                  ChoiceChip(
                    label: Text(name),
                    selected: filter == i,
                    showCheckmark: false,
                    onSelected: (_) => setState(() => filter = i),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              t(
                '同一 MixID 只选一个编号。已选 ${picked.length} / ${widget.capacity}。',
                'One ID per MixID. Selected ${picked.length} / ${widget.capacity}.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const Divider(),
            Expanded(
              child: matchesList.isEmpty
                  ? Center(child: Text(t('没有匹配的战备', 'No matching grants')))
                  : ListView.builder(
                      key: ValueKey((filter, needle)),
                      itemCount: matchesList.length,
                      itemBuilder: (context, i) {
                        final entry = matchesList[i],
                            id = entry.key,
                            row = entry.value;
                        final old = picked
                            .where((p) => index.key(p) == index.key(id))
                            .firstOrNull;
                        final off = widget.disabled.contains(id);
                        final disabled =
                            off ||
                            (old == null && picked.length >= widget.capacity);
                        return CheckboxListTile(
                          key: ValueKey('pick-reward-$id'),
                          value: picked.contains(id),
                          title: _grantTitle(
                            context,
                            _GrantKind.of(row),
                            widget.en,
                            Text(_grantName(row, widget.en)),
                          ),
                          subtitle: Text(
                            [
                              '#$id',
                              if (row['archived'] == true)
                                ..._archiveDetails(row, widget.en)
                              else if ((row['uses'] ?? 0) > 0)
                                t('${row["uses"]} 次', '${row["uses"]} uses'),
                              if (index.mix(id) != null)
                                'MixID ${index.mix(id)}',
                              if (old != null && old != id)
                                t('将替换 #$old', 'Replaces #$old'),
                              if (off)
                                t(
                                  '已停用，请先恢复原编号。',
                                  'Restore this ID before adding.',
                                ),
                              if (row['catalogMissing'] == true)
                                t('待匹配', 'Unverified'),
                            ].join('  ·  '),
                          ),
                          onChanged: disabled
                              ? null
                              : (value) => setState(() {
                                  if (value == true) {
                                    index.choose(picked, id);
                                  } else {
                                    picked.remove(id);
                                  }
                                }),
                        );
                      },
                    ),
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
          onPressed: () => Navigator.pop(context, picked),
          child: Text(t('应用选择', 'Apply picks')),
        ),
      ],
    );
  }
}
