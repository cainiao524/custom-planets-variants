import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:cpv/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide matches;
import 'widget_test.dart' show FakeCore, openSection, openTrialSection;

class AtlasCore extends FakeCore {
  final Json atlas = jsonDecode(
    File('../assets/atlas.json').readAsStringSync(),
  );
  Json options = {};
  AtlasCore() {
    final db = jsonDecode(
      File('../assets/war_catalog.json').readAsStringSync(),
    );
    catalog['effects'] = db['effects'];
    catalog['planets'] = db['planets'];
    catalog['variantGroups'] = jsonDecode(
      File('../assets/hostops_planet_effects.json').readAsStringSync(),
    )['variantGroups'];
    settings['animations'] = false;
    targets = [
      {
        'planet': 127,
        'enabled': true,
        'effects': <int>[1431],
        'effect_mode': 'replace',
        'campaign': false,
        'owner': 0,
      },
    ];
  }
  @override
  Json get initial => {...super.initial, 'atlas': atlas, 'galaxy': options};
  @override
  Future<dynamic> call(String method, [Json args = const {}]) async {
    if (method == 'trial_catalog') {
      return {
        'entries': jsonDecode(
          File('../assets/stratagem_trials.json').readAsStringSync(),
        )['entries'],
        'live': [],
      };
    }
    if (method == 'atlas') return atlas;
    if (method == 'galaxy') {
      options = args['options'] ?? options;
      return options;
    }
    if (method == 'save_many') {
      targets = args['targets'];
      return targets;
    }
    return super.call(method, args);
  }
}

