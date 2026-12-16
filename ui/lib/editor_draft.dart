part of 'main.dart';

// The proxy never reads this record. A recovered editor still has to pass
// save_target validation before it can change an active plan.
class PlanetDraftFile {
  PlanetDraftFile(this.core, this.id);
  final CpvApi core;
  final int id;
  Json? recovered;

  Future<void> store(Json? data) async {
    await core.call('editor_draft', {'planet': id, 'draft': data});
  }

  Future<bool> offer(
    BuildContext context,
    Json base,
    BuzzardDraft trials,
    bool english,
  ) async {
    final raw = await core.call('editor_draft', {'planet': id});
    if (raw == null) return true;
    if (!context.mounted) return false;
    final row = raw is Map ? Json.from(raw) : <String, dynamic>{};
    final target = row['target'];
    bool ids(dynamic v) => v is List && v.every((i) => i is int);
    final valid =
        row['schema'] == 1 &&
        target is Map &&
        target['planet'] == id &&
        ids(target['effects']) &&
        ids(row['trialTypes']) &&
        (target['variant_groups'] == null ||
            (target['variant_groups'] is List &&
                (target['variant_groups'] as List).every((g) => g is String)));
    final stale =
        row['base'] != jsonEncode(base) ||
        row['originalTrial'] != jsonEncode(trials.initial.toList()..sort());
    String t(String zh, String en) => english ? en : zh;
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(t('星球 #$id 的本机草稿', 'Local draft for planet #$id')),
        content: Text(
          !valid
              ? t(
                  '这份草稿无法读取，可丢弃后打开已保存方案。',
                  'Invalid draft. Discard it to edit the saved plan.',
                )
              : stale
              ? t(
                  '保存的方案或试验已变更。恢复草稿会载入之前的编辑内容，点击「保存方案」才会下发。',
                  'The saved plan or trial has changed. Restoring opens the old edits. Only Save plan applies them.',
                )
              : t(
                  '上次修改保存在本机，尚未下发。恢复后可继续编辑。',
                  'These edits are local. Restore them to continue editing.',
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(t('取消', 'Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(t('丢弃草稿', 'Discard draft')),
          ),
          if (valid)
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(t('恢复草稿', 'Restore draft')),
            ),
        ],
      ),
    );
    if (result == null) return false;
    if (result) {
      recovered = row;
    } else {
      await store(null);
    }
    return true;
  }
}
