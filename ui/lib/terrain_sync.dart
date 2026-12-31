part of 'terrain_preview.dart';

enum TerrainRisk { low, caution, high, template, unknown }

typedef TerrainRating = ({
  TerrainRisk level,
  String label,
  List<String> reasons,
});

extension TerrainCompatibility on TerrainSources {
  TerrainRating rating(
    int? planet,
    int hash, [
    Map<int, int> overrides = const {},
  ]) {
    final row = _catalog[hash];
    final native = _catalog[_snapshot.planets[planet]];
    final why = <String>[];
    if (row == null || row.layout == null || row.biome == null) {
      return (
        level: TerrainRisk.unknown,
        label: t('资料不全', 'Unknown'),
        reasons: why,
      );
    }
    if (row.template) {
      return (
        level: TerrainRisk.template,
        label: t('实验模板', 'Template'),
        reasons: [
          t('基础模板缺少独立星球的验证，可能无法降落。', 'Abstract template. Landing may fail.'),
        ],
      );
    }
    final meta = row.metadata;
    final cross = native?.layout != null && native!.layout != row.layout;
    final occupied =
        _snapshot.planets.entries.any(
          (e) => e.key != planet && (overrides[e.key] ?? e.value) == hash,
        ) ||
        overrides.entries.any((e) => e.key != planet && e.value == hash);
    final city = regionPlanets.contains(planet);
    final special =
        meta['isSpecialWorld'] == true ||
        meta['hasOperationTags'] == true ||
        meta['hasResourceOverrides'] == true;
    final dev = meta['isDevOrTutorial'] == true;
    final weather = (meta['gameplayModifierCount'] ?? 0) > 0;
    if (dev) why.add(t('开发或教学地形', 'Developer or tutorial terrain'));
    if (special) {
      why.add(
        t(
          '特殊世界、行动标签或资源覆盖',
          'Special world, operation tags or resource overrides',
        ),
      );
    }
    if (cross) why.add(t('地表布局不同', 'Different terrain layouts'));
    if (city) why.add(t('入口星球有城市或工厂', 'Entry planet has cities or factories'));
    if (occupied) why.add(t('其他星球也在使用该地形', 'Also used on another planet'));
    if (weather) why.add(t('含环境修饰器', 'Includes environmental modifiers'));
    if (dev || special || cross) {
      why.add(t('建议所有客机同步后重启。', 'Sync and restart on all guests.'));
      return (
        level: TerrainRisk.high,
        label: t('高风险', 'High risk'),
        reasons: why,
      );
    }
    if (native?.layout == null) {
      why.add(
        t('缺少原始布局，无法比较。', 'No original layout available for comparison.'),
      );
      return (
        level: TerrainRisk.unknown,
        label: t('无对照', 'Unrated'),
        reasons: why,
      );
    }
    if (city || occupied || weather) {
      return (
        level: TerrainRisk.caution,
        label: t('同布局 · 注意', 'Caution'),
        reasons: why,
      );
    }
    return (
      level: TerrainRisk.low,
      label: t('同布局 · 低风险', 'Low risk'),
      reasons: [
        t(
          '布局相同，未发现占用冲突。仍需联机验证。',
          'Matching layout, no detected conflict. Multiplayer is unverified.',
        ),
      ],
    );
  }
}

class _TerrainBadge extends StatelessWidget {
  const _TerrainBadge(this.rating);
  final TerrainRating rating;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (bg, fg) = switch (rating.level) {
      TerrainRisk.low => (scheme.primaryContainer, scheme.onPrimaryContainer),
      TerrainRisk.high ||
      TerrainRisk.template => (scheme.errorContainer, scheme.onErrorContainer),
      TerrainRisk.caution => (
        scheme.tertiaryContainer,
        scheme.onTertiaryContainer,
      ),
      TerrainRisk.unknown => (scheme.surfaceContainerHighest, scheme.onSurface),
    };
    return Tooltip(
      message: rating.reasons.join('\n'),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
          child: Text(
            rating.label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(color: fg),
          ),
        ),
      ),
    );
  }
}