void main() {
  setUpAll(() async {
    final sdk = Platform.environment['FLUTTER_ROOT'];
    if (sdk != null) {
      final icons = File(
        '$sdk/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
      );
      if (icons.existsSync()) {
        await (FontLoader('MaterialIcons')..addFont(
              Future.value(ByteData.sublistView(icons.readAsBytesSync())),
            ))
            .load();
      }
    }
    final path = File('C:/Windows/Fonts/msyh.ttc');
    if (path.existsSync()) {
      final font = FontLoader('Microsoft YaHei UI')
        ..addFont(Future.value(ByteData.sublistView(path.readAsBytesSync())));
      await font.load();
    }
  });

  Future<AtlasCore> boot(
    WidgetTester t, {
    bool small = false,
    bool withArchive = false,
    bool retire = false,
    int start = 0,
    List<int>? globalEffects,
    List<Json>? events,
    List<Json>? plans,
  }) async {
    t.view.physicalSize = small ? const Size(900, 620) : const Size(1340, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final core = AtlasCore();
    if (events != null) core.atlas['events'] = events;
    if (withArchive) {
      core.atlas['grantArchive'] = jsonDecode(
        File('test/grants-view.json').readAsStringSync(),
      );
      if (retire) {
        (core.catalog['effects'] as List).removeWhere((r) => r['id'] == 1439);
        final e = (core.atlas['grantArchive']['entries'] as List).firstWhere(
          (r) => r['id'] == 1501858,
        );
        e['deployments'] = [];
        e['inCatalog'] = false;
      }
    }
    if (plans != null) core.targets = plans;
    if (globalEffects != null) core.options['effects'] = globalEffects;
    await t.pumpWidget(
      CpvApp(
        core: core,
        initial: core.initial,
        nativeWindow: false,
        version: events != null
            ? "2.5.5"
            : withArchive
            ? "2.5.0"
            : "2.2.0",
      ),
    );
    await t.pumpAndSettle();
    if (start != 7) await openSection(t, start);
    return core;
  }

  Future<void> press(WidgetTester t, Finder f) async {
    await t.ensureVisible(f.first);
    await t.pumpAndSettle();
    await t.tap(f.first);
    await t.pumpAndSettle();
  }

  Future<void> shot(WidgetTester t, String file) async {
    await t.runAsync(
      () => precacheImage(
        const AssetImage('assets/cpv.png'),
        t.element(find.byType(Scaffold).last),
      ),
    );
    await t.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('previews/$file.png'),
    );
  }

  testWidgets(
    'extended effect names survive template replace, add and removal preview',
    (t) async {
      Json plan(int planet, int effect) => {
        'planet': planet,
        'effects': [effect],
        'enabled': true,
        'effect_mode': 'replace',
        'campaign': false,
        'owner': 0,
      };
      final core = await boot(t, plans: [plan(127, 9001), plan(1, 9006)]);
      String name(int id) =>
          (core.atlas['extended'] as List).firstWhere((e) => e[0] == id)[5];
      await press(t, find.text('编辑'));
      expect(find.textContaining('未收录效果 #9001'), findsNothing);
      await press(t, find.byTooltip('套用方案模板'));
      await press(t, find.widgetWithText(ListTile, '#1 · 1 个效果'));
      await press(t, find.text('替换效果'));
      expect(find.text('模板含当前目录未收录的效果，无法套用。'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(name(9006)),
        ),
        findsOneWidget,
      );
      await press(t, find.text('应用到草稿'));
      await press(t, find.byTooltip('预览修改'));
      expect(find.text('${name(9001)} · #9001'), findsOneWidget);
      expect(find.text('${name(9006)} · #9006'), findsOneWidget);
      expect(find.textContaining('未知效果'), findsNothing);
      await press(t, find.text('返回编辑'));
      await press(t, find.text('保存方案'));
      expect(core.targets.firstWhere((e) => e['planet'] == 127)['effects'], [
        9006,
      ]);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'full stratagem trial accepts IDs and keeps known aliases together',
    (t) async {
      final core = await boot(t);
      Finder key(String id) => find.byKey(ValueKey(id));
      await openTrialSection(t);
      expect(find.text('已选 0 / 167'), findsOneWidget);
      await press(t, key('trial-planet'));
      await t.enterText(find.byType(TextField).last, '127');
      await t.pumpAndSettle();
      await press(t, find.text('#127'));
      await press(t, key('buzzard-1'));
      await press(t, key('trial-manual'));
      await t.enterText(key('trial-ids'), '#20，9008 0xC39ACF8C 167 3 1127');
      await t.pumpAndSettle();
      expect(find.textContaining('识别 3 项'), findsOneWidget);
      await shot(t, '12-trial-ids');
      await press(t, key('trial-add-confirm'));
      expect(find.text('已选 4 / 167'), findsOneWidget);
      expect(find.textContaining('占用 6 / 32'), findsOneWidget);
      expect(find.textContaining('飞鹰重新武装」#54'), findsOneWidget);
      await press(t, key('trial-apply'));
      expect(core.trial['types'], [1, 3, 20, 167]);
      expect(core.trial['planet'], 127);
      await press(t, find.text('仅已选'));
      await shot(t, '11-all-trials');
      await t.enterText(key('trial-search'), '#46, 9005');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      await press(t, key('trial-apply'));
      expect(core.trial['types'], [1, 3, 20, 46, 167]);
      expect(find.text('占用 7 / 32'), findsOneWidget);
      await t.enterText(key('trial-search'), '#155');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(find.text('占用 8 / 32'), findsOneWidget);
      await press(t, key('trial-apply'));
      expect(core.trial['types'], [1, 3, 20, 46, 155, 167]);
      expect(core.targets.single['effects'], [1431]);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'full stratagem trial on small screens validates custom item IDs',
    (t) async {
      final core = await boot(t, small: true);
      Finder key(String id) => find.byKey(ValueKey(id));
      await openTrialSection(t);
      await press(t, find.text('全选'));
      expect(find.textContaining('本次未添加'), findsOneWidget);
      await press(t, key('trial-planet'));
      await t.enterText(find.byType(TextField).last, '127');
      await t.pumpAndSettle();
      await press(t, find.text('#127'));
      await press(t, key('trial-manual'));
      await t.enterText(key('trial-ids'), '20 0');
      await t.pumpAndSettle();
      expect(
        t.widget<FilledButton>(key('trial-add-confirm')).onPressed,
        isNull,
      );
      await press(t, find.text('物品 ID'));
      await t.enterText(key('trial-ids'), '4294967295 4294967295');
      await t.pumpAndSettle();
      await press(t, key('trial-add-confirm'));
      await press(t, key('trial-apply'));
      expect(core.trial['types'], isEmpty);
      expect(core.trial['itemIds'], [4294967295]);
      await press(t, key('trial-disable'));
      expect(core.trial['enabled'], false);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'deployment filters use official template IDs and editable experimental defaults',
    (t) async {
      final core = await boot(t);
      await press(t, find.text('星图'));
      await t.enterText(find.byType(TextField).last, '127');
      await t.pumpAndSettle();
      await press(t, find.text('天使投资').last);
      await press(t, find.text('城市与工厂'));
      Future<void> add(
        String kind,
        String hash,
        int filter,
        String name,
      ) async {
        await press(t, find.text(kind));
        await press(t, find.byKey(ValueKey('region-filter-$filter')));
        await t.enterText(find.byType(TextField).last, hash);
        await t.pumpAndSettle();
        await press(t, find.textContaining(name).last);
        await press(t, find.text('应用分区'));
      }

      await add('添加工厂', '3216000044', 1, 'MASKIN');
      await add('添加工厂', '1122447002', 2, 'SAMEN-STARK');
      await add('添加城市', '12564835', 2, 'GARAGE DUNE');
      await add('其他分区', '483548446', 1, '#483548446');
      await press(t, find.text('保存方案'));
      final regions = core.targets.single['atlas']['regions'] as List;
      expect(regions.map((r) => r['settingsHash']), [
        3216000044,
        1122447002,
        12564835,
        483548446,
      ]);
      expect(regions.map((r) => r['maxHealth']), [
        1000000,
        1000000,
        400000,
        400000,
      ]);
      expect(regions[0]['regionSize'], 0);
      expect(regions[0]['flags'], 0);
      expect(regions[0]['damageMultiplier'], 1.5);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('atlas cities and factories edit and save independently', (
    t,
  ) async {
    final core = await boot(t);
    await press(t, find.text('星图'));
    expect(find.byKey(const ValueKey('atlas-surface')), findsOneWidget);
    await shot(t, '08-atlas');
    await t.enterText(find.byType(TextField).last, '127');
    await t.pumpAndSettle();
    await press(t, find.text('天使投资').last);
    await press(t, find.text('城市与工厂'));
    await press(t, find.text('添加城市'));
    await press(t, find.byType(ListTile).last);
    await press(t, find.text('应用分区'));
    await press(t, find.text('添加工厂'));
    await t.enterText(find.byType(TextField).last, '2340207578');
    await t.pumpAndSettle();
    await press(t, find.textContaining('自治巨型工厂').last);
    await t.enterText(find.byKey(const ValueKey('region-maxHealth')), '800000');
    await press(t, find.text('应用分区'));
    await press(t, find.byTooltip('上移').last);
    await press(t, find.text('城市分区作战'));
    await shot(t, '09-regions');
    await press(t, find.text('保存方案'));
    final row = core.targets.single;
    expect(row['planet'], 127);
    expect(row['effect_mode'], 'replace');
    expect(row['effects'], [1431]);
    expect(row['campaign_type'], 3);
    final regions = row['atlas']['regions'];
    expect(regions.length, 2);
    expect(regions[0]['settingsHash'], 2340207578);
    expect(regions[0]['maxHealth'], 800000);
    await press(t, find.text('编辑'));
    await press(t, find.text('城市与工厂'));
    await press(t, find.byTooltip('删除分区').first);
    await press(t, find.text('保存方案'));
    expect(core.targets.single['atlas']['regions'].length, 1);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets(
    'atlas multi-select batch keeps all selected IDs and custom state',
    (t) async {
      final core = await boot(t);
      await press(t, find.text('星图'));
      await press(t, find.byType(Checkbox).at(0));
      await press(t, find.byType(Checkbox).at(1));
      await press(t, find.text('批量编辑 2'));
      await press(t, find.text('按 ID 添加'));
      await t.enterText(find.byType(TextFormField).last, '#1431 1431 1360');
      await press(t, find.text('应用'));
      await press(t, find.text('保存整批'));
      expect(core.targets.length, 2);
      expect(core.targets[0]['effects'], [1431, 1360]);
      expect(core.targets[1]['effects'], [1431, 1360]);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets('atlas directory and narrow navigation', (t) async {
    await boot(t, small: true);
    await press(t, find.text('星图'));
    await press(t, find.text('有工厂'));
    expect(find.byKey(const ValueKey('atlas-surface')), findsOneWidget);
    await press(t, find.byType(CloseButton).last);
    await press(t, find.byIcon(Icons.auto_awesome_mosaic_outlined));
    expect(find.text('效果图鉴'), findsOneWidget);
    expect(find.text('效果目录'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
  Future<void> pickReward(WidgetTester t, int id) async {
    await press(t, find.byKey(const ValueKey('add-reward')));
    await t.enterText(find.byKey(const ValueKey('reward-search')), '#$id');
    await t.pumpAndSettle();
    await press(t, find.byKey(ValueKey('pick-reward-$id')));
    await press(
      t,
      find.text('应用选择').evaluate().isEmpty
          ? find.text('Apply picks')
          : find.text('应用选择'),
    );
  }

  Future<void> saveRewards(WidgetTester t) =>
      press(t, find.byKey(const ValueKey('save-rewards')));
  String? grantTotal(WidgetTester t) =>
      t.widget<Text>(find.byKey(const ValueKey('grant-total'))).data;

  testWidgets(
    'grant sources stay distinct in planet rewards and temporary effects',
    (t) async {
      final core = await boot(t, withArchive: true);
      final search = find.byKey(const ValueKey('reward-search'));
      Finder badge(String key, String label) => find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.text(label),
      );
      await press(t, find.text('编辑'));
      await press(t, find.text('星球奖励战备'));
      await t.enterText(search, '2257364273');
      await t.pumpAndSettle();
      expect(badge('reward-1439', '官方词条'), findsOneWidget);
      expect(badge('reward-9003', 'CPV 自定义'), findsOneWidget);
      expect(badge('reward-1501858', 'CPV 归档'), findsOneWidget);
      expect(find.textContaining('原官方 #1439'), findsOneWidget);
      await press(t, find.byKey(const ValueKey('reward-1439')));
      expect(find.textContaining('改选将替代 #1439'), findsNWidgets(2));
      await press(t, find.byKey(const ValueKey('reward-9003')));
      await press(t, find.widgetWithText(ChoiceChip, '预计配发'));
      expect(badge('reward-9003', 'CPV 自定义'), findsOneWidget);
      expect(find.byKey(const ValueKey('reward-1439')), findsNothing);
      await t.enterText(search, '官方');
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('reward-1439')), findsNothing);
      expect(find.byKey(const ValueKey('reward-9003')), findsNothing);
      await press(t, find.text('效果'));
      await press(t, find.widgetWithText(ChoiceChip, '临时战备'));
      final term = find.byKey(const ValueKey('effect-search-ids'));
      await t.enterText(term, '迷你核');
      await t.pumpAndSettle();
      expect(
        find.descendant(of: find.byType(ListTile), matching: find.text('官方词条')),
        findsOneWidget,
      );
      expect(find.text('CPV 自定义').hitTestable(), findsOneWidget);
      expect(badge('trial-effect-156', 'CPV 试验'), findsOneWidget);
      await t.enterText(term, 'cpv');
      await t.pumpAndSettle();
      expect(find.textContaining('#1439'), findsNothing);
      expect(find.text('CPV 自定义').hitTestable(), findsOneWidget);
      await t.enterText(term, '官方');
      await t.pumpAndSettle();
      expect(find.text('CPV 自定义').hitTestable(), findsNothing);
      expect(find.text('CPV 试验').hitTestable(), findsNothing);
      final officials = (core.catalog['effects'] as List)
          .where((row) => row['effectType'] == 32)
          .length;
      expect(find.textContaining('$officials 项词条'), findsOneWidget);
      await press(t, find.text('保存方案'));
      expect(core.targets.single['effects'], [1431, 9003]);
      expect(core.trial['enabled'], isFalse);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'grant sources show a trial in the preview without inventing an official pick',
    (t) async {
      await boot(t, withArchive: true);
      await press(t, find.text('编辑'));
      await press(t, find.widgetWithText(ChoiceChip, '临时战备'));
      await t.enterText(
        find.byKey(const ValueKey('effect-search-ids')),
        '#156',
      );
      await t.pumpAndSettle();
      await press(t, find.byKey(const ValueKey('trial-effect-156')));
      await press(t, find.text('星球奖励战备'));
      await press(t, find.widgetWithText(ChoiceChip, '预计配发'));
      final trial = find.byKey(const ValueKey('reward-trial-156'));
      expect(
        find.descendant(of: trial, matching: find.text('CPV 试验')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('reward-1439')), findsNothing);
      expect(find.byKey(const ValueKey('reward-9003')), findsNothing);
      expect(find.byKey(const ValueKey('reward-1501858')), findsNothing);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'grant sources are explicit in the global picker and saved list',
    (t) async {
      final core = await boot(t, start: 8, withArchive: true);
      await press(t, find.byKey(const ValueKey('add-reward')));
      final search = find.byKey(const ValueKey('reward-search'));
      await t.enterText(search, '2257364273');
      await t.pumpAndSettle();
      for (final (id, label) in [
        (1439, '官方词条'),
        (9003, 'CPV 自定义'),
        (1501858, 'CPV 归档'),
      ]) {
        expect(
          find.descendant(
            of: find.byKey(ValueKey('pick-reward-$id')),
            matching: find.text(label),
          ),
          findsOneWidget,
        );
      }
      await press(t, find.widgetWithText(ChoiceChip, '官方词条'));
      expect(find.byKey(const ValueKey('pick-reward-1439')), findsOneWidget);
      expect(find.byKey(const ValueKey('pick-reward-9003')), findsNothing);
      expect(find.byKey(const ValueKey('pick-reward-1501858')), findsNothing);
      await press(t, find.widgetWithText(ChoiceChip, 'CPV 扩展'));
      expect(find.byKey(const ValueKey('pick-reward-1439')), findsNothing);
      await press(t, find.byKey(const ValueKey('pick-reward-1501858')));
      await press(t, find.text('应用选择'));
      await saveRewards(t);
      expect(core.options['effects'], [1501858]);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('chosen-1501858')),
          matching: find.text('CPV 归档'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('原官方 #1439'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'public overview locates Buzzards, grants, active planets and archive IDs',
    (t) async {
      await boot(t, start: 7, withArchive: true);
      await press(t, find.byKey(const ValueKey('archive-grants-open')));
      await press(t, find.byKey(const ValueKey('archive-filter-buzzard')));
      expect(
        find.byKey(const ValueKey('archive-grant-1501858')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('archive-grant-1668302')),
        findsOneWidget,
      );
      expect(find.textContaining('#245'), findsOneWidget);
      expect(find.textContaining('#111'), findsOneWidget);
      expect(find.textContaining('3 次'), findsNWidgets(2));
      await shot(t, 'archive-buzzards');
      await t.enterText(find.byKey(const ValueKey('archive-search')), '禿鷲');
      await t.pumpAndSettle();
      expect(find.textContaining('#245'), findsOneWidget);
      await t.enterText(find.byKey(const ValueKey('archive-search')), '#1439');
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('archive-grant-1668302')), findsNothing);
      await press(t, find.text('关闭').last);
      await press(t, find.byKey(const ValueKey('official-open')));
      expect(find.byKey(const ValueKey('archive-panel')), findsOneWidget);
      await shot(t, 'archive-panel');
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'players can select a retired archive entry using its original ID at both scopes',
    (t) async {
      final core = await boot(
        t,
        start: 8,
        withArchive: true,
        retire: true,
        small: true,
      );
      Future<void> addBySource() async {
        await press(t, find.byKey(const ValueKey('add-reward')));
        await press(t, find.text('永久归档').last);
        await t.enterText(find.byKey(const ValueKey('reward-search')), '#1439');
        await t.pumpAndSettle();
        expect(find.textContaining('已撤下'), findsWidgets);
        expect(find.byKey(const ValueKey('pick-reward-1439')), findsNothing);
        await shot(t, 'archive-retired');
        await press(t, find.byKey(const ValueKey('pick-reward-1501858')));
        await press(t, find.text('应用选择'));
        await saveRewards(t);
      }

      await addBySource();
      expect(core.options['effects'], [1501858]);
      await press(t, find.text('单星'));
      await press(t, find.byKey(const ValueKey('add-reward')));
      await press(t, find.text('永久归档').last);
      await t.enterText(find.byKey(const ValueKey('reward-search')), '#1439');
      await t.pumpAndSettle();
      await press(t, find.byKey(const ValueKey('pick-reward-1501858')));
      await press(t, find.text('应用选择'));
      await saveRewards(t);
      expect(core.targets.single['effects'], [1431, 1501858]);
      await t.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'public narrow overview can query inactive Hot Dog, not a global event',
    (t) async {
      await boot(t, start: 7, withArchive: true, small: true);
      await press(t, find.byKey(const ValueKey('archive-grants-open')));
      await t.enterText(find.byKey(const ValueKey('archive-search')), '#1438');
      await t.pumpAndSettle();
      expect(find.textContaining('当前未配发'), findsOneWidget);
      expect(find.textContaining('本地自选 #9034'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('overview, reward sources and plan files are reachable', (
    t,
  ) async {
    final core = await boot(t, start: 7, globalEffects: [9001]);
    await shot(t, '00-overview');
    core.atlas['events'] = [
      {
        'planetIndices': [],
        'effectIds': [1437, 1438],
      },
    ];
    await openSection(t, 8);
    expect(grantTotal(t), '3');
    await shot(t, '13-rewards-global');
    await press(t, find.text('单星'));
    expect(grantTotal(t), '3');
    await shot(t, '14-rewards-planet');
    await openSection(t, 10);
    await shot(t, '15-plan-files');
    expect(find.text('导入 JSON'), findsOneWidget);
    expect(find.text('导出方案'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
    'rewards use MixID, inherit in replace and keep scopes separate',
    (t) async {
      final core = await boot(
        t,
        globalEffects: [1438, 9001, 9002, 9003, 9004, 9005, 9006],
      );
      core.atlas['events'] = <Json>[];
      await openSection(t, 8);
      await pickReward(t, 9034);
      expect(grantTotal(t), '7');
      await saveRewards(t);
      expect(core.options['effects'], [
        9001,
        9002,
        9003,
        9004,
        9005,
        9006,
        9034,
      ]);
      await press(t, find.text('单星'));
      expect(find.textContaining('全部覆盖 · 继承全局奖励'), findsOneWidget);
      expect(grantTotal(t), '7');
      expect(find.textContaining('超过 6 项奖励'), findsOneWidget);
      await pickReward(t, 1438);
      expect(grantTotal(t), '7');
      expect(find.byKey(const ValueKey('chosen-1438')), findsOneWidget);
      await saveRewards(t);
      expect(core.targets.single['effects'], [1431, 1438]);
      expect(core.targets.single['effect_mode'], 'replace');
      expect(core.options['effects'], [
        9001,
        9002,
        9003,
        9004,
        9005,
        9006,
        9034,
      ]);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('official trials toggle independently of custom rewards', (
    t,
  ) async {
    final core = await boot(t, globalEffects: [9001]);
    core.atlas['events'] = [
      {
        'planetIndices': [],
        'effectIds': [1437, 1438, 55],
      },
      {
        'planetIndices': [127],
        'effectIds': [1301],
      },
    ];
    await openSection(t, 8);
    final hotDog = find.byKey(const ValueKey('official-1438'));
    bool active(int id) => t
        .widget<Switch>(
          find.descendant(
            of: find.byKey(ValueKey('official-$id')),
            matching: find.byType(Switch),
          ),
        )
        .value;
    expect(find.byKey(const ValueKey('official-1301')), findsNothing);
    expect(find.byKey(const ValueKey('official-55')), findsNothing);
    expect(active(1438), isTrue);
    await press(t, hotDog);
    expect(active(1438), isFalse);
    expect(active(1437), isTrue);
    await saveRewards(t);
    expect(core.options['blocked'], [1438]);
    expect(core.options['effects'], [9001]);
    expect(grantTotal(t), '2');
    await openSection(t, 7);
    await openSection(t, 8);
    expect(active(1438), isFalse);
    await press(t, find.text('全部恢复'));
    await saveRewards(t);
    expect(core.options['blocked'], isEmpty);
    expect(grantTotal(t), '3');
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a muted event and an explicit alias keep their own sources', (
    t,
  ) async {
    final core = await boot(t, globalEffects: [9034]);
    core.atlas['events'] = [
      {
        'planetIndices': [],
        'effectIds': [1438],
      },
    ];
    await openSection(t, 8);
    expect(grantTotal(t), '1');
    await press(t, find.text('查看战备来源'));
    expect(find.text('MixID 4252990341'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining('官方全局事件  ·  #1438'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining('全局自选  ·  #9034'),
      ),
      findsOneWidget,
    );
    await press(t, find.text('关闭'));
    await press(t, find.byKey(const ValueKey('official-1438')));
    await saveRewards(t);
    expect(core.options['blocked'], [1438]);
    expect(core.options['effects'], [9034]);
    expect(grantTotal(t), '1');
    await press(t, find.text('单星'));
    expect(grantTotal(t), '1');
    expect(find.textContaining('官方 #1438 已停用。全局自选 #9034'), findsOneWidget);
    expect(find.byKey(const ValueKey('inherited-9034')), findsOneWidget);
    await press(t, find.text('查看独立试验'));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('trial-planet')),
        matching: find.textContaining('#127'),
      ),
      findsOneWidget,
    );
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('global and planet drafts coexist and save independently', (
    t,
  ) async {
    final core = await boot(t, globalEffects: [55]);
    core.atlas['events'] = <Json>[];
    await openSection(t, 8);
    await pickReward(t, 9006);
    expect(core.options['effects'], [55]);
    await press(t, find.text('单星'));
    expect(grantTotal(t), '0');
    expect(find.textContaining('全局有未保存的修改'), findsOneWidget);
    await pickReward(t, 9001);
    await openSection(t, 10);
    expect(find.text('本机草稿 · 2'), findsOneWidget);
    await openSection(t, 8);
    expect(grantTotal(t), '1');
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyS);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    expect(core.options['effects'], [55, 9006]);
    expect(core.targets.single['effects'], [1431]);
    await press(t, find.text('单星'));
    expect(grantTotal(t), '2');
    await saveRewards(t);
    expect(core.targets.single['effects'], [1431, 9001]);
    expect(core.options['effects'], [55, 9006]);
    await openSection(t, 10);
    expect(find.text('本机草稿 · 0'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('narrow rewards handle missing data, keyboard and English', (
    t,
  ) async {
    final core = await boot(t, small: true);
    core.atlas.remove('events');
    await openSection(t, 8);
    expect(find.textContaining('暂无活动数据。连接后'), findsOneWidget);
    expect(find.textContaining('官方试用 · —'), findsOneWidget);
    await pickReward(t, 9003);
    await press(t, find.text('查看 1 项修改'));
    expect(find.textContaining('#9003'), findsWidgets);
    await press(t, find.text('关闭'));
    await saveRewards(t);
    expect(core.options['effects'], [9003]);
    await press(t, find.text('EN'));
    await press(t, find.text('Planet'));
    expect(find.textContaining('Inherits global rewards'), findsOneWidget);
    await pickReward(t, 9001);
    await saveRewards(t);
    expect(core.targets.single['effects'], [1431, 9001]);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('global Buzzard needs only the last free slot', (t) async {
    final existing = List.generate(31, (i) => i + 1);
    final core = await boot(t, globalEffects: existing, start: 8);
    await pickReward(t, 9003);
    expect(find.text('32 / 32'), findsOneWidget);
    await saveRewards(t);
    expect(core.options['effects'], [...existing, 9003]);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('ship decor saves and resets without a fireworks override', (
    t,
  ) async {
    final core = await boot(
      t,
      globalEffects: [9003],
      start: 9,
      events: [
        {
          'id32': 582317299,
          'eventId': 1501141,
          'effectIds': [],
          'planetIndices': [],
        },
      ],
    );
    await press(t, find.text('飞船装饰'));
    await press(t, find.byKey(const ValueKey('decor-both')));
    expect(find.textContaining('烟火'), findsNothing);
    expect(find.byKey(const ValueKey('fireworks-true')), findsNothing);
    expect(find.text('官方活动 · 清算节'), findsOneWidget);
    await shot(t, '16-ship-decor');
    await press(t, find.text('保存全星系设置'));
    expect(core.options['shipDecor'], 'both');
    expect(core.options.containsKey('earthFireworks'), isFalse);
    expect(core.options['effects'], [9003]);
    await press(t, find.byKey(const ValueKey('decor-off')));
    await press(t, find.text('保存全星系设置'));
    expect(core.options['shipDecor'], 'off');
    expect(core.options.containsKey('earthFireworks'), isFalse);
    await press(t, find.byKey(const ValueKey('decor-null')));
    await press(t, find.text('保存全星系设置'));
    expect(core.options.containsKey('shipDecor'), isFalse);
    expect(core.options['effects'], [9003]);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('ship decor respects unknown snapshots', (t) async {
    await boot(
      t,
      start: 9,
      small: true,
      events: [
        {'effectIds': [], 'planetIndices': []},
      ],
    );
    await press(t, find.text('飞船装饰'));
    expect(find.text('官方活动 · 等待同步'), findsOneWidget);
    await press(t, find.byKey(const ValueKey('decor-liberty_day')));
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('ship decor warns about the 8 event limit', (t) async {
    final core = await boot(
      t,
      start: 9,
      small: true,
      events: List.generate(8, (i) => {'id32': i, 'effectIds': []}),
    );
    await press(t, find.text('飞船装饰'));
    await press(t, find.byKey(const ValueKey('decor-festival_of_reckoning')));
    expect(find.textContaining('前 8 个活动位置不足'), findsOneWidget);
    await press(t, find.text('撤销修改'));
    expect(core.options, isEmpty);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('galaxy rules draft survives saving rewards', (t) async {
    final core = await boot(t, start: 9);
    await press(t, find.text('15 s'));
    await shot(t, '10-galaxy');
    await openSection(t, 8);
    await pickReward(t, 9003);
    await saveRewards(t);
    expect(core.options['effects'], [9003]);
    expect(core.options['poll'], isNot(15));
    await openSection(t, 9);
    await press(t, find.text('词条数值'));
    await press(t, find.byIcon(Icons.edit_outlined).hitTestable().first);
    await press(
      t,
      find.descendant(
        of: find.byType(AlertDialog).last,
        matching: find.byType(FilledButton),
      ),
    );
    await press(t, find.text('保存全星系设置'));
    expect(core.options['effects'], [9003]);
    expect(core.options['poll'], 15);
    expect(core.options['values'].length, 1);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets(
    'add planet can use hidden terrain and re-edit it without touching native overrides',
    (t) async {
      final core = await boot(t, small: true);
      await press(t, find.text('添加星球'));
      await press(t, find.byKey(const ValueKey('create-new-planet')));
      await press(t, find.text('隐藏地形 165'));
      await t.enterText(find.byType(TextField).last, '针叶林 planet_277');
      await t.pumpAndSettle();
      await press(t, find.text('针叶林 · PINE TAR'));
      expect(find.text('新星球编号'), findsOneWidget);
      await t.enterText(find.byType(TextFormField).last, '127');
      await t.pumpAndSettle();
      expect(find.text('编号已存在，请选择其他编号'), findsOneWidget);
      await t.enterText(find.byType(TextFormField).last, '501');
      await t.pumpAndSettle();
      await press(
        t,
        find.descendant(
          of: find.byType(AlertDialog).last,
          matching: find.byType(FilledButton),
        ),
      );
      expect(find.textContaining('隐藏地形 · 针叶林 · PINE TAR'), findsOneWidget);
      expect(core.targets.single['planet'], 127);
      await press(t, find.text('保存方案'));
      final saved = core.targets.single;
      expect(saved['planet'], 501);
      expect(saved['atlas']['new'], true);
      expect(saved['atlas']['terrain'], 2994862260);
      expect(saved['atlas']['name'], 'PINE TAR');
      expect(core.terrainPlan, isNull);

      await press(t, find.text('地形切换'));
      await press(t, find.byKey(const ValueKey('terrain-entry')));
      await press(t, find.text('PINE TAR · #501'));
      await press(t, find.text('指定本星球地形'));
      expect(find.text('独有地貌 19'), findsOneWidget);
      await press(t, find.text('隐藏地形 165'));
      await t.enterText(find.byType(TextField).last, '针叶林');
      await t.pumpAndSettle();
      await press(t, find.byKey(const ValueKey('terrain-choice-539364379')));
      await press(t, find.text('保存方案'));
      expect(core.targets.single['atlas']['terrain'], 539364379);
      expect(core.targets.single['atlas']['name'], 'WORTHY I');
      expect(core.terrainPlan, isNull);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'new planet from terrain picker does not apply a change to the original planet',
    (t) async {
      final core = await boot(t);
      await press(t, find.text('地形切换'));
      await press(t, find.byKey(const ValueKey('terrain-hidden')));
      await t.enterText(find.byType(TextField).last, '2994862260');
      await t.pumpAndSettle();
      await press(t, find.text('针叶林 · PINE TAR'));
      await press(t, find.text('用此地形新建星球'));
      expect(find.text('新星球编号'), findsOneWidget);
      await press(
        t,
        find.descendant(
          of: find.byType(AlertDialog).last,
          matching: find.byType(FilledButton),
        ),
      );
      await press(t, find.text('保存方案'));
      final saved = core.targets.single;
      expect(core.atlas['worlds']['${saved["planet"]}'], isNull);
      expect(saved['atlas']['terrain'], 2994862260);
      expect(saved['atlas']['new'], isTrue);
      expect(core.terrainPlan, isNull);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'new from map shares the picker and keeps native planets untouched',
    (t) async {
      final core = await boot(
        t,
        plans: [
          {
            'planet': 501,
            'enabled': true,
            'effects': <int>[],
            'atlas': {
              'new': true,
              'terrain': 2994862260,
              'x': 0.5,
              'y': 0.5,
              'name': 'PINE TAR',
            },
          },
        ],
      );
      await press(t, find.text('星图'));
      await press(t, find.byTooltip('新建星球'));
      await press(t, find.text('独有地貌 19'));
      await t.enterText(find.byType(TextField).last, 'WORTHY I');
      await t.pumpAndSettle();
      await press(t, find.byKey(const ValueKey('terrain-choice-539364379')));
      await t.enterText(find.byType(TextFormField).last, '501');
      await t.pumpAndSettle();
      expect(find.text('编号已存在，请选择其他编号'), findsOneWidget);
      await t.enterText(find.byType(TextFormField).last, '502');
      await t.pumpAndSettle();
      await press(
        t,
        find.descendant(
          of: find.byType(AlertDialog).last,
          matching: find.byType(FilledButton),
        ),
      );
      await press(t, find.text('保存方案'));
      final saved = core.targets.single;
      expect(saved['planet'], 502);
      expect(saved['atlas']['terrain'], 539364379);
      expect([saved['atlas']['x'], saved['atlas']['y']], isNot([0.5, 0.5]));
      expect(core.terrainPlan, isNull);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'atlas narrow planet editor, trial choices, map options and review',
    (t) async {
      final core = await boot(t, small: true);
      await press(t, find.text('编辑'));
      await press(t, find.text('星球奖励战备'));
      await t.enterText(find.byType(TextField).last, '9010');
      await t.pumpAndSettle();
      await press(t, find.textContaining('#9010'));
      await press(t, find.text('星图参数'));
      await press(t, find.text('指定本星球地形'));
      expect(find.textContaining(' · #127'), findsWidgets);
      expect(find.byKey(const ValueKey('terrain-hidden')), findsOneWidget);
      await press(t, find.text('关闭').last);
      await press(t, find.text('缺少节点时补入休眠星'));
      await press(t, find.byTooltip('预览修改'));
      await press(t, find.text('返回编辑'));
      await press(t, find.text('保存方案'));
      expect(core.targets.single['atlas']['dormant'], true);
      expect(core.targets.single['effects'], [1431, 9010]);
      await t.pumpWidget(const SizedBox());
    },
  );
}
