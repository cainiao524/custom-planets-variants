import 'dart:convert';
import 'dart:io';

import 'package:cpv/terrain_preview.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'widget_test.dart' show FakeCore;

class _Guest extends FakeCore {
  @override
  Future<dynamic> call(
    String method, [
    Map<String, dynamic> args = const {},
  ]) async {
    if (method == 'terrain' && args.containsKey('previewCode')) {
      if (args['previewCode'] != 'HSL-T1-demo') throw const FormatException();
      return {
        'warId': 801,
        'layoutVersion': 731,
        'syncBiome': true,
        'changes': [
          {
            'targetIndex': 198,
            'expectedSettingsHash': 2831860380,
            'sourceSettingsHash': 357264243,
          },
        ],
      };
    }
    return super.call(method, args);
  }
}

void main() {
  test(
    'risk is relative to the specific planet, native regions and concurrent swaps',
    () async {
      final data = await FakeCore().call('terrain');
      final sources = TerrainSources(data, false, (n) => '#$n');
      final rows = data['catalog']['planets'] as List;
      final reference = data['snapshot']['planetInfos'] as List;
      final row = rows.firstWhere((r) => r['settingsHash'] == 357264243);
      final same =
          reference.firstWhere(
                (r) => rows.any(
                  (other) =>
                      other['settingsHash'] == r['settingsHash'] &&
                      other['planetLayoutId'] == row['planetLayoutId'],
                ),
              )['index']
              as int;
      expect(sources.rating(same, 357264243).level, TerrainRisk.low);
      expect(
        sources.rating(same, 357264243, {501: 357264243}).level,
        TerrainRisk.caution,
      );
      sources.regionPlanets.add(same);
      expect(sources.rating(same, 357264243).level, TerrainRisk.caution);
      expect(sources.rating(198, 357264243).level, TerrainRisk.high);
      expect(sources.rating(null, 357264243).level, TerrainRisk.unknown);
      expect(
        rows.where(
          (r) =>
              sources.rating(198, r['settingsHash']).level ==
              TerrainRisk.template,
        ),
        hasLength(32),
      );
      expect(
        rows
            .where((r) => r['isDevOrTutorial'] == true)
            .every(
              (r) => [
                TerrainRisk.high,
                TerrainRisk.template,
              ].contains(sources.rating(null, r['settingsHash']).level),
            ),
        true,
      );
    },
  );

  test('all GWE and item records use the same rearm identity', () {
    final c = jsonDecode(File('../assets/war_catalog.json').readAsStringSync());
    final row = (c['effects'] as List).singleWhere((r) => r['id'] == 1441);
    final items = jsonDecode(
      File('../assets/stratagem_trials.json').readAsStringSync(),
    );
    final rearm = (items['entries'] as List).singleWhere(
      (r) => r['stratagemTypeId'] == 155,
    );
    expect(row['effectType'], 36);
    expect(row['values'], [rearm['mixId'], -90]);
    expect(row['itemId'], rearm['itemId']);
    expect(rearm['effectIds'], isEmpty);
  });

  testWidgets(
    'guest previews are reversible and replace terrain only on confirmation',
    (t) async {
      t.view.physicalSize = const Size(860, 640);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final core = _Guest();
      final initial = jsonEncode([core.inventory, core.targets]);
      await t.pumpWidget(
        MaterialApp(
          home: TerrainDialog(
            core: core,
            english: false,
            preferredPlanets: const [198],
            planetName: (i) => '星球 $i',
          ),
        ),
      );
      await t.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f.first);
        await t.pumpAndSettle();
        await t.tap(f.first);
        await t.pumpAndSettle();
      }

      Future<void> preview() async {
        await tap(find.byKey(const ValueKey('terrain-code-import')));
        await t.enterText(find.byType(TextField), 'bad');
        await tap(find.text('预览同步'));
        expect(find.textContaining('同步码损坏'), findsOneWidget);
        await t.enterText(find.byType(TextField), 'HSL-T1-demo');
        await t.pumpAndSettle();
        await tap(find.text('预览同步'));
        expect(find.text('高风险'), findsOneWidget);
        expect(core.terrainPlan, isNull);
      }

      await preview();
      await tap(find.text('取消'));
      expect(core.terrainPlan, isNull);
      await preview();
      await tap(find.text('确认替换地形'));
      expect(core.terrainPlan!['syncBiome'], isTrue);
      expect(
        core.terrainPlan!['changes'].single['sourceSettingsHash'],
        357264243,
      );
      await tap(find.byKey(const ValueKey('terrain-biome')));
      await tap(find.text('应用地形'));
      expect(core.terrainPlan!['syncBiome'], isFalse);
      expect(jsonEncode([core.inventory, core.targets]), initial);
      await t.pumpWidget(const SizedBox());
    },
  );
}
