import 'dart:async';
import 'package:cpv/main.dart';
import 'package:cpv/updates.dart';
import 'package:cpv/core.dart';
import 'package:cpv/expressive_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide matches;
import 'dart:io';
import 'package:flutter/services.dart';

class FakeCore implements CpvApi {
  List<dynamic> targets = [];
  final Json settings = {
    'language': 'zh',
    'theme': 'light',
    'material': 'frosted',
    'opacity': .76,
    'accent': 0,
    'useSystemProxy': false,
  };
  final Json state = {'active': false, 'ready': false, 'status': 'Ready'};
  Json inventory = {'enabled': true, 'items': [], 'customization': []};
  Json trial = {'enabled': false, 'planet': null, 'types': []};
  final Json catalog = {
    'planets': [
      {'id': 64, 'name': '生化斯坦', 'englishName': 'CYBERSTAN'},
    ],
    'effects': [
      {
        'id': 1431,
        'name': '强酸变种',
        'englishName': 'CAUSTIC STRAIN',
        'groupKey': 'enemies',
        'experimental': true,
      },
      {
        'id': 1346,
        'name': '燃烧加特林',
        'englishName': 'INCENDIARY GATLING',
        'groupKey': 'variants',
        'experimental': false,
      },
    ],
  };
  Json get initial => {
    'settings': settings,
    'state': state,
    'catalog': catalog,
    'targets': targets,
  };
  @override
  Future<dynamic> call(String method, [Json args = const {}]) async {
    switch (method) {
      case 'state':
        return state;
      case 'catalog':
        return catalog;
      case 'settings':
        settings.addAll(args);
        return settings;
      case 'buzzard_trial':
        if (args.isNotEmpty) trial = args;
        return trial;
      case 'inventory_preview':
        if (args.isNotEmpty) inventory = args;
        return inventory;
      case 'save_target':
        targets = [args['target']];
        return targets;
      default:
        return true;
    }
  }

  @override
  Future<void> close() async {}
}

class DelayedCertificateCore extends FakeCore {
  final certificate = Completer<dynamic>();
  @override
  Future<dynamic> call(String method, [Json args = const {}]) =>
      method == 'install_certificate'
      ? certificate.future
      : super.call(method, args);
}

const sporeGroup = {
  'key': 'variant-1244',
  'faction': 2,
  'nameZhHans': '孢裂变种',
  'nameZhHant': '孢裂變種',
  'nameEn': 'Spore Burst Strain',
  'effectIds': [1244, 1386],
  'aliases': ['bugs_gloom'],
  'basis': 'hostops-menu',
};

const invasionGroup = {
  'key': 'variant-1413',
  'faction': 4,
  'nameZhHans': '入侵舰队',
  'nameZhHant': '入侵艦隊',
  'nameEn': 'Invasion Fleet',
  'effectIds': [1413],
  'basis': 'hostops-menu',
};

