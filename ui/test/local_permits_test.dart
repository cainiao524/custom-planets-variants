import 'dart:io';
import 'package:cpv/core.dart';
import 'package:cpv/main.dart';
import 'package:cpv/registration_index.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'official_test.dart' show IndexCore, armory, effects;
import 'widget_test.dart' show openSection;

late Json snapshot;
late Directory temp;
late CpvCore real;

class PermitCore extends IndexCore {
  @override
  Future<dynamic> call(String method, [Json args = const {}]) async {
    if (method == 'registration_index') return snapshot;
    return super.call(method, args);
  }
}

Future<void> showArmory(
  WidgetTester t,
  PermitCore core, {
  bool narrow = false,
}) async {
  t.view.physicalSize = narrow ? const Size(820, 640) : const Size(1260, 920);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  await t.pumpWidget(
    CpvApp(core: core, initial: core.initial, nativeWindow: false),
  );
  await t.pumpAndSettle();
  await openSection(t, 4);
  await t.pumpAndSettle();
  final button = find.byKey(const ValueKey('registration-armory'));
  if (button.hitTestable().evaluate().isEmpty) await t.ensureVisible(button);
  await t.tap(button);
  await t.pumpAndSettle();
}

Future<void> search(WidgetTester t, String query) async {
  final filter = find.descendant(
    of: find.byType(AlertDialog),
    matching: find.byType(TextField),
  );
  await t.enterText(filter.last, query);
  await t.pumpAndSettle();
}

