import 'dart:convert';
import 'dart:io';
import 'package:cpv/official_client.dart';
import 'package:cpv/effect_experiment.dart';
import 'package:cpv/registration_index.dart';
import 'package:cpv/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'widget_test.dart' show FakeCore, openSection, openTrialSection;

Json asset(String file) => jsonDecode(File(file).readAsStringSync());
final entries = asset('../assets/stratagem_trials.json')['entries'];
final history = asset('../assets/registration_history.json');
final armory = asset('assets/armory_catalog.json');
final effects = (asset('../assets/war_catalog.json')['effects'] as List)
    .cast<Json>();
final data = {'entries': entries, 'history': history};
const sampleGrant = <String, dynamic>{
  'id': 1439,
  'effectType': 32,
  'gameplayEffectId32': 0,
  'flags': 0,
  'nameHash': 1181673243,
  'descriptionFluffHash': 0,
  'descriptionGamePlayLongHash': 1569800370,
  'descriptionGamePlayShortHash': 2151089975,
  'valueTypes': [4, 1],
  'values': [2257364273, 3],
};

class IndexCore extends FakeCore {
  IndexCore() {
    settings['animations'] = false;
    catalog['effects'] = effects;
  }
  @override
  Json get initial => {...super.initial, 'trialOptions': entries};
  @override
  Future<dynamic> call(String method, [Json args = const {}]) async {
    if (method == 'registration_index') return data;
    if (method == 'armory_catalog') return armory;
    if (method == 'trial_catalog') return {'entries': entries, 'live': []};
    if (method == 'official_history') {
      return {
        'history': [
          {
            'updated': 1798002591,
            'warId': 801,
            'layoutVersion': 731,
            'effects': 321,
            'planets': 273,
            'links': 112,
            'eventEffects': [],
            'delta': {
              'added': [1439, 1440],
              'removed': [],
              'changed': [],
              'planets': [],
              'links': true,
            },
          },
        ],
      };
    }
    if (method == 'official_snapshot') {
      return {
        'events': [],
        'stations': [],
        'planets': [],
        'effects': effects,
        'definitions': [sampleGrant],
      };
    }
    return super.call(method, args);
  }
}