void main() {
  testWidgets('color picker synchronizes HEX, RGB and transparency', (
    tester,
  ) async {
    Color? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await showDialog<Color>(
              context: context,
              builder: (_) => const CustomThemeColorDialog(
                initial: Color(0xff1778ff),
                english: true,
              ),
            ),
            child: const Text('Choose'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), '#33CC66');
    await tester.pump();
    expect(tester.widget<TextField>(fields.at(2)).controller!.text, '204');
    await tester.enterText(fields.at(1), '64');
    await tester.pump();
    expect(tester.widget<TextField>(fields.at(0)).controller!.text, '#40CC66');
    await tester.tap(find.bySemanticsLabel('Color opacity'));
    await tester.pump();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(ExpressiveTheme.hex(result!), '#40CC66');
    expect(result!.a, closeTo(.5, .01));
  });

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
  test('bilingual name and ID search', () {
    final row = {
      'id': 1431,
      'name': '强酸变种',
      'englishName': 'CAUSTIC STRAIN',
      'aliases': ['bugs_acid'],
    };
    expect(matches(row, '强酸'), isTrue);
    expect(matches(row, 'caustic'), isTrue);
    expect(matches(row, '1431'), isTrue);
    expect(matches(row, 'bugs_acid'), isTrue);
    expect(matches(row, 'other'), isFalse);
  });

  testWidgets('legacy card images do not change planet cards', (tester) async {
    tester.view.physicalSize = const Size(900, 650);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final core = FakeCore()
      ..targets = [
        {'planet': 64, 'effects': <int>[], 'enabled': true},
        {'planet': 65, 'effects': <int>[], 'enabled': true},
      ];
    core.settings['cardImages'] = {
      '64': 'missing-64.png',
      '65': 'missing-65.png',
    };
    await tester.pumpWidget(
      CpvApp(core: core, initial: core.initial, nativeWindow: false),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('卡片封面'), findsNothing);
    expect(core.settings['cardImages'], {
      '64': 'missing-64.png',
      '65': 'missing-65.png',
    });
    expect(core.targets.length, 2);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'armory keeps weapon selections across searches and saves bulk mode',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final core = FakeCore();
      core.inventory['remove'] = [2112173638];
      await tester.runAsync(
        () => rootBundle.loadString('assets/armory_catalog.json'),
      );
      await tester.pumpWidget(
        CpvApp(core: core, initial: core.initial, nativeWindow: false),
      );
      await tester.tap(find.byIcon(Icons.inventory_2_outlined));
      await tester.pumpAndSettle();
      final weaponButton = find.widgetWithText(FilledButton, '选武器');
      for (
        var attempt = 0;
        attempt < 20 &&
            tester.widget<FilledButton>(weaponButton).onPressed == null;
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        await tester.pump();
      }
      expect(tester.widget<FilledButton>(weaponButton).onPressed, isNotNull);
      expect(find.text('隐藏的物品 ID'), findsNothing);
      await tester.ensureVisible(weaponButton);
      await tester.tap(find.text('选武器'));
      await tester.pumpAndSettle();
      final weaponSearch = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(weaponSearch, 'FAF-14');
      await tester.pumpAndSettle();
      expect(find.textContaining('仅查看，需通过战略配备使用'), findsOneWidget);
      expect(
        tester
            .widget<CheckboxListTile>(find.byType(CheckboxListTile))
            .onChanged,
        isNull,
      );
      await tester.enterText(weaponSearch, '切变');
      await tester.pumpAndSettle();
      await tester.tap(find.text('LAS-22 切变'));
      await tester.pumpAndSettle();
      await tester.enterText(weaponSearch, 'AR-23');
      await tester.pumpAndSettle();
      await tester.tap(find.text('AR-23 解放者'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认选择（2）'));
      await tester.pumpAndSettle();
      expect(find.text('LAS-22 切变、AR-23 解放者'), findsOneWidget);
      await tester.tap(find.text('解锁所有武器（本地预览）'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('保存方案'));
      await tester.tap(find.text('保存方案'));
      await tester.pumpAndSettle();
      expect((core.inventory['items'] as List).map((row) => row['mixId']), [
        2112173638,
        2852344585,
      ]);
      expect(core.inventory['unlockAllWeapons'], true);
      expect(core.inventory.containsKey('remove'), isFalse);
      await tester.ensureVisible(find.text('浏览配件'));
      await tester.tap(find.text('浏览配件'));
      await tester.pumpAndSettle();
      final search = find.byType(TextField).last;
      await tester.enterText(search, '4倍瞄具');
      await tester.pumpAndSettle();
      expect(find.text('4 倍瞄具'), findsOneWidget);
      await tester.enterText(search, 'COMBAT SCOPE 4x');
      await tester.pumpAndSettle();
      expect(find.text('4 倍瞄具'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('Buzzard trial is local, separate and reversible', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final core = FakeCore();
    final inventory = core.inventory;
    Future<void> openTrial() async {
      await tester.tap(find.byIcon(Icons.science_outlined));
      final loaded = find.byKey(const ValueKey('trial-planet'));
      for (
        var attempt = 0;
        attempt < 20 && loaded.evaluate().isEmpty;
        attempt++
      ) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
      }
      expect(loaded, findsOneWidget);
      await tester.pumpAndSettle();
    }

    core.settings['animations'] = false;
    await tester.pumpWidget(
      CpvApp(core: core, initial: core.initial, nativeWindow: false),
    );
    await tester.pumpAndSettle();
    await openTrial();
    expect(find.textContaining('只对自己有效'), findsOneWidget);
    expect(find.byKey(const ValueKey('buzzard-155')), findsNothing);
    expect(find.textContaining('共用重新武装 #155'), findsOneWidget);
    final apply = find.byKey(const ValueKey('trial-apply'));
    expect(tester.widget<FilledButton>(apply).onPressed, isNull);
    await tester.tap(find.byKey(const ValueKey('trial-planet')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('生化斯坦'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();
    expect(find.textContaining('8 / 8'), findsOneWidget);
    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(apply).onPressed, isNull);
    await tester.tap(find.byKey(const ValueKey('buzzard-20')));
    await tester.pumpAndSettle();
    await tester.tap(apply);
    await tester.pumpAndSettle();
    expect(core.trial, {
      'enabled': true,
      'planet': 64,
      'types': [20],
    });
    await tester.tap(find.byIcon(Icons.dashboard_outlined));
    await tester.pumpAndSettle();
    await openTrial();
    expect(find.textContaining('生化斯坦 · #64'), findsOneWidget);
    expect(
      tester
          .widget<CheckboxListTile>(find.byKey(const ValueKey('buzzard-20')))
          .value,
      isTrue,
    );
    core.state['active'] = true;
    core.state['health'] = {
      'buzzard_trial': {
        'planet': 64,
        'types': [20],
        'items': 'ready',
        'effects': 'ready',
        'status': 'local_response',
      },
    };
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.textContaining('已加入本机战况'), findsOneWidget);
    await tester.runAsync(
      () => precacheImage(
        const AssetImage('assets/cpv.png'),
        tester.element(find.byType(Image).first),
      ),
    );
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('previews/03-buzzard-trial.png'),
    );
    tester.view.physicalSize = const Size(900, 650);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('trial-disable')));
    await tester.pumpAndSettle();
    expect(core.trial, {
      'enabled': false,
      'planet': 64,
      'types': [20],
    });
    expect(core.targets, isEmpty);
    expect(core.inventory, same(inventory));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('planet plans open the offline terrain preview', (tester) async {
    final core = FakeCore();
    await tester.pumpWidget(
      CpvApp(core: core, initial: core.initial, nativeWindow: false),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('地形预览'));
    await tester.pumpAndSettle();
    expect(find.text('离线地形预览'), findsOneWidget);
    expect(find.text('打开地形目录'), findsOneWidget);
    expect(find.text('打开 WarInfo 快照'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(core.targets, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('hidden stratagems can be searched without changing inventory', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final core = FakeCore();
    final original = Map<String, dynamic>.of(core.inventory);
    await tester.runAsync(
      () => rootBundle.loadString('assets/armory_catalog.json'),
    );
    await tester.pumpWidget(
      CpvApp(core: core, initial: core.initial, nativeWindow: false),
    );
    await tester.tap(find.byIcon(Icons.inventory_2_outlined));
    await tester.pumpAndSettle();
    final button = find.ancestor(
      of: find.textContaining('浏览隐藏战备'),
      matching: find.byType(OutlinedButton),
    );
    for (
      var attempt = 0;
      attempt < 20 && tester.widget<OutlinedButton>(button).onPressed == null;
      attempt++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump();
    }
    expect(find.text('浏览隐藏战备（10）'), findsOneWidget);
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    final search = find.descendant(
      of: dialog,
      matching: find.byType(TextField),
    );
    await tester.enterText(search, 'BOMBER. GUNPODS');
    await tester.pumpAndSettle();
    expect(find.textContaining('TypeID 109'), findsOneWidget);
    await tester.enterText(search, '禿鷹迷你核彈空襲');
    await tester.pumpAndSettle();
    expect(find.text('“秃鹫”迷你核打击'), findsOneWidget);
    expect(find.textContaining('TypeID 156'), findsOneWidget);
    expect(find.textContaining('内部名译名'), findsNothing);
    await tester.enterText(search, '1559561860');
    await tester.pumpAndSettle();
    expect(find.textContaining('2659811575'), findsOneWidget);
    await tester.enterText(search, '2659811575');
    await tester.pumpAndSettle();
    expect(find.textContaining('类型待确认'), findsOneWidget);
    expect(find.textContaining('社区译名'), findsOneWidget);
    expect(
      find.descendant(of: dialog, matching: find.byType(CheckboxListTile)),
      findsNothing,
    );
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(core.inventory, original);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  test('heartbeat alone does not rebuild the workspace', () {
    expect(
      stateFingerprint({
        'active': true,
        'health': {'updated': 1, 'rewrites': 0},
      }),
      stateFingerprint({
        'active': true,
        'health': {'updated': 2, 'rewrites': 0},
      }),
    );
    expect(
      stateFingerprint({
        'active': true,
        'health': {'updated': 1, 'rewrites': 0},
      }),
      isNot(
        stateFingerprint({
          'active': true,
          'health': {'updated': 2, 'rewrites': 1},
        }),
      ),
    );
  });
  testWidgets(
    'planet creation, filtered effect selection and language switch',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final core = FakeCore();
      await tester.pumpWidget(
        CpvApp(core: core, initial: core.initial, nativeWindow: false),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('添加星球'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'cyberstan');
      await tester.pumpAndSettle();
      await tester.tap(find.text('生化斯坦'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '强酸');
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Checkbox).last);
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(find.byType(Checkbox).last).value, isTrue);
      await tester.tap(find.text('保存方案'));
      await tester.pumpAndSettle();
      expect(core.targets.single['effects'], [1431]);
      expect(find.text('生化斯坦'), findsOneWidget);
      await tester.tap(find.text('EN'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Planet plans'), findsAtLeastNWidgets(1));
      expect(core.settings['language'], 'en');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('planet plans save and remove effects entered directly by ID', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final core = FakeCore();
    await tester.pumpWidget(
      CpvApp(core: core, initial: core.initial, nativeWindow: false),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加星球'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('生化斯坦'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '燃烧');
    await tester.pumpAndSettle();
    final manualField = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );

    await tester.tap(find.text('按 ID 添加'));
    await tester.pumpAndSettle();
    for (final input in ['0', '0x20', '2147483648']) {
      await tester.enterText(manualField, input);
      await tester.tap(find.text('添加'));
      await tester.pumpAndSettle();
      expect(find.text('请输入 1 至 2,147,483,647 的整数 ID。'), findsOneWidget);
    }
    await tester.enterText(manualField, '#1431');
    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();
    expect(find.text('强酸变种'), findsOneWidget);

    await tester.tap(find.text('按 ID 添加'));
    await tester.pumpAndSettle();
    await tester.enterText(manualField, '1431');
    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();
    expect(find.text('已选择效果 #1431。'), findsOneWidget);
    await tester.enterText(manualField, '987654');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('未收录效果 #987654'), findsOneWidget);

    await tester.tap(find.text('保存方案'));
    await tester.pumpAndSettle();
    expect(core.targets.single['effects'], [1431, 987654]);

    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    final unlisted = find.widgetWithText(ListTile, '未收录效果 #987654');
    final checkbox = find.descendant(
      of: unlisted,
      matching: find.byType(Checkbox),
    );
    expect(tester.widget<Checkbox>(checkbox).value, isTrue);
    await tester.tap(checkbox);
    await tester.pumpAndSettle();
    expect(unlisted, findsNothing);
    await tester.tap(find.text('保存方案'));
    await tester.pumpAndSettle();
    expect(core.targets.single['effects'], [1431]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('open planet editor reflects a refreshed effect catalog', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final core = FakeCore()
      ..targets = [
        {
          'planet': 64,
          'effects': [1431, 90001],
        },
      ];
    await tester.pumpWidget(
      CpvApp(core: core, initial: core.initial, nativeWindow: false),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑'));
    await tester.pumpAndSettle();
    expect(find.text('未收录效果 #90001'), findsOneWidget);

    core.catalog['effects'] = [
      ...(core.catalog['effects'] as List),
      {
        'id': 90001,
        'name': '未确认效果 #90001',
        'englishName': 'Unresolved effect #90001',
        'groupKey': 'stratagems',
        'effectType': 32,
        'experimental': true,
      },
    ];
    core.state['catalogUpdated'] = 1;
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('未收录效果 #90001'), findsNothing);
    final registered = find.widgetWithText(ListTile, '未确认效果 #90001');
    expect(registered, findsOneWidget);
    final checkbox = find.descendant(
      of: registered,
      matching: find.byType(Checkbox),
    );
    expect(tester.widget<Checkbox>(checkbox).value, isTrue);

    await tester.tap(find.text('保存方案'));
    await tester.pumpAndSettle();
    expect(core.targets.single['effects'], [1431, 90001]);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'variant groups fill missing IDs, toggle as a group and save exact IDs',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final core = FakeCore()
        ..targets = [
          {
            'planet': 64,
            'effects': [1386, 987654],
          },
        ];
      core.catalog['variantGroups'] = [sporeGroup, invasionGroup];
      await tester.pumpWidget(
        CpvApp(core: core, initial: core.initial, nativeWindow: false),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑'));
      await tester.pumpAndSettle();
      final editor = find.byType(PlanetEditor);
      final search = find.descendant(
        of: editor,
        matching: find.byType(TextField),
      );
      await tester.enterText(search, '孢裂變種');
      await tester.pumpAndSettle();
      final group = find.byKey(const ValueKey('variant-1244'));
      final checkbox = find.descendant(
        of: group,
        matching: find.byType(Checkbox),
      );
      expect(tester.widget<Checkbox>(checkbox).value, isNull);
      expect(find.textContaining('1/2'), findsOneWidget);
      await tester.tap(checkbox);
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(checkbox).value, isTrue);
      expect(find.textContaining('3 / 32'), findsOneWidget);
      await tester.tap(group);
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(checkbox).value, isFalse);
      expect(find.textContaining('1 / 32'), findsOneWidget);
      await tester.tap(group);
      await tester.pumpAndSettle();

      await tester.tap(find.text('变种组合'));
      await tester.pumpAndSettle();
      await tester.enterText(search, '#1413');
      await tester.pumpAndSettle();
      final invasion = find.byKey(const ValueKey('variant-1413'));
      await tester.tap(invasion);
      await tester.pumpAndSettle();
      expect(find.text('按 ID 添加'), findsOneWidget);
      await tester.tap(find.text('保存方案'));
      await tester.pumpAndSettle();
      final target = core.targets.single;
      expect(target['effects'], [987654, 1244, 1386, 1413]);
      expect(target['explicit_effects'], isTrue);
      expect(target['variant_groups'], ['variant-1244', 'variant-1413']);
      expect(find.textContaining('孢裂变种 · 入侵舰队'), findsOneWidget);
      await tester.tap(find.text('编辑'));
      await tester.pumpAndSettle();
      expect(find.textContaining('整组套用'), findsNWidgets(2));
      await tester.tap(find.text('单条词条'));
      await tester.pumpAndSettle();
      await tester.enterText(search, '#1244');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, '未收录效果 #1244'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存方案'));
      await tester.pumpAndSettle();
      expect(core.targets.single['effects'], [987654, 1386, 1413]);
      expect(core.targets.single['variant_groups'], ['variant-1413']);
      // Plans from before group metadata existed still have all the IDs.
      await tester.pumpWidget(const SizedBox());
      core.targets.single.remove('variant_groups');
      await tester.pumpWidget(
        CpvApp(core: core, initial: core.initial, nativeWindow: false),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑'));
      await tester.pumpAndSettle();
      await tester.enterText(search, '#1413');
      await tester.pumpAndSettle();
      expect(find.textContaining('单独选择'), findsOneWidget);
      await tester.tap(invasion);
      await tester.pumpAndSettle();
      expect(find.textContaining('整组套用'), findsOneWidget);
      await tester.tap(find.text('保存方案'));
      await tester.pumpAndSettle();
      expect(core.targets.single['effects'], [987654, 1386, 1413]);
      expect(core.targets.single['variant_groups'], ['variant-1413']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'group overflow changes nothing and a one-ID group can fill slot 32',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final original = List.generate(31, (index) => 90000 + index);
      final core = FakeCore()
        ..targets = [
          {'planet': 64, 'effects': original},
        ];
      core.catalog['variantGroups'] = [sporeGroup, invasionGroup];
      core.catalog['referenceEffects'] = [
        {'id': 1386, 'name': '孢裂图标', 'catalogMissing': true},
      ];
      await tester.pumpWidget(
        CpvApp(core: core, initial: core.initial, nativeWindow: false),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑'));
      await tester.pumpAndSettle();
      final group = find.byKey(const ValueKey('variant-1244'));
      final checkbox = find.descendant(
        of: group,
        matching: find.byType(Checkbox),
      );
      expect(find.textContaining('当前目录缺少 #1386'), findsOneWidget);
      await tester.tap(checkbox);
      await tester.pumpAndSettle();
      expect(find.text('最多选择 32 个效果'), findsOneWidget);
      expect(tester.widget<Checkbox>(checkbox).value, isFalse);
      expect(find.textContaining('31 / 32'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('variant-1413')));
      await tester.pumpAndSettle();
      expect(find.textContaining('32 / 32'), findsOneWidget);
      await tester.tap(find.text('保存方案'));
      await tester.pumpAndSettle();
      expect(core.targets.single['effects'], [...original, 1413]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('direct effect ID entry shares the planet selection limit', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlanetEditor(
            target: {
              'planet': 1,
              'effects': List<int>.generate(32, (i) => i + 1),
            },
            effects: const [],
            planets: const [],
            en: true,
          ),
        ),
      ),
    );
    final addById = find.widgetWithText(OutlinedButton, 'Add by ID');
    expect(tester.widget<OutlinedButton>(addById).onPressed, isNull);
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    expect(tester.widget<OutlinedButton>(addById).onPressed, isNotNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'filter factions, inspect a group, and keep the draft across a catalog refresh',
    (tester) async {
      tester.view.physicalSize = const Size(900, 650);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final core = FakeCore()
        ..targets = [
          {
            'planet': 64,
            'effects': [1244],
          },
        ];
      core.settings['language'] = 'en';
      core.catalog['variantGroups'] = [sporeGroup, invasionGroup];
      core.catalog['referenceEffects'] = [
        {
          'id': 1386,
          'name': '孢裂图标',
          'englishName': 'Spore icon',
          'catalogMissing': true,
        },
      ];
      (core.catalog['planets'] as List).first['originalEffects'] = [1386, 1373];
      await tester.pumpWidget(
        CpvApp(core: core, initial: core.initial, nativeWindow: false),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Variant groups'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('variant-faction')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Terminid').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('variant-1413')), findsNothing);
      await tester.tap(find.byTooltip('View group members'));
      await tester.pumpAndSettle();
      expect(find.text('Spore icon'), findsOneWidget);
      await tester.tap(find.text('Add group'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Missing from current catalog: #1386'),
        findsOneWidget,
      );
      expect(find.textContaining('2 original, 3 / 32 merged'), findsOneWidget);
      core.catalog['referenceEffects'] = [];
      core.catalog['effects'] = [
        {'id': 1244, 'name': '孢裂变种'},
        {'id': 1386, 'name': '孢裂图标'},
      ];
      core.state['catalogUpdated'] = 2;
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.textContaining('Missing from current catalog'), findsNothing);
      expect(find.textContaining('Linked'), findsOneWidget);
      await tester.tap(find.text('Save plan'));
      await tester.pumpAndSettle();
      expect(core.targets.single['variant_groups'], ['variant-1244']);
      expect(core.targets.single['effects'], [1244, 1386]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('temporary stratagem warning allows saving multiple entries', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Json? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlanetEditor(
            target: {
              'planet': 1,
              'effects': [1129, 1143],
              'enabled': true,
            },
            effects: const [
              {'id': 1129, 'effectType': 32, 'name': '战备 A'},
              {'id': 1143, 'effectType': 32, 'name': '战备 B'},
            ],
            planets: const [],
            en: false,
            onSave: (draft) async {
              saved = draft;
            },
          ),
        ),
      ),
    );
    expect(find.textContaining('游戏内的临时配发战备有数量限制'), findsOneWidget);
    await tester.tap(find.text('保存方案'));
    await tester.pumpAndSettle();
    expect(saved?['effects'], [1129, 1143]);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('weather preserves unrelated effects and only one storm', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlanetEditor(
            target: {
              'planet': 1,
              'effects': [1346],
              'enabled': true,
            },
            effects: const [],
            planets: const [],
            en: true,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Weather'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Exostorm I'));
    await tester.pumpAndSettle();
    expect(find.text('2 / 32  effects'), findsOneWidget);
    await tester.tap(find.text('Exostorm II · Experimental'));
    await tester.pumpAndSettle();
    expect(find.text('2 / 32  effects'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('connection shows the skipped group and clears it on recovery', (
    tester,
  ) async {
    final core = FakeCore();
    core.state['health'] = {
      'effect_report': {
        'unavailable_effects': {
          '64': [1386],
        },
        'skipped_groups': {
          '64': [
            [1244, 1386],
          ],
        },
      },
    };
    await tester.pumpWidget(
      CpvApp(core: core, initial: core.initial, nativeWindow: false),
    );
    await tester.tap(find.byIcon(Icons.cable_rounded));
    await tester.pumpAndSettle();
    expect(find.textContaining('#64 · 目录缺少 · #1386'), findsOneWidget);
    expect(find.textContaining('#64 · 已跳过整组 · #1244 + #1386'), findsOneWidget);
    core.state['health'] = {'effect_report': <String, dynamic>{}};
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.textContaining('已跳过整组'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('certificate actions align and diagnostics retain icon widgets', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final core = FakeCore();
    await tester.pumpWidget(
      CpvApp(core: core, initial: core.initial, nativeWindow: false),
    );
    await tester.tap(find.byIcon(Icons.cable_rounded));
    await tester.pumpAndSettle();
    final y = tester.getCenter(find.text('生成证书')).dy;
    expect((tester.getCenter(find.text('安装信任')).dy - y).abs(), lessThan(1));
    expect((tester.getCenter(find.text('移除信任')).dy - y).abs(), lessThan(1));
    await tester.tap(find.byIcon(Icons.tune_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.text('诊断与日志').first);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('运行诊断'),
      500,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.byIcon(Icons.fact_check_outlined), findsOneWidget);
    expect(
      find.descendant(
        of: find.widgetWithText(OutlinedButton, '导出诊断日志'),
        matching: find.byIcon(Icons.download),
      ),
      findsOneWidget,
    );
    expect(find.textContaining('昼夜、傍晚'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
    'certificate authorization progress remains until the request finishes',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final core = DelayedCertificateCore();
      core.state['certificateExists'] = true;
      await tester.pumpWidget(
        CpvApp(core: core, initial: core.initial, nativeWindow: false),
      );
      await tester.tap(find.byIcon(Icons.cable_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text('安装信任'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 220));
      expect(find.text('安装本机证书'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsWidgets);
      core.certificate.completeError(Exception('已取消 Windows 授权'));
      await tester.pumpAndSettle();
      expect(find.text('安装本机证书'), findsNothing);
      expect(find.textContaining('已取消 Windows 授权'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'about shows author and repository and update prompt contains release notes and mirror downloads',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final core = FakeCore();
      final updates = UpdateClient(
        fetch: (uri) async {
          if (uri.host == 'api.github.com') {
            throw const FormatException('blocked GitHub');
          }
          return {
            'schema': 1,
            'repository': projectRepository,
            'version': '2.0.3',
            'asset': 'CPV_2.0.3.exe',
            'notes': '修复更新日志',
            'sha256': '',
          };
        },
      );
      await tester.pumpWidget(
        CpvApp(
          core: core,
          initial: core.initial,
          nativeWindow: false,
          updates: updates,
          version: '2.0.2',
        ),
      );
      await tester.tap(find.byIcon(Icons.tune_rounded));
      await tester.pumpAndSettle();
      await tester.tap(find.text('关于与更新').first);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('检查更新'),
        500,
        scrollable: find.byType(Scrollable).last,
      );
      expect(find.text('作者: 127MU'), findsOneWidget);
      expect(find.text(projectUri.toString()), findsOneWidget);
      await tester.ensureVisible(find.text('检查更新'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();
      expect(find.text('发现新版本 2.0.3'), findsOneWidget);
      expect(find.text('修复更新日志'), findsOneWidget);
      expect(find.text('GitHub 下载'), findsOneWidget);
      expect(find.text('镜像 1 下载'), findsOneWidget);
      expect(find.text('镜像 2 下载'), findsOneWidget);
      await tester.tap(find.text('稍后再说'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets('responsive pages and expressive appearance previews', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final core = FakeCore();
    core.settings['animations'] = false;
    core.targets = [
      {
        'planet': 64,
        'effects': [1431, 1346],
        'enabled': true,
        'campaign': true,
      },
    ];
    await tester.pumpWidget(
      CpvApp(
        core: core,
        initial: core.initial,
        nativeWindow: false,
        version: '2.0.1',
      ),
    );
    await tester.pumpAndSettle();
    // Image decoding can complete after pumpAndSettle in a cold test process.
    // Wait for the logo before capturing the preview in both isolated and full runs.
    await tester.runAsync(
      () => precacheImage(
        const AssetImage('assets/cpv.png'),
        tester.element(find.byType(Image).first),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      (tester.widget<GridView>(find.byType(GridView)).gridDelegate
              as SliverGridDelegateWithFixedCrossAxisCount)
          .crossAxisCount,
      4,
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('previews/01-plans-light.png'),
    );
    for (final icon in [
      Icons.auto_awesome_mosaic_outlined,
      Icons.cable_rounded,
      Icons.tune_rounded,
    ]) {
      await tester.tap(find.byIcon(icon));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    await tester.scrollUntilVisible(
      find.text('卡片样式'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('卡片样式'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('实色'),
      300,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    expect(find.text('液态玻璃'), findsNothing);
    await tester.tap(find.text('实色'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('颜色模式'),
      -500,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('深色').last);
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('previews/02-appearance-dark.png'),
    );
    tester.view.physicalSize = const Size(900, 650);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byIcon(Icons.dashboard_outlined));
    await tester.pumpAndSettle();
    expect(
      (tester.widget<GridView>(find.byType(GridView)).gridDelegate
              as SliverGridDelegateWithFixedCrossAxisCount)
          .crossAxisCount,
      3,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