Future<void> press(WidgetTester t, Finder finder) async {
  if (finder.hitTestable().evaluate().isEmpty) await t.ensureVisible(finder);
  await t.pumpAndSettle();
  await t.tap(finder);
  await t.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    final exe = File(
      Platform.environment['CPV_TEST_CORE'] ??
          '../backend/target/release/cpv-core.exe',
    ).absolute;
    temp = await Directory.systemTemp.createTemp('cpv-permit-widget-');
    final process = await Process.start(
      exe.path,
      [],
      environment: {'CPV_PROFILE': temp.path},
    );
    real = CpvCore(process);
    await real.call('bootstrap');
    snapshot = Json.from(await real.call('registration_index'));
    final flutter = Platform.environment['FLUTTER_ROOT'];
    for (final (font, path) in [
      ('Microsoft YaHei UI', 'C:/Windows/Fonts/msyh.ttc'),
      ('Consolas', 'C:/Windows/Fonts/consola.ttf'),
      (
        'MaterialIcons',
        '$flutter/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
      ),
    ]) {
      final file = File(path);
      if (file.existsSync()) {
        await (FontLoader(font)..addFont(
              Future.value(ByteData.sublistView(file.readAsBytesSync())),
            ))
            .load();
      }
    }
  });
  tearDownAll(() async {
    await real.close();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test(
    'real core returns all eligible stable IDs and no invented official pair',
    () async {
      final rows = buildRegistrationIndex(snapshot, armory, effects);
      final eligible = rows.where((r) => r['localPermit'] != null);
      expect(eligible.length, 59);
      expect(
        eligible.every(
          (r) =>
              r['licenseMixId'] == null &&
              r['childMixId'] == null &&
              r['registered'] != true,
        ),
        isTrue,
      );
      expect(eligible.map((r) => r["stratagemTypeId"]), isNot(contains(155)));
      expect(
        eligible.map((r) => r['stratagemTypeId']),
        containsAll([5, 20, 32, 79, 109, 115, 125, 140]),
      );
      expect(
        rows.singleWhere((r) => r['stratagemTypeId'] == 156)['localPermit'],
        isNull,
      );
      expect(
        rows
            .where((r) => r['itemId'] == null)
            .every((r) => r['localPermit'] == null),
        isTrue,
      );
      final flare = eligible.singleWhere((r) => r['stratagemTypeId'] == 5);
      expect(registrationMatches(flare, '3964665861'), isTrue);
      expect(flare['extendedId'], 9046);
      expect(flare['trialMixId'], 1695682779);
      final plan = await real.call('inventory_preview', {
        'enabled': true,
        'localPermits': snapshot['localPermitOptions'],
        'items': [],
        'customization': [],
      });
      expect(plan['localPermits'], hasLength(59));
      expect(
        (await real.call('inventory_preview'))['localPermits'],
        plan['localPermits'],
      );
      expect(
        (await real.call('registration_index'))['localPermitOptions'],
        snapshot['localPermitOptions'],
      );
    },
  );

  testWidgets(
    'generate, undo, stage, save and remove a flare without changing manual IDs',
    (t) async {
      final core = PermitCore();
      core.inventory['items'] = [
        {'mixId': 1234, 'amount': 1, 'isDiscovered': true},
      ];
      await showArmory(t, core);
      await search(t, '1695682779');
      expect(find.text('Type #5'), findsOneWidget);
      expect(find.text('1/173'), findsOneWidget);
      await press(t, find.text('生成自选许可'));
      expect(find.textContaining('3964665861'), findsOneWidget);
      expect(find.textContaining('3319602954'), findsOneWidget);
      expect(find.text('加入草稿 (1)'), findsOneWidget);
      await expectLater(
        find.byType(CpvApp),
        matchesGoldenFile('previews/local-flare.png'),
      );
      await press(t, find.text('撤回本项'));
      expect(find.text('加入草稿 (0)'), findsOneWidget);
      await press(t, find.text('生成自选许可'));
      await press(t, find.text('加入草稿 (1)'));
      expect(core.inventory.containsKey('localPermits'), isFalse);
      expect(find.byKey(const ValueKey('local-permit-5')), findsOneWidget);
      await press(t, find.byKey(const ValueKey('save-local-permits')));
      expect(core.inventory['localPermits'], [
        [5, 1695682779, 3964665861, 3319602954],
      ]);
      expect(core.inventory['items'].single['mixId'], 1234);
      await expectLater(
        find.byType(CpvApp),
        matchesGoldenFile('previews/local-saved.png'),
      );
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
      await showArmory(t, core);
      await search(t, '1695682779');
      expect(find.text('已选'), findsWidgets);
      await press(t, find.text('取消').last);
      final chip = t.widget<InputChip>(
        find.byKey(const ValueKey('local-permit-5')),
      );
      chip.onDeleted!();
      await t.pumpAndSettle();
      await press(t, find.byKey(const ValueKey('save-local-permits')));
      expect(core.inventory.containsKey('localPermits'), isFalse);
      expect(core.inventory['items'].single['mixId'], 1234);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'batch matches filter, staged edits cancel cleanly and all 59 save',
    (t) async {
      final core = PermitCore();
      Future<void> chooseLocal() async {
        await press(t, find.byType(DropdownButton<String>).last);
        await press(t, find.text('可生成许可').last);
      }

      await showArmory(t, core);
      await chooseLocal();
      expect(find.text('59/173'), findsOneWidget);
      await search(t, '1695682779');
      await press(t, find.text('批量生成 (1)'));
      expect(find.text('加入草稿 (1)'), findsOneWidget);
      await press(t, find.text('恢复默认'));
      expect(find.text('加入草稿 (0)'), findsOneWidget);
      await chooseLocal();
      await expectLater(
        find.byType(CpvApp),
        matchesGoldenFile('previews/local-batch.png'),
      );
      await press(t, find.text('批量生成 (59)'));
      await press(t, find.text('加入草稿 (59)'));
      expect(core.inventory.containsKey('localPermits'), isFalse);
      await press(t, find.byKey(const ValueKey('save-local-permits')));
      expect(core.inventory['localPermits'], hasLength(59));
      expect(core.inventory['items'], isEmpty);
      await press(t, find.byKey(const ValueKey('local-permits-clear')));
      await press(t, find.byKey(const ValueKey('save-local-permits')));
      expect(core.inventory.containsKey('localPermits'), isFalse);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('narrow mixed official and local drafts cancel without saving', (
    t,
  ) async {
    final core = PermitCore();
    await showArmory(t, core, narrow: true);
    await search(t, '#1439');
    await press(t, find.text('加入配装草稿'));
    await search(t, '1695682779');
    await press(t, find.text('生成自选许可'));
    expect(find.text('加入草稿 (2)'), findsOneWidget);
    await press(t, find.text('取消').last);
    expect(core.inventory['items'], isEmpty);
    expect(core.inventory.containsKey('localPermits'), isFalse);
    await t.pumpWidget(const SizedBox());
  });
}
