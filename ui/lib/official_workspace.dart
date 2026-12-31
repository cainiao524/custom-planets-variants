part of 'main.dart';

String _snapshotTime(dynamic raw) {
  if (raw is! num || raw <= 0 || raw > 8640000000000) return '—';
  return DateTime.fromMillisecondsSinceEpoch(
    (raw * 1000).round(),
  ).toString().split('.').first;
}

String _idsText(dynamic items) =>
    (items as List? ?? []).map((n) => '#$n').join('  ');

extension _OfficialWorkspace on _CpvAppState {
  Future<void> readEffectTexts({bool manual = false}) async {
    if (!mounted ||
        closing != null ||
        textReader != null ||
        textReport == null) {
      return;
    }
    final reader = EffectTextReader();
    textReader = reader;
    textError = null;
    notifySync();
    try {
      final download = await reader.fetch(
        etag: manual ? '' : textReport?['etag'] ?? '',
      );
      if (!mounted || closing != null) return;
      if (download.raw != null) {
        final res = await widget.core.call('sync_effect_texts', {
          'remote': download.raw,
          'etag': download.etag,
        });
        if (!mounted || closing != null) return;
        final catalog = res['catalog'] as Map;
        redraw(() {
          textReport = Json.from(catalog['effectTexts']);
          effectCatalog.value = _CpvAppState.effectRows(catalog);
        });
      }
      textChecked = DateTime.now();
      Diagnostics.record('effect_texts', {
        'result': download.raw == null ? 'current' : 'checked',
        'matched': textReport?['matched'],
        'updatedRows': textReport?['updatedRows'],
        'mismatched': textReport?['mismatched'],
      });
    } catch (e) {
      final network = e is IOException || e is TimeoutException;
      textError = network
          ? t(
              '文案仓库暂时无法连接，继续使用本地资料。',
              'Text repository unavailable. Local text retained.',
            )
          : t(
              '仓库文案未通过校验，继续使用本地资料。',
              'Invalid repository text. Local text retained.',
            );
      Diagnostics.record('effect_texts', {
        'error': network ? 'network' : 'data',
      });
    } finally {
      reader.close();
      textReader = null;
      if (mounted && closing == null) {
        notifySync();
        if (manual) note(textError ?? textStatus);
      }
    }
  }

  String get textStatus {
    final r = textReport!;
    if (textReader != null) return t('正在读取仓库文案…', 'Fetching text…');
    if (r['revision'] == null) {
      return t('使用内置名称与说明', 'Using built-in names and descriptions');
    }
    final count = r['matched'],
        updated = r['updatedRows'],
        skipped = r['mismatched'];
    final checked = textChecked?.toString().split('.').first;
    final when = checked == null
        ? t(
            '缓存 ${_snapshotTime(r["updated"])}',
            'Cached ${_snapshotTime(r["updated"])}',
          )
        : t('上次核对 $checked', 'Checked $checked');
    return t(
      '匹配 $count 条 · 文案更新 $updated 条 · 定义不符 $skipped 条 · $when',
      '$count matched · $updated updated · $skipped mismatches · $when',
    );
  }

  int get syncMinutes => (settings['officialMinutes'] as int?) ?? 30;
  void scheduleOfficial({bool startup = false}) {
    startupCatalog?.cancel();
    if (!widget.nativeWindow || closing != null || syncMinutes == 0) return;
    startupCatalog = Timer(
      startup
          ? const Duration(milliseconds: 1450)
          : Duration(minutes: syncMinutes),
      () {
        if (mounted && closing == null) unawaited(syncOfficial(manual: false));
      },
    );
  }

  void notifySync() {
    if (mounted && closing == null) syncRevision.value++;
  }

