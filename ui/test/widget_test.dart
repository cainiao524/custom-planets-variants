import 'package:cpv/planet_atlas.dart';
import 'dart:async';
import 'dart:convert';
import 'package:cpv/main.dart';
import 'package:cpv/core.dart';
import 'package:cpv/terrain_preview.dart';
import 'package:cpv/expressive_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide matches;
import 'dart:io';
import 'package:flutter/services.dart';

class _StartupClient extends Fake implements HttpClient {
  final List<Uri> requests = [];

  @override
  set connectionTimeout(Duration? timeout) {}
  @override
  set maxConnectionsPerHost(int? limit) {}

  @override
  set findProxy(String Function(Uri)? f) {}

  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    requests.add(url);
    throw const SocketException('Offline test');
  }

  @override
  void close({bool force = false}) {}
}

class FakeCore implements CpvApi {
  static final options =
      (jsonDecode(
                File('assets/armory_catalog.json').readAsStringSync(),
              )['hiddenStratagems']
              as List)
          .where(
            (e) =>
                e['key'].startsWith('buzzard-') && e['extraStratagemId'] == 155,
          )
          .toList();
  List<dynamic> targets = [];
  final Json settings = {
    'language': 'zh',
    'theme': 'light',
    'material': 'frosted',
    'opacity': .76,
    'accent': 3,
    'palette': 'tonalSpot',
    'useSystemProxy': false,
  };
  final Json state = {'active': false, 'ready': false, 'status': 'Ready'};
  Json inventory = {'enabled': true, 'items': [], 'customization': []};
  Json trial = {'enabled': false, 'planet': null, 'types': []};
  Json? terrainPlan;
  Json? terrainSnapshot;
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
    'buzzardTrial': trial,
    'buzzardOptions': options,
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
      case 'terrain':
        if (args.containsKey('plan')) {
          terrainPlan = args['plan'];
          return terrainPlan;
        }
        return {
          'catalog': jsonDecode(
            File('../assets/terrain_catalog.json').readAsStringSync(),
          ),
          'snapshot':
              terrainSnapshot ??
              jsonDecode(
                File('../assets/terrain_reference.json').readAsStringSync(),
              ),
          'plan': terrainPlan,
        };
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
      case 'galaxy':
      case 'atlas':
        return <String, dynamic>{};
      case 'restore_backup':
        targets = [
          {'planet': 64, 'effects': <int>[], 'enabled': false},
        ];
        return targets;
      case 'save_target':
        if (args['trialTypes'] != null) {
          trial = {
            'planet': args['target']['planet'],
            'enabled': (args['trialTypes'] as List).isNotEmpty,
            'types': args['trialTypes'],
          };
        }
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

Future<void> openSection(WidgetTester tester, int id) async {
  await tester.pumpAndSettle();
  final target = find.byKey(ValueKey('nav-$id'));
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> openTrialSection(WidgetTester tester) async {
  await openSection(tester, 4);
  await tester.tap(find.text('战备试验').first);
  await tester.pumpAndSettle();
}

void main() {
  test('bundled effects have bilingual descriptions', () {
    final catalog = jsonDecode(
      File('../assets/war_catalog.json').readAsStringSync(),
    );
    final patches =
        jsonDecode(File('../assets/effect_overrides.json').readAsStringSync())
            as Json;
    final rows = <String, Json>{
      for (final row in catalog['effects']) row['id'].toString(): row as Json,
    };
    patches.forEach((id, patch) {
      rows[id] = {...?rows[id], ...patch as Json};
    });
    for (final entry in rows.entries) {
      final row = entry.value;
      final details = row['stratagemDetails'];
      for (final text in [
        details?['zh'] ?? row['description'],
        details?['en'] ?? row['englishDescription'],
      ]) {
        expect(
          text is String && text.trim().isNotEmpty,
          isTrue,
          reason: entry.key,
        );
      }
    }
  });

  testWidgets('planet surges cover all factions and keep markers independent', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(730, 645));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final rows =
        (jsonDecode(
                  File('../assets/war_catalog.json').readAsStringSync(),
                )['effects']
                as List)
            .cast<Json>();
    final picked = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EffectLibrary(
            effects: rows,
            en: false,
            selected: const {},
            onToggle: picked.add,
          ),
        ),
      ),
    );
    Future<void> tap(Finder target) async {
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    final chipCount = find.byType(ChoiceChip).evaluate().length;
    final filterCount = find.byType(FilterChip).evaluate().length;
    await tap(find.byTooltip('快捷筛选'));
    await tap(find.text('全种族激增'));
    expect(find.text('18 项词条'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNWidgets(chipCount));
    expect(find.byType(FilterChip), findsNWidgets(filterCount));
    final search = find.byKey(const ValueKey('effect-search-ids'));
    for (final (word, count) in [('增加', 11), ('終結族', 9), ('光能者', 1)]) {
      await tester.enterText(search, word);
      await tester.pumpAndSettle();
      expect(find.text('$count 项词条'), findsOneWidget, reason: word);
    }
    expect(find.textContaining('#1415  ·  光能者 · 减少 -70'), findsOneWidget);
    await tester.enterText(search, '#1429');
    await tester.pumpAndSettle();
    expect(find.textContaining('终结族 · 增加 +3000'), findsOneWidget);
    await tester.enterText(search, '#1191');
    await tester.pumpAndSettle();
    expect(find.textContaining('终结族 · 零值'), findsOneWidget);
    for (final id in [1355, 1357, 1359]) {
      await tester.enterText(search, '#$id');
      await tester.pumpAndSettle();
      expect(find.textContaining('机器人 · 激增标记'), findsOneWidget);
      await tap(find.byType(Checkbox));
    }
    expect(picked, [1355, 1357, 1359]);
    await tester.enterText(search, '機器人');
    await tester.pumpAndSettle();
    expect(find.text('8 项词条'), findsOneWidget);
    await tap(find.byTooltip('快捷筛选'));
    await tap(find.text('全部效果'));
    await tester.enterText(search, '');
    await tester.pumpAndSettle();
    expect(find.text('${rows.length} 项词条'), findsOneWidget);
  });

  testWidgets(
    'directory surges use live targets and exclude repurposed markers',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 850));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final rows =
          (jsonDecode(
                    File('../assets/war_catalog.json').readAsStringSync(),
                  )['effects']
                  as List)
              .cast<Json>();
      final live = [
        for (final row in rows)
          if (row['id'] == 1355)
            {...row, 'identityChanged': true}
          else if (row['id'] == 1285)
            {
              ...row,
              'identityValues': [921769811, 7],
            }
          else
            row,
        <String, dynamic>{
          'id': 9999,
          'effectType': 72,
          'identityValues': [123, 50],
          'name': '新词条',
          'englishName': 'New target',
          'groupKey': 'unknown',
        },
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EffectDirectory(
              effects: live,
              english: true,
              refreshing: false,
              onRefresh: () {},
              surface: (child) => child,
            ),
          ),
        ),
      );
      Future<void> tap(Finder target) async {
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap(find.byTooltip('Quick filters'));
      await tap(find.text('All faction surges'));
      expect(find.text('18 / ${live.length}'), findsOneWidget);
      expect(find.byType(ChoiceChip), findsNothing);
      expect(find.byType(FilterChip), findsOneWidget);
      final field = find.byType(TextField);
      await tester.enterText(field, 'Unclassified');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('effect-9999')), findsOneWidget);
      await tester.enterText(field, '#1285');
      await tester.pumpAndSettle();
      expect(find.textContaining('Illuminate · Increase +7'), findsOneWidget);
      await tester.enterText(field, '#1355');
      await tester.pumpAndSettle();
      expect(find.text('0 / ${live.length}'), findsOneWidget);
      await tap(find.text('Reset'));
      expect(find.text('${live.length} / ${live.length}'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '蟲族');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('effect-1191')), findsOneWidget);
    },
  );

  testWidgets(
    'Void missions are searchable by old labels, mission and template',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 850));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final catalog = jsonDecode(
        File('../assets/war_catalog.json').readAsStringSync(),
      );
      final rows = (catalog['effects'] as List).cast<Json>();
      Widget page(bool english) => MaterialApp(
        home: Scaffold(
          body: EffectDirectory(
            effects: rows,
            english: english,
            refreshing: false,
            onRefresh: () {},
            surface: (child) => child,
          ),
        ),
      );
      await tester.pumpWidget(page(false));
      final field = find.byType(TextField);
      for (final (query, id, detail) in [
        ('虛空集群一', 1410, '不含「遏制毒素授粉」'),
        ('抑制毒素授粉', 1411, '难度 3–10'),
        ('模板 24', 1411, '1334938443'),
        ('operation_rift_source', 1412, '潜入光能者巢穴'),
      ]) {
        final row = rows.singleWhere((e) => e['id'] == id);
        expect(matches(row, query), isTrue);
        await tester.enterText(field, query);
        await tester.pumpAndSettle();
        expect(find.byKey(ValueKey('effect-$id')), findsOneWidget);
        expect(find.textContaining(detail), findsOneWidget);
      }
      await tester.pumpWidget(page(true));
      await tester.enterText(field, 'SUPPRESS TOXIC POLLINATION');
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('effect-1410')), findsNothing);
      expect(find.textContaining('difficulty 3–10'), findsOneWidget);
    },
  );

  testWidgets('effect directory searches and resizes', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final rows = jsonDecode(
      File('../assets/war_catalog.json').readAsStringSync(),
    )['effects'];
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    Widget page() => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(fontFamily: 'Microsoft YaHei UI'),
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(20),
          child: EffectDirectory(
            effects: rows.cast<Json>(),
            english: false,
            refreshing: false,
            onRefresh: () async {},
            surface: (child) => Card(
              child: Padding(padding: const EdgeInsets.all(12), child: child),
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('previews/effect-directory.png'),
    );
    final field = find.byType(TextField);
    await tester.enterText(field, '3847625280');
    await tester.pumpAndSettle();
    final parameters = find.byKey(const ValueKey('effect-parameters-1131'));
    await tester.ensureVisible(parameters);
    await tester.tap(parameters);
    await tester.pumpAndSettle();
    expect(find.textContaining('[3847625280, 0]'), findsOneWidget);
    expect(find.textContaining('717707279'), findsOneWidget);
    await tester.enterText(field, '#1363');
    await tester.pumpAndSettle();
    expect(find.textContaining('延长 30 秒'), findsOneWidget);
    expect(find.textContaining('#V_TWO'), findsNothing);
    expect(find.textContaining('717707279'), findsNothing);
    await tester.enterText(field, '#1431');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('effect-1431')), findsOneWidget);
    expect(find.byKey(const ValueKey('effect-1346')), findsNothing);
    await tester.binding.setSurfaceSize(const Size(540, 700));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('effect-1431')));
    await tester.pumpAndSettle();
    expect(find.byTooltip('复制编号'), findsOneWidget);
    Navigator.of(tester.element(find.byTooltip('复制编号'))).pop();
    await tester.pumpAndSettle();
    await tester.enterText(field, 'zzz-no-results');
    await tester.pumpAndSettle();
    await tester.tap(find.text('重置'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
  });

  testWidgets('plan transfer previews replacement and can send only terrain', (
    tester,
  ) async {
    final preview = {
      'document': {
        'schema': 2,
        'targets': [
          {
            'planet': 1,
            'effects': [1437],
          },
          {'planet': 2, 'effects': []},
        ],
        'terrain': {
          'warId': 801,
          'layoutVersion': 731,
          'build': 27243501,
          'changes': [
            {
              'targetIndex': 1,
              'expectedSettingsHash': 3621417917,
              'sourceSettingsHash': 1797727633,
            },
          ],
        },
        'galaxy': {'poll': 15},
      },
      'current': {
        'targets': [
          {'planet': 1, 'effects': []},
          {'planet': 3, 'effects': []},
        ],
      },
    };
    Json? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                selected = await showDialog<Json>(
                  context: context,
                  builder: (_) => PlanTransferDialog(
                    importing: true,
                    english: false,
                    preview: preview,
                    terrainLabels: terrainTransferLabels(
                      jsonDecode(
                        File(
                          '../assets/terrain_catalog.json',
                        ).readAsStringSync(),
                      ),
                      false,
                    ),
                    planetName: (id) => '测试星球 $id',
                  ),
                );
              },
              child: const Text('预览'),
            ),
          ),
        ),
      ),
    );
    Future<void> press(String label) async {
      final f = find.text(label);
      await tester.ensureVisible(f);
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await press('预览');
    expect(find.textContaining('覆盖 1 项词条'), findsOneWidget);
    expect(find.textContaining('针叶林 · FAMILY-FRIEND'), findsOneWidget);
    expect(find.textContaining('新增 0 项词条'), findsOneWidget);
    await press('替换');
    expect(find.textContaining('将移除星球方案 #3'), findsOneWidget);
    await press('取消');
    expect(selected, isNull);
    await press('预览');
    await press('星球与作战');
    await press('全星系');
    await press('确认导入');
    expect(selected!['mode'], 'merge');
    expect(selected!['document'].keys.toSet(), {'schema', 'terrain'});
    expect(
      selected!['document']['terrain']['changes'].single['targetIndex'],
      1,
    );
    expect(tester.takeException(), isNull);
  });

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

  testWidgets('plan search supports both languages, IDs and reset', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 650);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final core = FakeCore()
      ..targets = [
        {'planet': 64, 'effects': <int>[], 'enabled': true},
        {'planet': 65, 'effects': <int>[], 'enabled': false},
      ];
    await tester.pumpWidget(
      CpvApp(core: core, initial: core.initial, nativeWindow: false),
    );
    await openSection(tester, 0);
    await tester.pumpAndSettle();
    final search = find.byKey(const ValueKey('plan-search'));
    for (final query in ['生化', 'cyberstan', '#64']) {
      await tester.enterText(search, query);
      await tester.pumpAndSettle();
      expect(find.text('生化斯坦'), findsOneWidget);
      expect(find.text('已暂停'), findsNothing);
    }
    await tester.enterText(search, '65');
    await tester.pumpAndSettle();
    expect(find.text('已暂停'), findsOneWidget);
    await tester.tap(find.text('已启用  1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('没有匹配的方案，查看全部'));
    await tester.pumpAndSettle();
    expect(find.text('已暂停'), findsOneWidget);
    expect(find.text('生化斯坦'), findsOneWidget);
    expect(core.targets.length, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('settings selection survives resizing', (tester) async {
    tester.view.physicalSize = const Size(740, 710);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final core = FakeCore();
    await tester.pumpWidget(
      CpvApp(core: core, initial: core.initial, nativeWindow: false),
    );
    await openSection(tester, 3);
    await tester.pumpAndSettle();
    final menu = find.byKey(const ValueKey('settings-menu'));
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('诊断与日志'));
    await tester.pumpAndSettle();
    for (final width in [1280.0, 740.0]) {
      tester.view.physicalSize = Size(width, 710);
      await tester.pumpAndSettle();
      expect(menu, width == 740 ? findsOneWidget : findsNothing);
      expect(find.text('运行诊断'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('restore requires confirmation and clears filters', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final core = FakeCore()
      ..targets = [
        {'planet': 65, 'effects': <int>[], 'enabled': true},
      ];
    await tester.pumpWidget(
      CpvApp(core: core, initial: core.initial, nativeWindow: false),
    );
    await openSection(tester, 0);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('plan-search')), '65');
    await tester.tap(find.text('已启用  1'));
    await tester.pumpAndSettle();
    await openSection(tester, 10);
    for (final choice in ['取消', '确认']) {
      await tester.tap(find.text('恢复上一版'));
      await tester.pumpAndSettle();
      expect(core.targets.single['planet'], 65);
      await tester.tap(find.text(choice));
      await tester.pumpAndSettle();
    }
    await openSection(tester, 0);
    expect(find.text('生化斯坦'), findsOneWidget);
    expect(find.text('已暂停'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('auto-open uses one icon in both states', (tester) async {
    tester.view.physicalSize = const Size(1280, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final core = FakeCore();
    await tester.pumpWidget(
      CpvApp(core: core, initial: core.initial, nativeWindow: false),
    );
    await openSection(tester, 0);
    await tester.pumpAndSettle();
    final chip = find.widgetWithText(FilterChip, '自动开放');
    for (final enabled in [false, true, false]) {
      final current = tester.widget<FilterChip>(chip);
      expect(current.showCheckmark, isFalse);
      expect(current.selected, enabled);
      expect(
        (current.avatar as Icon).icon,
        enabled ? Icons.check_rounded : Icons.auto_mode,
      );
      if (enabled || core.settings['openDormantPlanets'] == null) {
        await tester.tap(chip);
        await tester.pumpAndSettle();
      }
    }
    await tester.pumpWidget(const SizedBox());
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
    await openSection(tester, 0);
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
      await openSection(tester, 4);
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
      await tester.pumpAndSettle();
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
      await tester.tap(find.text('解锁所有武器'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('保存方案'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存方案'));
      await tester.pumpAndSettle();
      expect((core.inventory['items'] as List).map((row) => row['mixId']), [
        2112173638,
        2852344585,
      ]);
      expect(core.inventory['unlockAllWeapons'], true);
      expect(core.inventory.containsKey('remove'), isFalse);
      await tester.ensureVisible(find.text('浏览配件'));
      await tester.pumpAndSettle();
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
  testWidgets(
    'temporary stratagem tab edits Buzzard without leaking IDs into planet effects',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final core = FakeCore();
      core.settings['animations'] = false;
      core.catalog['variantGroups'] = [sporeGroup];
      core.targets = [
        {
          'planet': 64,
          'enabled': true,
          'effects': [1431],
        },
      ];
      await tester.pumpWidget(
        CpvApp(core: core, initial: core.initial, nativeWindow: false),
      );
      await openSection(tester, 0);
      await tester.pumpAndSettle();
      final tab = find.widgetWithText(ChoiceChip, '临时战备');
      final entry = find.byKey(const ValueKey('trial-effect-20'));
      Future<void> open() async {
        await tester.tap(find.text('编辑'));
        await tester.pumpAndSettle();
        await tester.tap(tab);
        await tester.pumpAndSettle();
        expect(find.textContaining('8 项秃鹫试验'), findsOneWidget);
      }

      await open();
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.textContaining('2 / 32'), findsOneWidget);
      expect(find.textContaining('秃鹫试验 1 项 · 只对自己有效'), findsOneWidget);
      expect(find.textContaining('#155'), findsNothing);
      await tester.runAsync(
        () => precacheImage(
          const AssetImage('assets/cpv.png'),
          tester.element(find.byType(Image).first),
        ),
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('previews/04-temporary-buzzard.png'),
      );
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(core.trial['enabled'], false);
      await tester.tap(find.text('放弃修改'));
      await tester.pumpAndSettle();
      await open();
      await tester.tap(entry);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, '#156');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('trial-effect-156')));
      await tester.pumpAndSettle();
      expect(find.textContaining('3 / 32'), findsOneWidget);
      await tester.tap(find.text('保存方案'));
      await tester.pumpAndSettle();
      expect(core.trial, {
        'enabled': true,
        'planet': 64,
        'types': [20, 156],
      });
      expect(core.targets.single['effects'], [1431]);
      expect(core.targets.single.containsKey('trialTypes'), false);
      expect(find.textContaining('秃鹫试验 ×2'), findsOneWidget);
      await openTrialSection(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('2 / 8'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('trial-disable')));
      await tester.pumpAndSettle();
      await openSection(tester, 0);
      await tester.pumpAndSettle();
      await open();
      expect(
        tester
            .widget<Checkbox>(
              find.descendant(of: entry, matching: find.byType(Checkbox)),
            )
            .value,
        false,
      );
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.auto_awesome_mosaic_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.text('战备与变种'));
      await tester.pumpAndSettle();
      for (final query in ['禿鷲', 'buzzard', '秃鹫临时战备']) {
        await tester.enterText(find.byType(TextField).last, query);
        await tester.pumpAndSettle();
        expect(entry, findsOneWidget);
      }
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.textContaining('自定义战备试验'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'temporary Buzzard entries share the ID limit and filter independently',
    (tester) async {
      tester.view.physicalSize = const Size(900, 650);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final core = FakeCore();
      core.targets = [
        {'planet': 64, 'effects': List.generate(31, (i) => i + 1)},
      ];
      await tester.pumpWidget(
        CpvApp(core: core, initial: core.initial, nativeWindow: false),
      );
      await openSection(tester, 0);
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, '临时战备'));
      await tester.pumpAndSettle();
      final first = find.byKey(const ValueKey('trial-effect-20'));
      final second = find.byKey(const ValueKey('trial-effect-46'));
      await tester.tap(first);
      await tester.pumpAndSettle();
      expect(find.textContaining('32 / 32'), findsOneWidget);
      await tester.ensureVisible(second);
      await tester.pumpAndSettle();
      await tester.tap(second);
      await tester.pumpAndSettle();
      expect(find.text('最多选择 32 个效果'), findsOneWidget);
      await tester.tap(find.text('仅显示已选'));
      await tester.pumpAndSettle();
      expect(first, findsOneWidget);
      expect(second, findsNothing);
      await tester.tap(find.text('保存方案'));
      await tester.pumpAndSettle();
      expect(core.trial['types'], [20]);
      expect(core.targets.single['effects'], List.generate(31, (i) => i + 1));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('Buzzard trial switches planet drafts without copying choices', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final core = FakeCore();
    core.trial = {
      'enabled': true,
      'planet': 64,
      'types': [20],
      'others': [
        {
          'enabled': true,
          'planet': 198,
          'types': [46, 156],
        },
      ],
    };
    expect(BuzzardDraft(core.trial, 198).selected, {46, 156});
    expect(BuzzardDraft(core.trial, 5).selected, isEmpty);
    await tester.pumpWidget(
      CpvApp(core: core, initial: core.initial, nativeWindow: false),
    );
    await tester.pumpAndSettle();
    await openTrialSection(tester);
    await tester.pumpAndSettle();
    expect(find.textContaining('1 / 8'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('trial-planet-198')));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 / 8'), findsOneWidget);
    expect(
      tester
          .widget<CheckboxListTile>(find.byKey(const ValueKey('buzzard-20')))
          .value,
      false,
    );
    await tester.tap(find.byKey(const ValueKey('trial-planet-64')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<CheckboxListTile>(find.byKey(const ValueKey('buzzard-20')))
          .value,
      true,
    );
    expect(core.trial['planet'], 64);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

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
      await openTrialSection(tester);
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
    expect(find.textContaining('秃鹫使用游戏自带的重新装填'), findsOneWidget);
    expect(find.textContaining('补给 #155'), findsNothing);
    final apply = find.byKey(const ValueKey('trial-apply'));
    expect(tester.widget<FilledButton>(apply).onPressed, isNull);
    await tester.tap(find.byKey(const ValueKey('trial-planet')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('生化斯坦'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全选'));
    await tester.pumpAndSettle();
    expect(find.textContaining('8 / 8'), findsOneWidget);
    expect(find.text('占用 8 / 32'), findsOneWidget);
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
    await openSection(tester, 0);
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

  testWidgets('terrain switching keeps the standalone offline export', (
    tester,
  ) async {
    final core = FakeCore();
    await tester.pumpWidget(
      CpvApp(core: core, initial: core.initial, nativeWindow: false),
    );
    await openSection(tester, 0);
    await tester.pumpAndSettle();
    await tester.tap(find.text('地形切换'));
    await tester.pumpAndSettle();
    expect(find.textContaining('438 个地形'), findsOneWidget);
    await tester.tap(find.text('离线预览与导出'));
    await tester.pumpAndSettle();
    expect(find.text('离线地形预览'), findsOneWidget);
    expect(find.text('打开地形目录'), findsOneWidget);
    expect(find.text('打开 WarInfo 快照'), findsOneWidget);
    await tester.tap(find.text('关闭').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(core.targets, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('terrain reports the last returned hash and clears it on 304', (
    tester,
  ) async {
    final core = FakeCore();
    core.terrainPlan = {
      'changes': [
        {'targetIndex': 1, 'sourceSettingsHash': 1797727633},
      ],
    };
    core.state['health'] = {
      'terrain': {
        'status': 'local_response',
        'warId': 801,
        'layoutVersion': 731,
        'original': {'1': 3621417917},
        'returned': {'1': 1797727633, '198': 2100206204},
      },
    };
    await tester.pumpWidget(
      MaterialApp(
        home: TerrainDialog(
          core: core,
          english: false,
          initialPlanet: 1,
          preferredPlanets: const [198],
          legacyTerrain: const {1: 2100206204},
          planetName: (i) => '星球 $i',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('收到 3621417917 → 返回 1797727633'),
      findsOneWidget,
    );
    expect(find.textContaining('旧星图地形 #2100206204'), findsOneWidget);
    expect(find.textContaining('本机 WarInfo 已替换 1'), findsOneWidget);
    core.state['health'] = {
      'terrain': {'status': 'not_modified', 'http': 304},
    };
    await tester.tap(find.byTooltip('刷新'));
    await tester.pumpAndSettle();
    expect(find.textContaining('WarInfo 返回 304'), findsOneWidget);
    expect(find.textContaining('返回 1797727633'), findsNothing);
    expect(find.textContaining('本机 WarInfo 已替换'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hidden terrain follows the snapshot and saves the source hash', (
    tester,
  ) async {
    final core = FakeCore();
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(fontFamily: 'Microsoft YaHei UI'),
        home: TerrainDialog(
          core: core,
          english: false,
          preferredPlanets: const [198],
          planetName: (i) => '星球 $i',
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> press(Finder f) async {
      await tester.ensureVisible(f);
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await press(find.text('隐藏地形 (165)'));
    expect(find.text('全部 438'), findsOneWidget);
    expect(find.text('独有地貌 19'), findsOneWidget);
    final scope = find.byKey(const ValueKey('terrain-scope-hidden'));
    expect(tester.widget<ChoiceChip>(scope).selected, isTrue);
    await tester.enterText(find.byType(TextField), '2831860380');
    await tester.pumpAndSettle();
    expect(find.text('无匹配项'), findsOneWidget);
    await press(find.text('全部 438'));
    expect(
      find.byKey(const ValueKey('terrain-choice-2831860380')),
      findsOneWidget,
    );
    await press(find.text('独有地貌 19'));
    await tester.enterText(find.byType(TextField), '针叶林');
    await tester.pumpAndSettle();
    expect(find.text('针叶林 · PINE TAR'), findsOneWidget);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('previews/14-hidden-terrain.png'),
    );
    await tester.enterText(find.byType(TextField), '针叶林 planet_277');
    await tester.pumpAndSettle();
    await press(find.text('针叶林 · PINE TAR'));
    expect(core.terrainPlan, isNull);
    await press(find.text('应用地形'));
    expect(
      core.terrainPlan!['changes'].single['sourceSettingsHash'],
      2994862260,
    );
    expect(core.terrainPlan!['changes'].single['targetIndex'], 198);
    core.terrainSnapshot = jsonDecode(
      File('../assets/terrain_reference.json').readAsStringSync(),
    );
    core.terrainSnapshot!['planetInfos'].add({
      'index': 999,
      'settingsHash': 2994862260,
    });
    await press(find.byTooltip('刷新'));
    await press(find.text('隐藏地形 (164)'));
    await tester.enterText(find.byType(TextField), 'planet_277');
    await tester.pumpAndSettle();
    expect(find.text('无匹配项'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'terrain saves, refreshes and restores without changing planet settings',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final core = FakeCore();
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(fontFamily: 'Microsoft YaHei UI'),
          home: TerrainDialog(
            core: core,
            english: false,
            preferredPlanets: const [198],
            planetName: (i) => i == 198 ? '马尔法克' : '星球 $i',
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> press(Finder item) async {
        await tester.ensureVisible(item);
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      await press(find.byKey(const ValueKey('terrain-source')));
      await tester.enterText(find.byType(TextField), '357264243');
      await tester.pumpAndSettle();
      await press(find.byKey(const ValueKey('terrain-choice-357264243')));
      expect(core.terrainPlan, isNull);
      await press(find.text('应用地形'));
      final saved = core.terrainPlan;
      expect(saved!['changes'], [
        {
          'targetIndex': 198,
          'expectedSettingsHash': 2831860380,
          'sourceSettingsHash': 357264243,
        },
      ]);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('previews/05-terrain.png'),
      );
      expect(find.textContaining('单独导出'), findsOneWidget);
      core.state['health'] = {
        'terrain': {
          'status': 'local_response',
          'warId': 801,
          'layoutVersion': 731,
          'applied': {'198': 357264243},
          'biomes': {'198': 2100206204},
        },
      };
      await press(find.byTooltip('刷新'));
      expect(find.textContaining('本机 WarInfo 已替换 1'), findsOneWidget);
      await press(find.text('恢复本星球'));
      expect(core.terrainPlan, isNull);
      expect(core.targets, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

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
    await openSection(tester, 4);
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
      await openSection(tester, 0);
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
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('继续编辑'));
      await tester.pumpAndSettle();
      expect(core.targets, isEmpty);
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
    await openSection(tester, 0);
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
    await openSection(tester, 0);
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
  testWidgets('effect mode switches on any planet before the first refresh', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final core = FakeCore();
    core.settings['animations'] = false;
    final catalog = jsonDecode(
      File('../assets/war_catalog.json').readAsStringSync(),
    );
    final planet = Json.from(
      (catalog['planets'] as List).firstWhere((p) => p['id'] == 136),
    );
    // Keep the December 15 four-effect fixture independent of the latest bundled sample.
    planet['snapshotEffects'] = [1342, 1344, 1400, 1401];
    planet['snapshotDate'] = '2026-12-15';
    core.catalog['planets'] = [planet];
    core.catalog['effects'] = catalog['effects'];
    Future<void> press(Finder item) async {
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      await tester.tap(item);
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(
      CpvApp(core: core, initial: core.initial, nativeWindow: false),
    );
    await openSection(tester, 0);
    await tester.pumpAndSettle();
    await press(find.text('添加星球'));
    await press(find.text('#136'));
    expect(find.text('在官方基础上追加'), findsOneWidget);
    await press(find.text('官方词条'));
    expect(find.textContaining('内置快照 · 2026-12-15'), findsOneWidget);
    expect(find.text('随官方战况保留'), findsNWidgets(4));
    await press(find.text('全部覆盖'));
    expect(find.textContaining('保存后清空本星球的官方词条'), findsOneWidget);
    await press(find.text('全部加入已选'));
    await press(find.byKey(const ValueKey('official-effect-1342')));
    await press(find.byKey(const ValueKey('official-effect-1344')));
    expect(find.textContaining('覆盖后 2 / 32'), findsOneWidget);
    await tester.runAsync(
      () => precacheImage(
        const AssetImage('assets/cpv.png'),
        tester.element(find.byType(Image).first),
      ),
    );
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('previews/07-native-effects.png'),
    );
    await press(find.text('保存方案'));
    final saved = core.targets.single;
    expect(saved['planet'], 136);
    expect(saved['effect_mode'], 'replace');
    expect(saved.containsKey('exclude_effects'), false);
    expect(saved['effects'], [1400, 1401]);
    expect(saved['enabled'], true);
    expect(saved['force_open'], false);
    expect(saved['campaign'], false);
    await press(find.text('编辑'));
    expect(find.textContaining('覆盖后 2 / 32'), findsOneWidget);
    await press(find.text('在官方基础上追加'));
    expect(find.textContaining('预计合并后 4 / 32'), findsOneWidget);
    await press(find.text('保存方案'));
    expect(core.targets.single['effect_mode'], 'append');
    expect(core.targets.single['effects'], [1400, 1401]);
    expect(core.targets.single['force_open'], false);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'effect mode respects empty live status, cancel and deliberate clear',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final core = FakeCore();
      core.settings['animations'] = false;
      core.catalog['planets'] = [
        {
          'id': 16,
          'name': '联合堡',
          'snapshotEffects': [1287],
          'snapshotDate': '2026-12-09',
          'originalEffects': <int>[],
        },
      ];
      core.targets = [
        {
          'planet': 16,
          'enabled': false,
          'effects': <int>[],
          'campaign': true,
          'campaign_type': 3,
          'campaign_race': 2,
          'exclude_effects': [1287],
        },
      ];
      await tester.pumpWidget(
        CpvApp(core: core, initial: core.initial, nativeWindow: false),
      );
      await openSection(tester, 0);
      await tester.pumpAndSettle();
      Future<void> press(String label) async {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      await press('编辑');
      await press('官方词条');
      expect(find.textContaining('上次战况 · 修改前'), findsOneWidget);
      expect(find.text('上次战况中没有官方词条。'), findsOneWidget);
      expect(find.textContaining('旧版排除 #1287 将随本次保存取消'), findsOneWidget);
      await press('全部覆盖');
      await press('取消');
      await press('放弃修改');
      expect(core.targets.single['exclude_effects'], [1287]);
      expect(core.targets.single.containsKey('effect_mode'), false);
      await press('编辑');
      await press('官方词条');
      await press('全部覆盖');
      await press('保存方案');
      final saved = core.targets.single;
      expect(saved.containsKey('exclude_effects'), false);
      expect(saved['effect_mode'], 'replace');
      expect(saved['effects'], isEmpty);
      expect(saved['enabled'], false);
      expect(saved['campaign_type'], 3);
      expect(saved['campaign_race'], 2);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'quick variants use the full catalog, isolate candidates and preserve manual IDs',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final core = FakeCore();
      core.settings['animations'] = false;
      core.targets = [
        {
          'planet': 64,
          'enabled': true,
          'effects': [1244, 1432],
        },
      ];
      final all =
          (jsonDecode(
                    File(
                      '../assets/hostops_planet_effects.json',
                    ).readAsStringSync(),
                  )['variantGroups']
                  as List)
              .cast<Json>();
      core.catalog['variantGroups'] = all;
      core.catalog['effects'] = jsonDecode(
        File('../assets/war_catalog.json').readAsStringSync(),
      )['effects'];
      await tester.pumpWidget(
        CpvApp(core: core, initial: core.initial, nativeWindow: false),
      );
      await openSection(tester, 0);
      await tester.pumpAndSettle();
      Future<void> press(Finder item) async {
        await tester.ensureVisible(item);
        await tester.pumpAndSettle();
        await tester.tap(item);
        await tester.pumpAndSettle();
      }

      Finder key(String value) => find.byKey(ValueKey(value));
      final open = key('quick-variants-64');
      await press(open);
      expect(find.text('19 组变种'), findsOneWidget);
      expect(find.textContaining('1/2'), findsOneWidget);
      expect(find.text('CPV 候选'), findsOneWidget);
      await press(key('variant-1244'));
      expect(find.textContaining('3 / 32'), findsOneWidget);
      await press(key('variant-1360'));
      expect(find.textContaining('5 / 32'), findsOneWidget);
      await tester.runAsync(
        () => precacheImage(
          const AssetImage('assets/cpv.png'),
          tester.element(find.byType(Image).first),
        ),
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('previews/06-quick-variants.png'),
      );
      await press(key('variant-batch-2'));
      expect(find.textContaining('17 / 32'), findsOneWidget);
      await press(key('variant-batch-3'));
      expect(find.textContaining('27 / 32'), findsOneWidget);
      await press(key('variant-batch-4'));
      expect(find.text('最多选择 32 个效果'), findsOneWidget);
      expect(find.textContaining('27 / 32'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await press(key('variant-1377'));
      await press(key('variant-1380'));
      expect(find.textContaining('31 / 32'), findsOneWidget);
      await press(key('variant-1435'));
      expect(find.text('最多选择 32 个效果'), findsOneWidget);
      await press(find.text('保存方案'));
      final target = core.targets.single;
      final expected = all.where(
        (r) =>
            r['basis'] == 'hostops-menu' &&
            ([2, 3].contains(r['faction']) ||
                ['variant-1377', 'variant-1380'].contains(r['key'])),
      );
      expect(
        target['variant_groups'],
        unorderedEquals(expected.map((r) => r['key'])),
      );
      expect(
        target['effects'],
        unorderedEquals([
          1432,
          for (final row in expected) ...row['effectIds'] as List,
        ]),
      );
      expect(target['effects'], isNot(contains(1435)));
      await press(open);
      await press(key('variant-batch-3'));
      expect(find.textContaining('19 / 32'), findsOneWidget);
      await tester.enterText(key('effect-search-ids'), '虫族');
      await tester.pumpAndSettle();
      expect(key('variant-batch-2'), findsNothing);
      await press(find.text('取消'));
      expect(core.targets.single['effects'], hasLength(31));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'Wasat recognizes manual surge pairs, fills one half, and saves whole groups',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final core = FakeCore();
      core.settings['animations'] = false;
      core.targets = [
        {
          'planet': 245,
          'enabled': true,
          'effect_mode': 'append',
          'effects': [
            1360,
            1361,
            1248,
            1249,
            1202,
            1203,
            1356,
            1355,
            1357,
            1354,
            1359,
          ],
          'variant_groups': ['variant-1360', 'variant-1248', 'variant-1202'],
        },
      ];
      core.catalog['planets'] = [
        {
          'id': 245,
          'name': '天樽二',
          'originalEffects': [1360, 1361, 1439, 1441],
        },
      ];
      core.catalog['variantGroups'] = jsonDecode(
        File('../assets/hostops_planet_effects.json').readAsStringSync(),
      )['variantGroups'];
      core.catalog['effects'] = jsonDecode(
        File('../assets/war_catalog.json').readAsStringSync(),
      )['effects'];
      await tester.pumpWidget(
        CpvApp(core: core, initial: core.initial, nativeWindow: false),
      );
      await openSection(tester, 0);
      Future<void> press(Finder item) async {
        await tester.ensureVisible(item.first);
        await tester.pumpAndSettle();
        await tester.tap(item.first);
        await tester.pumpAndSettle();
      }

      Finder key(String k) => find.byKey(ValueKey(k));
      await press(key('quick-variants-245'));
      expect(find.textContaining('整组套用 · #1354 + 1355'), findsOneWidget);
      expect(find.textContaining('整组套用 · #1356 + 1357'), findsOneWidget);
      expect(find.textContaining('已选 1/2 · 补齐'), findsOneWidget);
      await press(key('variant-1359'));
      expect(find.textContaining('整组套用 · #1358 + 1359'), findsOneWidget);
      await press(key('variant-1355'));
      expect(find.text('#1354 + 1355'), findsOneWidget);
      await press(key('variant-1355'));
      await press(find.text('保存方案'));
      final row = core.targets.single;
      expect(
        row['effects'],
        unorderedEquals([
          1360,
          1361,
          1248,
          1249,
          1202,
          1203,
          1354,
          1355,
          1356,
          1357,
          1358,
          1359,
        ]),
      );
      expect(
        row['variant_groups'],
        containsAll(['variant-1355', 'variant-1357', 'variant-1359']),
      );
      await press(key('quick-variants-245'));
      await press(find.text('单条词条'));
      await tester.enterText(key('effect-search-ids'), '#1354');
      await tester.pumpAndSettle();
      await press(find.byType(Checkbox).last);
      await press(find.text('保存方案'));
      expect(core.targets.single['effects'], isNot(contains(1354)));
      expect(core.targets.single['effects'], contains(1355));
      expect(
        core.targets.single['variant_groups'],
        isNot(contains('variant-1355')),
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('English variant quick pick fits dark theme and narrow layouts', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(940, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final core = FakeCore();
    core.settings.addAll({
      'language': 'en',
      'theme': 'dark',
      'animations': false,
    });
    core.targets = [
      {'planet': 64, 'effects': <int>[]},
    ];
    core.catalog['variantGroups'] = jsonDecode(
      File('../assets/hostops_planet_effects.json').readAsStringSync(),
    )['variantGroups'];
    await tester.pumpWidget(
      CpvApp(core: core, initial: core.initial, nativeWindow: false),
    );
    await openSection(tester, 0);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('quick-variants-64')));
    await tester.pumpAndSettle();
    expect(find.text('19 variant groups'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('variant-faction')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Automaton').last);
    await tester.pumpAndSettle();
    expect(find.text('7 variant groups'), findsOneWidget);
    await tester.tap(find.text('Add 6 groups'));
    await tester.pumpAndSettle();
    expect(find.text('Remove 6 groups'), findsOneWidget);
    expect(find.textContaining('12 / 32'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Save plan'));
    await tester.pumpAndSettle();
    expect(
      core.targets.single['effects'],
      unorderedEquals([
        1360,
        1361,
        1248,
        1249,
        1202,
        1203,
        1354,
        1355,
        1356,
        1357,
        1358,
        1359,
      ]),
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'quick variant batch overflow keeps the entire draft on narrow screens',
    (tester) async {
      tester.view.physicalSize = const Size(900, 650);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final core = FakeCore();
      final ids = List.generate(21, (i) => 90000 + i);
      core.targets = [
        {'planet': 64, 'effects': ids},
      ];
      core.catalog['variantGroups'] = jsonDecode(
        File('../assets/hostops_planet_effects.json').readAsStringSync(),
      )['variantGroups'];
      await tester.pumpWidget(
        CpvApp(core: core, initial: core.initial, nativeWindow: false),
      );
      await openSection(tester, 0);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('quick-variants-64')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('variant-batch-2')));
      await tester.pumpAndSettle();
      expect(find.text('最多选择 32 个效果'), findsOneWidget);
      expect(find.textContaining('21 / 32'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('effect-categories')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('环境与路线').last);
      await tester.pumpAndSettle();
      expect(find.text('环境与路线'), findsOneWidget);
      expect(find.byKey(const ValueKey('variant-batch-2')), findsNothing);
      await tester.tap(find.text('保存方案'));
      await tester.pumpAndSettle();
      expect(core.targets.single['effects'], ids);
      expect(core.targets.single.containsKey('variant_groups'), false);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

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
      await openSection(tester, 0);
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
      expect(find.text('添加编号'), findsOneWidget);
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
      await openSection(tester, 0);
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
      await openSection(tester, 0);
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

  testWidgets(
    'search adds effect IDs on Enter or click and rejects bad batches atomically',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 850);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final core = FakeCore();
      core.targets = [
        {
          'planet': 64,
          'effects': [1431],
        },
      ];
      await tester.pumpWidget(
        CpvApp(core: core, initial: core.initial, nativeWindow: false),
      );
      await openSection(tester, 0);
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑'));
      await tester.pumpAndSettle();
      final search = find.byKey(const ValueKey('effect-search-ids'));
      Future<void> add(String text, {bool button = false}) async {
        await tester.enterText(search, text);
        await tester.pumpAndSettle();
        if (button) {
          await tester.tap(find.text('添加编号'));
        } else {
          await tester.testTextInput.receiveAction(TextInputAction.done);
        }
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
      }

      core.catalog['effects'] = [
        ...core.catalog['effects'],
        {
          'id': 50103,
          'effectType': 32,
          'groupKey': 'stratagems',
          'name': '临时配发：飞鹰掠过',
          'autoNamed': true,
          'mixId': 400000012,
          'aliases': ['400000012', '0x17D7840C'],
        },
      ];
      core.state['itemsUpdated'] = 1;
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      for (final alias in ['400000012', '0x17d7840c']) {
        await add(alias);
        final grant = find.widgetWithText(ListTile, '飞鹰掠过');
        expect(grant, findsOneWidget);
        for (final label in ['官方词条', '#50103', '自动识别', 'MixID 400000012']) {
          expect(
            find.descendant(of: grant, matching: find.textContaining(label)),
            findsOneWidget,
            reason: alias,
          );
        }
      }
      await add('#1346');
      expect(find.textContaining('2 / 32'), findsOneWidget);
      await add('1431，1346, #1360\r\n1361、＃1360 1361', button: true);
      expect(find.textContaining('4 / 32'), findsOneWidget);
      await add('1360 1361');
      expect(find.text('这些编号都已选择。'), findsOneWidget);
      await add('1413, 2147483648');
      expect(find.textContaining('2,147,483,647'), findsOneWidget);
      await add(List.generate(29, (i) => 2000 + i).join(' '));
      expect(find.text('合并后超过 32 项，本次未添加。'), findsOneWidget);
      await tester.tap(find.text('保存方案'));
      await tester.pumpAndSettle();
      expect(core.targets.single['effects'], [1431, 1346, 1360, 1361]);
      expect(core.targets.single['explicit_effects'], true);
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
      await openSection(tester, 0);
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
  test(
    'public atlas backup retains timestamp, owner and effect identifiers',
    () {
      final rows = decodeAtlas({
        'fetchedAt': '2026-12-12T08:10:00Z',
        'planets': [
          {
            'index': 7,
            'name': 'ZEA RUGOSIA',
            'position': {'x': .2, 'y': .3},
            'currentOwner': 'Humans',
            'players': 22,
            'activeEffects': [1400, 1401],
          },
          {'index': 8, 'name': 'Incomplete'},
        ],
      }, backup: true);
      expect(rows.single['snapshot'], isNotNull);
      expect(rows.single['players'], 22);
      expect(rows.single['currentOwner'], 'Humans');
      expect(rows.single['activeEffects'], [1400, 1401]);
      expect(
        () => decodeAtlas({'planets': []}, backup: true),
        throwsFormatException,
      );
    },
  );
  testWidgets('atlas refreshes once per open and falls back offline', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final catalog = ValueNotifier<List<Json>>([
      {'id': 0, 'name': '超级地球'},
    ]);
    addTearDown(catalog.dispose);
    int calls = 0;
    for (final pass in [1, 2]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlanetAtlas(
              key: ValueKey(pass),
              catalog: catalog,
              targets: const [],
              english: false,
              name: (row) => row['name'],
              fetch: () async {
                calls++;
                if (pass == 2) throw const SocketException('Offline');
                return [
                  {
                    'index': 999,
                    'name': 'Sample',
                    'position': {'x': 0.3, 'y': 0.4},
                    'sector': 'Test',
                    'currentOwner': 'Humans',
                    'players': 22,
                    'activeEffects': [1400],
                    'waypoints': [],
                  },
                ];
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('超级地球'), findsOneWidget);
      expect(find.text('Sample'), pass == 1 ? findsOneWidget : findsNothing);
      expect(find.textContaining(pass == 1 ? '已更新' : '离线星图'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Test');
      await tester.pumpAndSettle();
      if (pass == 1) {
        await tester.tap(find.byTooltip('星球资料'));
        await tester.pumpAndSettle();
        expect(find.text('玩家人数 · 22'), findsOneWidget);
        expect(find.text('#1400'), findsOneWidget);
        await tester.tap(find.text('关闭'));
        await tester.pumpAndSettle();
      }
      expect(calls, pass);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('atlas selects planets and reopens dormant plans', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final core = FakeCore();
    final snapshot = jsonDecode(
      File('../assets/war_catalog.json').readAsStringSync(),
    );
    core.catalog['planets'] = snapshot['planets'];
    core.targets = [
      {
        'planet': 999,
        'enabled': true,
        'effects': <int>[1431],
        'dormant': true,
        'position': {'x': 0.22, 'y': -0.6},
      },
    ];
    await tester.pumpWidget(
      CpvApp(core: core, initial: core.initial, nativeWindow: false),
    );
    await openSection(tester, 0);
    await tester.pumpAndSettle();
    await tester.tap(find.text('星图'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('atlas-surface')));
    await tester.pumpAndSettle();
    expect(find.textContaining('超级地球  ·  #0'), findsOneWidget);
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(Dialog),
      matchesGoldenFile('previews/atlas.png'),
    );
    await tester.tap(find.byTooltip('星球资料'));
    await tester.pumpAndSettle();
    expect(find.text('补给线相邻星球'), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '#7');
    await tester.pumpAndSettle();
    await tester.tap(
      find
          .descendant(of: find.byType(Dialog), matching: find.byType(ListTile))
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('星球资料'));
    await tester.pumpAndSettle();
    await tester.tap(
      find
          .descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(ActionChip),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining(' ·  #178'), findsOneWidget);
    await tester.tap(find.byTooltip('生态资料库'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('未定位资料'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'MERIDIAN IIa');
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'MERIDIAN IIa'), findsOneWidget);
    await tester.tap(find.text('按生态查找'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('沙漠'));
    await tester.pumpAndSettle();
    expect(find.text('沙漠'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '#999');
    await tester.pumpAndSettle();
    await tester.tap(find.text('编辑方案'));
    await tester.pumpAndSettle();
    expect(find.text('1 / 32  个效果'), findsOneWidget);
    await tester.tap(find.byTooltip('预览修改'));
    await tester.pumpAndSettle();
    expect(find.text('暂无修改'), findsOneWidget);
    await tester.tap(find.text('返回编辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(core.targets.single['planet'], 999);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('plan templates preview, cancel, merge, replace and validate', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1050, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final core = FakeCore();
    final target = {
      'planet': 64,
      'effects': <int>[1431, 1373],
      'enabled': true,
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlanetEditor(
            target: target,
            templates: [
              {
                'planet': 65,
                'effects': [1431, 1346],
              },
              {
                'planet': 66,
                'effects': [1374],
              },
              {'planet': 67, 'effects': List.generate(33, (i) => 2000 + i)},
            ],
            effects: [
              ...List<Json>.from(core.catalog['effects']),
              {'id': 1374, 'name': '风暴 II'},
            ],
            planets: List<Json>.from(core.catalog['planets']),
            en: false,
          ),
        ),
      ),
    );
    Future<void> tap(Finder f) async {
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    Future<void> choose(int id) async {
      await tap(find.byTooltip('套用方案模板'));
      await tap(find.text('#$id'));
    }

    await choose(66);
    expect(find.text('存在多个风暴等级，请先调整天气。'), findsOneWidget);
    await tap(find.text('取消').last);
    await choose(67);
    expect(find.text('合计超过 32 个效果，请调整选择。'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '应用到草稿'))
          .onPressed,
      isNull,
    );
    await tap(find.text('取消').last);
    expect(find.text('未保存'), findsNothing);
    await choose(65);
    await tap(find.text('应用到草稿'));
    expect(find.text('3 / 32  个效果'), findsOneWidget);
    await choose(65);
    await tap(find.text('替换效果'));
    await tap(find.text('应用到草稿'));
    expect(find.text('2 / 32  个效果'), findsOneWidget);
    expect(target['effects'], [1431, 1373]);
    expect(find.text('未保存'), findsOneWidget);
  });
  testWidgets('planet editor previews and persistent filters', (tester) async {
    tester.view.physicalSize = const Size(780, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final core = FakeCore();
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ExpressiveTheme.build(
          ExpressiveTheme.seeds[1],
          Brightness.light,
          'tonalSpot',
        ),
        home: Scaffold(
          body: PlanetEditor(
            target: const {
              'planet': 64,
              'effects': <int>[1431],
              'enabled': true,
              'campaign': true,
              'campaign_type': 3,
            },
            effects: List<Json>.from(core.catalog['effects']),
            planets: List<Json>.from(core.catalog['planets']),
            en: false,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Future<void> preview(String name) async {
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('previews/editor-$name.png'),
      );
    }

    await preview('effects');
    await tester.tap(find.byTooltip('快捷筛选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('终结族变种'));
    await tester.pumpAndSettle();
    expect(find.byType(Checkbox), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'caustic_strain');
    await tester.pumpAndSettle();
    expect(find.text('强酸变种'), findsOneWidget);
    await tester.tap(find.byTooltip('快捷筛选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部效果'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '强酸');
    for (final item in [('星球设置', 'operations'), ('天气', 'weather')]) {
      await tester.tap(find.text(item.$1));
      await tester.pumpAndSettle();
      await preview(item.$2);
    }
    await tester.tap(find.text('效果'));
    await tester.pumpAndSettle();
    expect(find.text('强酸'), findsOneWidget);
    expect(find.byType(Checkbox), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'unknown-search');
    await tester.pumpAndSettle();
    await tester.tap(find.text('没有匹配的效果，重置筛选'));
    await tester.pumpAndSettle();
    expect(find.byType(Checkbox), findsNWidgets(2));
    expect(tester.widget<Checkbox>(find.byType(Checkbox).first).value, isTrue);
    expect(find.text('未保存'), findsNothing);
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
        'replaced_effects': {
          '7': [1400, 1401],
          '16': <int>[],
        },
        'deferred_replacements': {
          '42': [9999],
        },
        'excluded_effects': {
          '127': [1241],
        },
        'absent_exclusions': {
          '85': [1252],
        },
        'skipped_exclusions': {
          '51': [1252],
        },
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
    await openSection(tester, 2);
    await tester.pumpAndSettle();
    expect(find.textContaining('#64 · 目录缺少 · #1386'), findsOneWidget);
    expect(find.textContaining('#7 · 已全部覆盖 · #1400, #1401'), findsOneWidget);
    expect(find.textContaining('#16 · 已全部覆盖 · 已清空官方词条'), findsOneWidget);
    expect(find.textContaining('#42 · 覆盖暂缓，保留官方词条 · #9999'), findsOneWidget);
    expect(find.textContaining('#127 · 本机已排除原生词条 · #1241'), findsOneWidget);
    expect(find.textContaining('#85 · 本次未出现 · #1252'), findsOneWidget);
    expect(find.textContaining('#51 · 目录未确认，保留原生词条 · #1252'), findsOneWidget);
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
    await openSection(tester, 2);
    await tester.pumpAndSettle();
    final y = tester.getCenter(find.text('生成证书')).dy;
    expect((tester.getCenter(find.text('安装信任')).dy - y).abs(), lessThan(1));
    expect((tester.getCenter(find.text('移除信任')).dy - y).abs(), lessThan(1));
    await openSection(tester, 3);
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
      await openSection(tester, 2);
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
  testWidgets('desktop startup only requests the game catalog', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('window_manager'),
      (call) async => null,
    );
    final client = _StartupClient();
    final core = FakeCore();
    await HttpOverrides.runZoned(() async {
      await tester.pumpWidget(
        CpvApp(
          core: core,
          initial: core.initial,
          officialLookup: (_) async => [InternetAddress('8.8.8.8')],
        ),
      );
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    }, createHttpClient: (_) => client);
    expect(client.requests, [
      Uri.https(
        'api.live.prod.thehelldiversgame.com',
        '/api/WarSeason/current/WarID',
      ),
    ]);
  });

  for (final english in [false, true]) {
    testWidgets('About opens only the original repository (english=$english)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const repository = 'https://github.com/127MU/custom-planets-variants';
      const launcher = MethodChannel('plugins.flutter.io/url_launcher');
      final opened = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(launcher, (
        call,
      ) async {
        if (call.method == 'launch') {
          opened.add(call.arguments['url'] as String);
        }
        return true;
      });
      final core = FakeCore();
      core.settings['language'] = english ? 'en' : 'zh';
      await tester.pumpWidget(
        CpvApp(
          core: core,
          initial: core.initial,
          nativeWindow: false,
          version: '2.2.0',
        ),
      );
      await openSection(tester, 3);
      await tester.tap(find.text(english ? 'About' : '关于').first);
      await tester.pumpAndSettle();
      expect(
        find.text(english ? 'Author: 127MU' : '作者: 127MU'),
        findsOneWidget,
      );
      expect(find.textContaining(' · 2.2.0'), findsOneWidget);
      expect(find.text(repository), findsOneWidget);
      expect(find.text(english ? 'Check for updates' : '检查更新'), findsNothing);
      expect(
        find.textContaining(english ? 'Checks at every launch' : '每次启动自动检查'),
        findsNothing,
      );
      expect(opened, isEmpty);
      await tester.tap(find.text(english ? 'Open repository' : '打开项目仓库'));
      await tester.pumpAndSettle();
      expect(opened, [repository]);
      await tester.pumpWidget(const SizedBox());
    });
  }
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
        version: '2.2.0',
      ),
    );
    await openSection(tester, 0);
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
    await tester.tap(find.byIcon(Icons.auto_awesome_mosaic_outlined));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final id in [2, 3]) {
      await openSection(tester, id);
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
    await openSection(tester, 0);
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
