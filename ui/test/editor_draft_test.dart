import 'dart:convert';
import 'package:cpv/core.dart';
import 'package:cpv/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _DraftCore implements CpvApi {
  final records = <int, Json>{};
  @override
  Future<dynamic> call(String method, [Json args = const {}]) async {
    expect(method, 'editor_draft');
    final id = args['planet'] as int;
    if (!args.containsKey('draft')) return records[id];
    if (args['draft'] == null) {
      records.remove(id);
    } else {
      records[id] = jsonDecode(jsonEncode(args['draft']));
    }
    return true;
  }

  @override
  Future<void> close() async {}
}

void main() {
  testWidgets(
    'edits survive closing on disk without publishing and only save applies them',
    (tester) async {
      final core = _DraftCore();
      final base = <String, dynamic>{
        'planet': 2,
        'enabled': true,
        'effects': [9001],
      };
      Json? saved;
      tester.view.physicalSize = const Size(1060, 880);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                child: const Text('Edit'),
                onPressed: () async {
                  final file = PlanetDraftFile(core, 2);
                  final trial = BuzzardDraft({}, 2);
                  if (!await file.offer(context, base, trial, false) ||
                      !context.mounted) {
                    return;
                  }
                  await showDialog<Json>(
                    context: context,
                    builder: (_) => Dialog(
                      child: PlanetEditor(
                        target: base,
                        draftFile: file,
                        trial: trial,
                        initialTab: 2,
                        effects: const [],
                        planets: const [],
                        en: false,
                        onSave: (d) async {
                          saved = d;
                        },
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
      Future<void> press(String label) async {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      await press('Edit');
      await press('启用方案');
      expect(core.records[2]!['target']['enabled'], false);
      await press('保留草稿并关闭');
      expect(base['enabled'], true);
      expect(saved, isNull);
      await press('Edit');
      await press('恢复草稿');
      await press('保存方案');
      expect(saved!['enabled'], false);
      expect(core.records, isEmpty);
      await press('Edit');
      await press('启用方案');
      await press('保留草稿并关闭');
      await press('Edit');
      await press('丢弃草稿');
      expect(core.records, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