  Future<void> syncOfficial({required bool manual}) async {
    if (refreshingEffects || closing != null || !mounted) return;
    startupCatalog?.cancel();
    redraw(() {
      refreshingEffects = true;
      syncError = null;
    });
    notifySync();
    // Fetch independently so an outage on either service never blocks the other.
    if (widget.nativeWindow && textReport != null) {
      unawaited(readEffectTexts());
    }
    try {
      final client = OfficialClient(lookup: widget.officialLookup);
      syncClient = client;
      final data = await client.fetch();
      if (!mounted || closing != null) return;
      final res = await widget.core.call('official_sync', data);
      if (!mounted || closing != null) return;
      final catalog = res['catalog'] as Map;
      final updated = _CpvAppState.effectRows(catalog);
      final report = Json.from(res['report']);
      final latest = report['history'].first;
      final delta = latest['delta'];
      redraw(() {
        syncReport = report;
        atlas = Json.from(res['atlas']);
        if (catalog['effectTexts'] is Map) {
          textReport = Json.from(catalog['effectTexts']);
        }
        effectCatalog.value = updated;
        planetCatalog.value = _CpvAppState.rows(catalog['planets']);
      });
      final changed =
          delta != null &&
          (['added', 'removed', 'changed'].any((k) => delta[k].isNotEmpty) ||
              delta['links'] == true);
      if (manual || changed) {
        final suffix = delta == null
            ? ''
            : '   +${delta["added"].length}   −${delta["removed"].length}   Δ${delta["changed"].length}';
        note(
          t(
            '官方同步完成 · ${latest["effects"]} 条定义$suffix',
            'Synced ${latest["effects"]} official definitions$suffix',
          ),
        );
      }
    } catch (e) {
      if (!mounted || closing != null) return;
      final detail = e is TimeoutException
          ? t('连接超时', 'Timeout')
          : e is HandshakeException
          ? t('证书验证失败', 'TLS verification failed')
          : e is SocketException
          ? t('无法连接', 'Connection failed')
          : e is HttpException
          ? e.message
          : e.toString().split('\n').first;
      redraw(
        () => syncError = t(
          '同步失败，保留上次有效数据 · $detail',
          'Sync failed. Previous data kept · $detail',
        ),
      );
      if (manual) note(syncError!);
    } finally {
      syncClient = null;
      if (mounted && closing == null) {
        redraw(() => refreshingEffects = false);
        notifySync();
        scheduleOfficial();
        // The archive can still be reached if the game data service is offline.
        if (widget.nativeWindow && atlas['grantArchive'] is Map) {
          unawaited(readPublicGrants());
        }
      }
    }
  }

