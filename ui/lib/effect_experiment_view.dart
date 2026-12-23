part of 'main.dart';

Future<bool> _saveLabFile(Json data, String filename) async {
  final target = await getSaveLocation(
    suggestedName: filename,
    acceptedTypeGroups: const [
      XTypeGroup(label: 'JSON', extensions: ['json']),
    ],
  );
  if (target == null) return false;
  await File(target.path).writeAsString(
    const JsonEncoder.withIndent('  ').convert(data),
    flush: true,
  );
  return true;
}

class EffectExperimentDialog extends StatefulWidget {
  const EffectExperimentDialog({
    super.key,
    required this.snapshot,
    required this.en,
  });
  final Json snapshot;
  final bool en;
  @override
  State<EffectExperimentDialog> createState() => _EffectExperimentState();
}

class _EffectExperimentState extends State<EffectExperimentDialog> {
  final source = TextEditingController(), body = TextEditingController();
  final planet = TextEditingController();
  late final Map<int, Json> templates;
  String? error, success;
  bool saving = false;
  String t(String zh, String en) => widget.en ? en : zh;
  @override
  void initState() {
    super.initState();
    templates = {
      for (final e in widget.snapshot['definitions']) e['id']: Json.from(e),
    };
    source.text = templates.containsKey(1439)
        ? '1439'
        : templates.keys.first.toString();
    loadTemplate();
  }

  void loadTemplate() {
    final template = templates[int.tryParse(source.text.trim())];
    success = null;
    if (template == null) {
      error = t('快照中没有此模板。', 'Template missing from this snapshot.');
      return;
    }
    error = null;
    var id = 90001;
    while (templates.containsKey(id)) {
      id++;
    }
    body.text = const JsonEncoder.withIndent(
      '  ',
    ).convert({...template, 'id': id});
  }

  @override
  void dispose() {
    source.dispose();
    body.dispose();
    planet.dispose();
    super.dispose();
  }

  Future<void> save({bool grants = false}) async {
    setState(() {
      saving = true;
      error = null;
      success = null;
    });
    try {
      final pid = planet.text.trim();
      final result = grants
          ? <String, dynamic>{
              'effects': templates.values
                  .where((e) => e['effectType'] == 32)
                  .toList(),
            }
          : experimentScript(
              body.text,
              officialIds: {
                for (final row in widget.snapshot['effects']) row['id'] as int,
              },
              planets: {
                for (final row in widget.snapshot['planets'])
                  row['index'] as int,
              },
              target: pid.isEmpty ? null : int.tryParse(pid) ?? -1,
            );
      final count = (result['effects'] as List).length;
      if (count == 0) throw const FormatException('Type 32');
      final ok = await _saveLabFile(
        result,
        grants ? 'CPV-war-grants.json' : 'CPV-war-experiment.json',
      );
      if (mounted && ok) {
        success = t('已导出 $count 条定义。', 'Exported $count definitions.');
      }
    } on FormatException catch (e) {
      error = switch (e.message) {
        'id' => t(
          '新 ID 不能占用官方词条或 CPV 保留编号。',
          'Use an unused ID outside the CPV reserved ranges.',
        ),
        'planet' => t('快照中没有这颗星球。', 'Planet missing from this snapshot.'),
        'fields' => t('请保留模板的十个字段。', 'Keep the ten template fields.'),
        _ => t('请检查字段 ${e.message}。', 'Check ${e.message}.'),
      };
    } catch (_) {
      error = t('导出失败，请检查保存位置。', 'Cannot write the export file.');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(t('离线词条实验', 'Offline effect lab')),
      content: SizedBox(
        width: 650,
        height: 510,
        child: ListView(
          children: [
            Text(
              t(
                '从快照复制定义，修改新 ID、哈希和参数。仅导出 HellForge 战况脚本，需匹配客户端资源。',
                'Copy a definition and edit the new ID, hashes and parameters. Exports a HellForge war script. Matching client resources are required.',
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 142,
                  child: TextField(
                    controller: source,
                    decoration: InputDecoration(
                      labelText: t('模板 ID', 'Template ID'),
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
                OutlinedButton(
                  onPressed: saving ? null : () => setState(loadTemplate),
                  child: Text(t('载入模板', 'Load template')),
                ),
                SizedBox(
                  width: 230,
                  child: TextField(
                    controller: planet,
                    decoration: InputDecoration(
                      labelText: t('目标星球 ID（可空）', 'Planet ID (optional)'),
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: body,
              minLines: 10,
              maxLines: 18,
              autocorrect: false,
              enableSuggestions: false,
              style: const TextStyle(
                fontFamily: 'Consolas',
                fontFamilyFallback: ['Microsoft YaHei UI', 'Segoe UI'],
                fontSize: 14,
                height: 1.17,
              ),
              keyboardType: TextInputType.multiline,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              t(
                '星球留空时只导出定义。导出全部配发时只包含快照中的官方 Type 32 定义。',
                'Leave the planet blank for definitions only. Export all grants includes only original Type 32 definitions.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (saving) const LinearProgressIndicator(),
          ],
        ),
      ),
      actions: [
        if (error != null || success != null)
          SizedBox(
            width: 640,
            child: Text(
              error ?? success!,
              style: TextStyle(
                color: error == null ? colors.primary : colors.error,
              ),
            ),
          ),
        TextButton(
          onPressed: saving ? null : () => Navigator.pop(context),
          child: Text(t('返回', 'Back')),
        ),
        OutlinedButton(
          onPressed: saving ? null : () => save(grants: true),
          child: Text(t('导出全部配发', 'Export all grants')),
        ),
        FilledButton(
          onPressed: saving ? null : () => save(),
          child: Text(t('导出实验脚本', 'Export experiment')),
        ),
      ],
    );
  }
}