void main() {
  setUpAll(() async {
    final font = File('C:/Windows/Fonts/msyh.ttc');
    if (font.existsSync()) {
      await (FontLoader('Microsoft YaHei UI')..addFont(
            Future.value(ByteData.sublistView(font.readAsBytesSync())),
          ))
          .load();
    }
    final mono = File('C:/Windows/Fonts/consola.ttf');
    if (mono.existsSync()) {
      await (FontLoader('Consolas')..addFont(
            Future.value(ByteData.sublistView(mono.readAsBytesSync())),
          ))
          .load();
    }
    final root = Platform.environment['FLUTTER_ROOT'];
    final file = File(
      '$root/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
    );
    if (file.existsSync()) {
      await (FontLoader('MaterialIcons')..addFont(
            Future.value(ByteData.sublistView(file.readAsBytesSync())),
          ))
          .load();
    }
  });
  test(
    'experiment export validates IDs, hashes, payload, target and isolated status',
    () {
      Json export(Json patch, {int? target}) => experimentScript(
        jsonEncode({...sampleGrant, 'id': 90001, ...patch}),
        officialIds: {1439},
        planets: {100},
        target: target,
      );
      final def = export({'nameHash': 4294967295});
      expect(def.containsKey('status'), isFalse);
      expect(def['effects'][0]['nameHash'], 4294967295);
      expect(export({}, target: 100)['status']['planetActiveEffects'].single, {
        'index': 100,
        'galacticEffectId': 90001,
      });
      for (final patch in <Json>[
        {'id': 0},
        {'id': 1439},
        {'id': 9005},
        {'id': 0x43500000},
        {
          'valueTypes': [4],
        },
        {
          'values': ['x', 3],
        },
        {'nameHash': 4294967296},
        {'extra': false},
      ]) {
        expect(() => export(patch), throwsFormatException);
      }
      expect(() => export({}, target: 99), throwsFormatException);
    },
  );
  test('lookup joins both native Buzzards but never assigns Shredder', () {
    final rows = buildRegistrationIndex(data, armory, effects);
    expect(rows.length, 173);
    expect(rows.where((r) => r['hidden'] == true), hasLength(10));
    expect(rows.where((r) => r['registered'] == true), hasLength(112));
    for (final n in [3713958336, 2428534546, 2257364273, 1439, 9003, 156]) {
      for (final input in ['#$n', '0x${n.toRadixString(16)}']) {
        final row = rows.singleWhere((r) => registrationMatches(r, input));
        expect(row['stratagemTypeId'], 156);
        expect(row['effectIds'], contains(1439));
        expect(row['verified']['trial'], isNull);
      }
    }
    expect(
      rows.singleWhere(
        (r) => registrationMatches(r, '1402882285'),
      )['stratagemTypeId'],
      46,
    );
    expect(
      rows.singleWhere(
        (r) => registrationMatches(r, '1559561860'),
      )['stratagemTypeId'],
      isNull,
    );
    expect(
      rows.singleWhere((r) => registrationMatches(r, 'Shredder'))['registered'],
      isNull,
    );
    expect(
      rows.singleWhere(
        (r) => registrationMatches(
          r,
          '0x${BigInt.parse("13842871853093356786").toRadixString(16)}',
        ),
      )['stratagemTypeId'],
      20,
    );
    final changed = buildRegistrationIndex(
      {
        ...data,
        'gameLinks': [
          [2428534546, 1, 4],
          [2428534546, 2, 3],
        ],
        'gameUpdated': 105,
      },
      armory,
      effects,
    );
    final ambiguous = changed.singleWhere((r) => r['stratagemTypeId'] == 156);
    expect(ambiguous['licenseMixId'], isNull);
    expect(ambiguous['ambiguous'], true);
  });

  test('collect official rejects mixed wars and strips unused data', () async {
    int war = 801;
    final paths = <String>[];
    Future<dynamic> read(String path) async {
      paths.add(path);
      if (path.endsWith('/WarID')) return {'id': 801};
      if (path.endsWith('/Status')) {
        return {'warId': war, 'layoutVersion': 731, 'secret': 'ignore'};
      }
      if (path.endsWith('/WarInfo')) {
        return {'warId': 801, 'layoutVersion': 731};
      }
      if (path.endsWith('/items')) {
        return {
          'items': [
            {'progressionCategory': 10, 'secret': 'ignore'},
            {'progressionCategory': 0},
          ],
        };
      }
      return {
        'galacticEffects': [
          {'id': 1},
        ],
      };
    }

    final doc = await collectOfficial(read);
    expect(paths.length, 5);
    expect(doc['items'], hasLength(1));
    expect(jsonEncode(doc), isNot(contains('secret')));
    war = 802;
    await expectLater(collectOfficial(read), throwsFormatException);
    for (final addr in [
      '127.0.0.1',
      '10.0.0.1',
      '172.16.12.3',
      '0.0.0.0',
      '169.254.9.9',
      '192.168.0.1',
      '::1',
    ]) {
      expect(publicIPv4(InternetAddress(addr)), false);
    }
  });

  for (final trial in [true, false]) {
    testWidgets('index stages native permit pair or planet type only $trial', (
      t,
    ) async {
      t.view.physicalSize = trial
          ? const Size(820, 620)
          : const Size(1320, 920);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final core = IndexCore();
      Json? chosen;
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            fontFamily: 'Microsoft YaHei UI',
            colorSchemeSeed: Colors.teal,
          ),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () async {
                  chosen = await showRegistrations(
                    ctx,
                    core,
                    false,
                    effects,
                    trial: trial,
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      expect(find.textContaining('173/173'), findsOneWidget);
      await t.enterText(find.byType(TextField), '2257364273');
      await t.pumpAndSettle();
      expect(find.text('1/173'), findsOneWidget);
      expect(find.text('Type #156'), findsOneWidget);
      await t.tap(find.text(trial ? '加入试验草稿' : '加入配装草稿'));
      await t.pumpAndSettle();
      await t.tap(find.text('恢复默认'));
      await t.pumpAndSettle();
      expect(find.text('加入草稿 (0)'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'Shredder');
      await t.pumpAndSettle();
      expect(
        t
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, trial ? '加入试验草稿' : '加入配装草稿'),
            )
            .onPressed,
        isNull,
      );

      await t.enterText(find.byType(TextField), '#1439');
      await t.pumpAndSettle();
      await t.tap(find.text(trial ? '加入试验草稿' : '加入配装草稿'));
      await t.pumpAndSettle();
      await t.tap(find.text('加入草稿 (1)'));
      await t.pumpAndSettle();
      expect(chosen?['ids'], trial ? [156] : [3713958336, 2257364273]);
      expect(core.trial['types'], isEmpty);
      expect(core.inventory['items'], isEmpty);
    });
  }
  testWidgets('sync history opens without a live game and keeps plans intact', (
    t,
  ) async {
    t.view.physicalSize = const Size(1180, 820);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final core = IndexCore();
    await t.pumpWidget(
      CpvApp(core: core, initial: core.initial, nativeWindow: false),
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('official-open')));
    await t.pumpAndSettle();
    expect(find.textContaining('112 对许可'), findsOneWidget);
    await expectLater(
      find.byType(CpvApp),
      matchesGoldenFile('previews/17-official-sync.png'),
    );
    await t.tap(find.text('离线词条实验'));
    await t.pumpAndSettle();
    expect(find.text('导出全部配发'), findsOneWidget);
    await expectLater(
      find.byType(CpvApp),
      matchesGoldenFile('previews/18-offline-lab.png'),
    );
    await t.enterText(find.byType(TextField).last, '{}');
    await t.tap(find.text('导出实验脚本'));
    await t.pumpAndSettle();
    expect(find.text('请保留模板的十个字段。'), findsOneWidget);
    await t.tap(find.text('返回'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.textContaining('+2 '));
    await t.tap(find.textContaining('+2 '));
    await t.pumpAndSettle();
    expect(find.textContaining('#1439  #1440'), findsOneWidget);
    await t.tap(find.text('返回'));
    await t.pumpAndSettle();
    await t.tap(find.text('关闭'));
    await t.pumpAndSettle();
    expect(core.targets, isEmpty);
    await openSection(t, 4);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('registration-armory')), findsOneWidget);
    final registration = find.byKey(const ValueKey('registration-armory'));
    await t.ensureVisible(registration);
    await t.tap(registration);
    await t.pumpAndSettle();
    await t.enterText(
      find
          .descendant(
            of: find.byType(AlertDialog),
            matching: find.byType(TextField),
          )
          .last,
      '#1439',
    );
    await t.pumpAndSettle();
    expect(find.text('Type #156'), findsOneWidget);
    await expectLater(
      find.byType(CpvApp),
      matchesGoldenFile('previews/16-registration.png'),
    );
    await t.tap(find.text('加入配装草稿'));
    await t.pumpAndSettle();
    await t.tap(find.text('加入草稿 (1)'));
    await t.pumpAndSettle();
    expect(core.inventory['items'], isEmpty);
    expect(find.textContaining('已加入草稿。'), findsOneWidget);
    final save = find.widgetWithText(FilledButton, '保存方案');
    await t.drag(find.text('军械库状态'), const Offset(0, -2200));
    await t.pumpAndSettle();
    await t.ensureVisible(save);
    await t.pumpAndSettle();
    await t.tap(save);
    await t.pumpAndSettle();
    expect((core.inventory['items'] as List).map((i) => i['mixId']), [
      3713958336,
      2257364273,
    ]);
    await openTrialSection(t);
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('registration-trial')), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
