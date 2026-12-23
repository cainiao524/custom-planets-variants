part of 'main.dart';

List<String> _archiveDetails(Json row, bool en) => [
  en ? 'Archived' : '永久归档',
  if (row['sourceIds'] is List)
    '${en ? "From" : "原"} ${_idsText(row['sourceIds'])}',
  if ((row['uses'] ?? 0) > 0) en ? '${row["uses"]} uses' : '${row["uses"]} 次',
  if (row['inCatalog'] == false) en ? 'Off catalog' : '已撤下',
  if (row['itemId'] == null) en ? 'Needs matching item' : '待匹配物品',
];

extension _GrantWorkspace on _CpvAppState {
  Future<void> readPublicGrants({bool manual = false}) async {
    if (!mounted ||
        closing != null ||
        !widget.nativeWindow ||
        atlas['grantArchive'] is! Map ||
        readingArchive) {
      return;
    }
    final reader = GrantReader();
    archiveReader = reader;
    readingArchive = true;
    archiveError = null;
    notifySync();
    try {
      final raw = await reader.fetch();
      if (!mounted || closing != null) return;
      final result = Json.from(
        await widget.core.call('merge_grant_archive', {'remote': raw}),
      );
      if (!mounted || closing != null) return;
      redraw(() => atlas = {...atlas, 'grantArchive': result['view']});
      archiveChanged = result['changed'] == true;
      archiveUpdated = DateTime.now();
      Diagnostics.record('public_archive', {
        'result': archiveChanged ? 'merged' : 'current',
      });
    } catch (error) {
      final offline = error is IOException || error is TimeoutException;
      archiveError = offline
          ? t(
              '无法下载公开归档，保留本机记录。',
              'Download unavailable. Local records retained.',
            )
          : t(
              '归档格式或编号有冲突，保留本机记录。',
              'Archive conflict or invalid data. Local records retained.',
            );
      Diagnostics.record('public_archive', {
        'error': offline ? 'network' : 'data',
      });
    } finally {
      reader.close();
      archiveReader = null;
      readingArchive = false;
      if (mounted && closing == null) {
        notifySync();
        if (manual) note(_archiveStatus);
      }
    }
  }

  String get _archiveStatus {
    if (readingArchive) return t('正在读取公开归档…', 'Fetching public archive…');
    if (archiveError != null) return archiveError!;
    final at = archiveUpdated;
    if (at == null) return t('使用本地归档', 'Using local archive');
    final label = archiveChanged
        ? t('已补全本机记录', 'Local records updated')
        : t('公开归档已核对', 'Public archive checked');
    return '$label · ${at.toString().split(".").first}';
  }