  Future<void> showSync() async {
    final anchor = overlayCtx;
    final rev = syncRevision.value;
    try {
      final next = await widget.core.call('official_history');
      if (mounted && rev == syncRevision.value && next is Map) {
        syncReport = Json.from(next);
      }
    } catch (_) {}
    if (!mounted || closing != null) return;
    if (!anchor.mounted) return;
    await showDialog<void>(
      context: anchor,
      builder: (ctx) => ValueListenableBuilder<int>(
        valueListenable: syncRevision,
        builder: (context, _, child) {
          final items = _CpvAppState.rows(syncReport['history'] ?? []);
          final latest = items.firstOrNull;
          final missingTexts = textReport?['missing'] as List? ?? const [];
          final color = Theme.of(context).colorScheme;
          final unknown = effects
              .where(
                (e) =>
                    e['catalogMissing'] != true &&
                    (e['name'].toString().startsWith('未确认效果') ||
                        e['name'].toString().contains('战备待识别')),
              )
              .map((e) => e['id'])
              .toList();
          return AlertDialog(
            title: Text(t('官方同步与历史', 'Official sync & history')),
            content: SizedBox(
              width: 680,
              height: 495,
              child: ListView(
                children: [
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FilledButton.icon(
                        onPressed: refreshingEffects ? null : refreshEffects,
                        icon: const Icon(Icons.sync_rounded, size: 18),
                        label: Text(
                          refreshingEffects
                              ? t('正在同步…', 'Syncing…')
                              : t('立即同步', 'Sync now'),
                        ),
                      ),
                      DropdownButton<int>(
                        value: syncMinutes,
                        items: [
                          for (final v in [0, 10, 30, 60, 120])
                            DropdownMenuItem(
                              value: v,
                              child: Text(
                                v == 0
                                    ? t('仅手动', 'Manual only')
                                    : t(
                                        '启动时及每 $v 分钟',
                                        'On startup and every $v min',
                                      ),
                              ),
                            ),
                        ],
                        onChanged: (v) async {
                          if (v == null) return;
                          await setting({'officialMinutes': v});
                          if (!mounted) return;
                          scheduleOfficial();
                          notifySync();
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (atlas['grantArchive'] is Map) publicArchivePanel(context),
                  if (textReport != null) ...[
                    Wrap(
                      spacing: 10,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          t('普通词条名称与说明', 'Effect names and descriptions'),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        TextButton.icon(
                          key: const ValueKey('effect-text-sync'),
                          onPressed: textReader != null
                              ? null
                              : () => readEffectTexts(manual: true),
                          icon: const Icon(
                            Icons.cloud_download_outlined,
                            size: 18,
                          ),
                          label: Text(t('刷新词条文案', 'Refresh text')),
                        ),
                      ],
                    ),
                    Text(
                      textStatus,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (missingTexts.isNotEmpty)
                      Text(
                        '${t("仓库缺项，沿用本地资料", "Missing in repository, local text retained")} · ${_idsText(missingTexts.take(12).toList())}${missingTexts.length > 12 ? " …" : ""}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    if (textError != null)
                      Text(textError!, style: TextStyle(color: color.error)),
                    const SizedBox(height: 10),
                  ],
                  if (refreshingEffects) const LinearProgressIndicator(),
                  if (syncError != null)
                    Text(syncError!, style: TextStyle(color: color.error)),
                  if (latest == null)
                    Text(
                      t(
                        '尚无公开快照。同步失败时保留原目录。',
                        'No public snapshots yet. Failed requests keep existing data.',
                      ),
                    )
                  else ...[
                    Text(
                      t(
                        '官方公开数据 · ${_snapshotTime(latest["updated"])}',
                        'Public data · ${_snapshotTime(latest["updated"])}',
                      ),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      t(
                        '战局 ${latest["warId"]} / 布局 ${latest["layoutVersion"]}　${latest["effects"]} 条定义　${latest["planets"]} 颗星球　${latest["links"]} 对许可',
                        'War ${latest["warId"]} / layout ${latest["layoutVersion"]}  ·  ${latest["effects"]} effects  ·  ${latest["planets"]} planets  ·  ${latest["links"]} links',
                      ),
                    ),
                    Text(
                      '${t('事件词条', 'Event effects')}  ${_idsText(latest['eventEffects']).isEmpty ? '—' : _idsText(latest['eventEffects'])}',
                    ),
                  ],
                  if (latest != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () =>
                            inspectSnapshot(latest, experiment: true),
                        icon: const Icon(Icons.science_outlined, size: 18),
                        label: Text(t('离线词条实验', 'Offline effect lab')),
                      ),
                    ),
                  const Divider(height: 24),
                  Text(
                    t(
                      '游戏实收 · 目录 ${_snapshotTime(syncReport["gameUpdated"])}　事件 ${_snapshotTime(syncReport["gameEventsUpdated"])}',
                      'Game capture · catalog ${_snapshotTime(syncReport["gameUpdated"])}   events ${_snapshotTime(syncReport["gameEventsUpdated"])}',
                    ),
                  ),
                  Text(
                    '${t('事件词条', 'Event effects')}  ${_idsText(syncReport['gameEventEffects']).isEmpty ? '—' : _idsText(syncReport['gameEventEffects'])}',
                  ),
                  if (unknown.isNotEmpty)
                    SelectableText(
                      '${t('名称待识别', 'Unresolved names')}  ${_idsText(unknown)}',
                    ),
                  const SizedBox(height: 8),
                  Text(
                    t(
                      '仅查询官方公开目录，域名指向回环时使用 Google 公共 DNS 并校验 HTTPS。预览取较新的记录，不改已保存方案。实际应用仍以游戏本次收到的目录为准。',
                      'Public data only. Uses Google DNS for loopback entries and verifies HTTPS. Previews use the newer record. Saved plans stay intact. Only the current game catalog controls application.',
                    ),
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const Divider(height: 26),
                  Text(
                    t(
                      '最近 12 份变化快照 · 点击查看',
                      'Last 12 distinct snapshots · select to inspect',
                    ),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  for (final entry in items)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '${_snapshotTime(entry["updated"])}  ·  ${entry["effects"]} ${t('条', 'effects')}',
                      ),
                      subtitle: Text(deltaSummary(entry['delta'])),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => inspectSnapshot(entry),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(t('关闭', 'Close')),
              ),
            ],
          );
        },
      ),
    );
  }

  String deltaSummary(dynamic delta) {
    if (delta == null) return t('基线快照', 'Baseline');
    final count = delta['planets'].length;
    return [
      '+${delta["added"].length}   −${delta["removed"].length}   Δ${delta["changed"].length}',
      t('$count 颗星球变化', '$count planets changed'),
      if (delta['events'] == true) t('事件', 'Events'),
      if (delta['stations'] == true) 'DSS',
      if (delta['links'] == true) t('许可', 'Permits'),
      if (delta['layout'] == true) t('布局', 'Layout'),
    ].join('  ·  ');
  }

  Future<void> inspectSnapshot(Json entry, {bool experiment = false}) async {
    final anchor = overlayCtx;
    try {
      final data = await widget.core.call('official_snapshot', {
        'updated': entry['updated'],
      });
      if (!mounted) return;
      if (!anchor.mounted) return;
      final canExport = (data['definitions'] as List? ?? []).isNotEmpty;
      if (experiment) {
        if (!canExport) {
          note(t('请先重新同步完整词条。', 'Sync complete definitions first.'));
          return;
        }
        await showDialog<void>(
          context: anchor,
          builder: (_) =>
              EffectExperimentDialog(snapshot: Json.from(data), en: en),
        );
        return;
      }
      final delta = entry['delta'];
      final names = {for (final p in planets) p['id']: recordName(p, en)};
      String ids(dynamic raw) => _idsText(raw).isEmpty ? '—' : _idsText(raw);
      final details = <String>[
        deltaSummary(delta),
        if (delta != null) ...[
          '${t('新增', 'Added')}   ${ids(delta['added'])}',
          '${t('撤下', 'Removed')}   ${ids(delta['removed'])}',
          '${t('定义变化', 'Changed')}   ${ids(delta['changed'])}',
          for (final p in delta['planets'])
            '#${p["index"]}  ${names[p["index"]] ?? ""}   ${ids(p["before"])} → ${ids(p["after"])}',
        ],
        '\n${t('事件与空间站', 'Events & stations')}',
        for (final e in data['events'])
          if (e['effectIds'].isNotEmpty)
            '${e['planetIndices'].isEmpty ? t('全局', 'Global') : ids(e['planetIndices'])}   →   ${ids(e['effectIds'])}',
        for (final e in data['stations'])
          'DSS #${e["planetIndex"]} → ${ids(e["activeEffectIds"])}',
        '\n${t('星球原生词条', 'Native planet effects')}',
        for (final p in data['planets'])
          if (p['originalEffects'].isNotEmpty)
            '#${p["index"]}  ${names[p["index"]] ?? ""}   ${ids(p["originalEffects"])}',
        '\n${t('全部定义 · 类型 / 战备 MixID', 'Definitions · type / MixID')}',
        for (final e in data['effects'])
          '#${e["id"]}    Type ${e["effectType"]}    ${e["stratagemMixId"] ?? ""}',
      ];
      if (!anchor.mounted) return;
      await showDialog<void>(
        context: anchor,
        builder: (ctx) => AlertDialog(
          title: Text(_snapshotTime(entry['updated'])),
          content: SizedBox(
            width: 620,
            height: 460,
            child: SelectionArea(
              child: ListView.builder(
                itemCount: details.length,
                itemBuilder: (_, i) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(details[i]),
                ),
              ),
            ),
          ),
          actions: [
            if (canExport)
              TextButton(
                onPressed: () => showDialog<void>(
                  context: ctx,
                  builder: (_) =>
                      EffectExperimentDialog(snapshot: Json.from(data), en: en),
                ),
                child: Text(t('离线词条实验', 'Offline effect lab')),
              ),
            TextButton(
              onPressed: () async {
                try {
                  if (await _saveLabFile(
                        Json.from(data),
                        'CPV-snapshot.json',
                      ) &&
                      mounted) {
                    note(t('已导出官方快照。', 'Snapshot exported.'));
                  }
                } catch (_) {
                  if (mounted) note(t('无法导出快照。', 'Snapshot export failed.'));
                }
              },
              child: Text(t('导出快照', 'Export snapshot')),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(t('返回', 'Back')),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) note(e);
    }
  }
}