Future<bool> confirmTerrainTemplate(BuildContext context, bool en) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(en ? 'Use experimental template?' : '使用实验模板？'),
        content: Text(
          en
              ? 'This is a base template. Planet generation or landing may fail.'
              : '这是基础模板，可能无法生成星球或完成降落。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(en ? 'Cancel' : '取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(en ? 'Use template' : '仍然使用'),
          ),
        ],
      ),
    ) ??
    false;

class _GuestCodeDialog extends StatefulWidget {
  const _GuestCodeDialog(this.host);
  final _TerrainDialogState host;
  @override
  State<_GuestCodeDialog> createState() => _GuestCodeDialogState();
}

class _GuestCodeDialogState extends State<_GuestCodeDialog> {
  final input = TextEditingController();
  Map? preview;
  bool loading = false;
  String? error;
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> check() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final data =
          await widget.host.widget.core.call('terrain', {
                'previewCode': input.text.trim(),
              })
              as Map;
      if (!mounted) return;
      final ref = widget.host.snapshot!;
      if (data['warId'] != ref.war ||
          data['layoutVersion'] != ref.layout ||
          (data['changes'] as List).any(
            (r) => r['expectedSettingsHash'] != ref.planets[r['targetIndex']],
          )) {
        throw const FormatException();
      }
      setState(() => preview = data);
    } catch (_) {
      if (mounted) {
        setState(
          () => error = widget.host.t(
            '同步码损坏或与当前星图不匹配。请刷新并检查完整代码。',
            'Code is invalid or does not match this map. Refresh and check the complete code.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final host = widget.host;
    final t = host.t;
    final list = preview?['changes'] as List? ?? [];
    final incoming = <int, int>{
      for (final r in list)
        r['targetIndex'] as int: r['sourceSettingsHash'] as int,
    };
    final removed = host.changes.keys
        .where((i) => !incoming.containsKey(i))
        .toList();
    return AlertDialog(
      scrollable: true,
      title: Text(t('导入客机同步码', 'Import guest code')),
      content: SizedBox(
        width: 510,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: input,
              autofocus: true,
              enabled: !loading,
              minLines: 2,
              maxLines: 4,
              maxLength: 65543,
              onChanged: (_) => setState(() {
                preview = null;
                error = null;
              }),
              decoration: InputDecoration(
                hintText: 'HSL-T1-…',
                errorText: error,
                errorMaxLines: 3,
                counterText: '',
                border: const OutlineInputBorder(),
              ),
            ),
            if (loading) const LinearProgressIndicator(),
            if (preview != null) ...[
              const SizedBox(height: 12),
              Text(
                t(
                  '将替换已保存的地形切换，不改星球词条、装备或自建星球。',
                  'Replaces saved terrain swaps only. Effects, equipment and custom planets remain unchanged.',
                ),
              ),
              Text(
                preview!['syncBiome'] == true
                    ? t('同步群系', 'Sync biomes')
                    : t('保留原群系', 'Keep original biomes'),
              ),
              if (removed.isNotEmpty)
                Text(
                  '${t("移除本机替换", "Remove local swaps")} · ${removed.map((id) => "#$id").join(", ")}',
                ),
              if (incoming.values.any((h) => host.catalog[h]!.template))
                Text(
                  t(
                    '包含实验模板，可能无法降落。',
                    'Includes experimental templates. Landing may fail.',
                  ),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              for (final e in incoming.entries)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(host.entry(e.key)),
                  subtitle: Text(host.terrainName(e.value)),
                  trailing: _TerrainBadge(
                    host.sources!.rating(e.key, e.value, {
                      ...host.widget.customPlanets,
                      ...host.widget.legacyTerrain,
                      ...incoming,
                    }),
                  ),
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
        if (preview == null)
          FilledButton(
            onPressed: loading ? null : check,
            child: Text(t('预览同步', 'Preview')),
          )
        else
          FilledButton(
            onPressed: () => Navigator.pop(context, preview),
            child: Text(t('确认替换地形', 'Replace terrain')),
          ),
      ],
    );
  }
}