  Future<void> showPublicGrants() async {
    var query = '';
    var filter = 'all';
    bool deployed(Json e) => (e['deployments'] as List? ?? []).any(
      (d) => d['global'] == true || (d['planets'] as List).isNotEmpty,
    );
    await showDialog<void>(
      context: overlayCtx,
      builder: (dialog) => StatefulBuilder(
        builder: (context, change) => ValueListenableBuilder<int>(
          valueListenable: syncRevision,
          builder: (context, _, child) {
            final archive = atlas['grantArchive'] as Map;
            final names = {for (final p in planets) p['id']: recordName(p, en)};
            final needle = query
                .trim()
                .toLowerCase()
                .replaceAll('禿鷲', '秃鹫')
                .replaceAll('熱狗', '热狗');
            final choices = {
              'all': t('全部', 'All'),
              'buzzard': t('秃鹫', 'Buzzard'),
              'active': t('配发中', 'Active'),
              'retired': t('已撤下', 'Retired'),
            };
            final filtered =
                _CpvAppState.rows(archive['entries']).where((e) {
                  if (filter == 'buzzard' &&
                      e['family'] != 'buzzard' &&
                      !matches(e, '秃鹫') &&
                      !matches(e, 'buzzard')) {
                    return false;
                  }
                  if (filter == 'active' && !deployed(e)) return false;
                  if (filter == 'retired' && e['inCatalog'] != false) {
                    return false;
                  }
                  if (needle.startsWith('#')) {
                    return _archiveMatches(e, needle) ||
                        e['id'] == int.tryParse(needle.substring(1));
                  }
                  return matches(e, needle) ||
                      _archiveMatches(e, needle) ||
                      e['mixId'].toString() == needle;
                }).toList()..sort((a, b) {
                  if (deployed(a) != deployed(b)) return deployed(a) ? -1 : 1;
                  return (b['sourceIds'] as List).last.compareTo(
                        (a['sourceIds'] as List).last,
                      )
                      as int;
                });
            final colors = Theme.of(context).colorScheme;
            return AlertDialog(
              title: Text(t('官方配发与永久归档', 'Official grants and archive')),
              content: SizedBox(
                width: 690,
                height: 526,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 10,
                      runSpacing: 4,
                      children: [
                        Text(
                          archive['updated'] == null
                              ? t('尚未同步，当前显示本地归档', 'Local archive only')
                              : '${t("官方快照", "Public snapshot")} · ${_snapshotTime(archive["updated"])}',
                        ),
                        TextButton.icon(
                          onPressed: refreshingEffects || !widget.nativeWindow
                              ? null
                              : refreshEffects,
                          icon: const Icon(Icons.sync_rounded, size: 18),
                          label: Text(
                            refreshingEffects
                                ? t('同步中', 'Syncing')
                                : t('立即同步', 'Sync now'),
                          ),
                        ),
                      ],
                    ),
                    if (syncError != null)
                      Text(
                        syncError!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: colors.error),
                      ),
                    const SizedBox(height: 6),
                    TextField(
                      key: const ValueKey('archive-search'),
                      decoration: InputDecoration(
                        isDense: true,
                        prefixIcon: const Icon(Icons.search),
                        hintText: t(
                          '搜索战备名称、官方编号、本地编号或 MixID',
                          'Search grant, official ID, local ID or MixID',
                        ),
                      ),
                      onChanged: (s) => change(() => query = s),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final label in choices.entries)
                          ChoiceChip(
                            key: ValueKey('archive-filter-${label.key}'),
                            label: Text(label.value),
                            selected: filter == label.key,
                            onSelected: (_) => change(() => filter = label.key),
                            showCheckmark: false,
                            visualDensity: VisualDensity.compact,
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Expanded(
                      child: filtered.isEmpty
                          ? Center(
                              child: Text(t('没有匹配的战备', 'No matching grants')),
                            )
                          : ListView.separated(
                              key: ValueKey((filter, query)),
                              itemCount: filtered.length,
                              separatorBuilder: (context, i) =>
                                  const Divider(height: 1),
                              itemBuilder: (context, i) {
                                final e = filtered[i];
                                final deployedIds = <int>{};
                                final lines = <String>[];
                                for (final d
                                    in e['deployments'] as List? ?? []) {
                                  deployedIds.add(d['id'] as int);
                                  final locations = [
                                    for (final n in d['planets'])
                                      '${names[n] ?? ""} #$n',
                                  ];
                                  final scope = d['global'] == true
                                      ? t('全星系配发', 'Galaxy-wide')
                                      : locations.isEmpty
                                      ? t(
                                          '在目录中，当前未配发',
                                          'Listed, currently inactive',
                                        )
                                      : locations.join('  ·  ');
                                  lines.add('#${d["id"]}  $scope');
                                }
                                final removed = _readIds(
                                  e['sourceIds'],
                                ).difference(deployedIds);
                                if (removed.isNotEmpty) {
                                  lines.add(
                                    '${_idsText(removed.toList())}  ${archive["updated"] == null ? t("等待核对", "Awaiting sync") : t("官方已撤下", "Retired")}',
                                  );
                                }
                                final uses = e['uses'] as int;
                                return Padding(
                                  key: ValueKey('archive-grant-${e["id"]}'),
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 12,
                                  ),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              [
                                                _grantName(e, en),
                                                if (uses > 0)
                                                  t('$uses 次', '$uses uses'),
                                              ].join(' · '),
                                              style: Theme.of(
                                                context,
                                              ).textTheme.titleMedium,
                                            ),
                                            const SizedBox(height: 5),
                                            for (final line in lines)
                                              Text(
                                                line,
                                                style: TextStyle(
                                                  color: deployed(e)
                                                      ? colors.primary
                                                      : colors.onSurfaceVariant,
                                                ),
                                              ),
                                            const SizedBox(height: 5),
                                            Text(
                                              '${t("本地自选", "Local pick")} #${e["id"]}   ·   MixID ${e["mixId"]}',
                                              style: Theme.of(
                                                context,
                                              ).textTheme.bodySmall,
                                            ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: t('复制本地编号', 'Copy local ID'),
                                        onPressed: () async {
                                          await Clipboard.setData(
                                            ClipboardData(
                                              text: e['id'].toString(),
                                            ),
                                          );
                                          if (mounted) {
                                            note(
                                              t(
                                                '已复制 #${e["id"]}',
                                                'Copied #${e["id"]}',
                                              ),
                                            );
                                          }
                                        },
                                        icon: const Icon(
                                          Icons.copy_outlined,
                                          size: 18,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialog),
                  child: Text(t('关闭', 'Close')),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget publicArchivePanel(BuildContext context) {
    final theme = Theme.of(context);
    final archive = atlas['grantArchive'] as Map;
    final entries = archive['entries'] as List;
    final retired = entries.where((e) => e['inCatalog'] == false).length;
    return Container(
      key: const ValueKey('archive-panel'),
      padding: const EdgeInsets.all(14),
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                t('永久配发归档', 'Permanent grant archive'),
                style: theme.textTheme.titleMedium,
              ),
              TextButton.icon(
                onPressed: showPublicGrants,
                icon: const Icon(Icons.search, size: 18),
                label: Text(t('查官方配发', 'View grants')),
              ),
              OutlinedButton.icon(
                key: const ValueKey('archive-sync'),
                onPressed:
                    readingArchive || refreshingEffects || !widget.nativeWindow
                    ? null
                    : () => readPublicGrants(manual: true),
                icon: const Icon(Icons.cloud_download_outlined, size: 18),
                label: Text(t('读取公开归档', 'Fetch public archive')),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            t(
              '${archive["definitions"]} 条官方定义 · ${archive["mixes"]} 种战备 · ${entries.length} 个自选项 · $retired 个已撤下',
              '${archive["definitions"]} definitions · ${archive["mixes"]} stratagems · ${entries.length} picks · $retired retired',
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _archiveStatus,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: archiveError != null
                  ? theme.colorScheme.error
                  : theme.colorScheme.primary,
            ),
          ),
          if (readingArchive)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: LinearProgressIndicator(),
            ),
          const SizedBox(height: 6),
          Text(
            t(
              '按上方频率从 GitHub 只读下载，无需登录。进入「奖励战备」，点「添加全局战备」或「添加单星战备」，在「永久归档」中搜索原编号。新编号首次注册可能需要重启游戏。',
              'Reads GitHub on the schedule above without signing in. In Rewards, open Add global picks or Add planet picks and search Archive by original ID. New IDs may need a game restart.',
            ),
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
