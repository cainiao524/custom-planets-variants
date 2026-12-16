import 'package:cpv/terrain_preview.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object> terrain(
  int hash,
  String name,
  String internal,
  String region,
) => {
  'settingsHash': hash,
  'name': name,
  'internalName': internal,
  'lowlandRegion': region,
  'highlandRegion': region,
};

void main() {
  testWidgets('chooses entry independently and exports only an offline plan', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final snapshot = {
      'warId': 801,
      'layoutVersion': 727,
      'planetInfos': [
        {'index': 100, 'settingsHash': 123},
        {'index': 101, 'settingsHash': 555},
      ],
    };
    final terrainRows = [
      terrain(123, 'Sand Planet', 'planet_042', 'region_sandy'),
      terrain(789, 'Pine Forest', 'planet_forest_base', 'region_coniferous'),
      for (var i = 0; i < 436; i++)
        terrain(1000 + i, 'Other $i', 'planet_other_$i', 'region_other'),
    ];
    final catalog = {
      'build': 27243501,
      'planetTableSha256':
          'aaa219597075d517bd483bbbf531f306c9539b0d010cf4dfd4b2166449164809',
      'planets': terrainRows,
    };
    Object? input;
    Map<String, Object>? saved;
    await tester.pumpWidget(
      MaterialApp(
        home: TerrainPreviewDialog(
          english: true,
          planetName: (i) => i == 100 ? 'Entry' : 'Second',
          catalogIdentitySha256:
              '175556ae95276d13943da94222faac1b08100017a305d599e2379de86b67887a',
          pickJson: () async => input,
          exportPlan: (plan) async {
            saved = plan;
            return true;
          },
        ),
      ),
    );
    input = {...catalog, 'build': 25480438};
    await tester.tap(find.text('Open terrain catalog'));
    await tester.pumpAndSettle();
    expect(
      find.text('Choose a complete 8.0.1 terrain catalog.'),
      findsOneWidget,
    );

    input = catalog;
    await tester.tap(find.text('Open terrain catalog'));
    await tester.pumpAndSettle();
    expect(find.text('Sand Planet'), findsOneWidget);
    input = snapshot;
    await tester.tap(find.text('Open WarInfo snapshot'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Entry · #100').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Absent from snapshot'));
    await tester.pumpAndSettle();
    expect(find.text('Sand Planet'), findsNothing);
    await tester.enterText(
      find.byType(TextField),
      'pine coniferous 0x00000315',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pine Forest'));
    await tester.pumpAndSettle();
    expect(find.text('0x0000007B → 0x00000315'), findsOneWidget);
    final export = find.widgetWithText(FilledButton, 'Export offline plan');
    input = null;
    await tester.tap(find.text('Replace WarInfo snapshot'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(export).onPressed, isNotNull);

    input = {
      ...snapshot,
      'planetInfos': [
        {'index': 100, 'settingsHash': 123},
        {'index': 100, 'settingsHash': 555},
      ],
    };
    await tester.tap(find.text('Replace WarInfo snapshot'));
    await tester.pumpAndSettle();
    expect(find.text('Choose a valid WarInfo snapshot.'), findsOneWidget);
    expect(tester.widget<FilledButton>(export).onPressed, isNull);
    expect(find.byKey(const ValueKey('terrain-hash-preview')), findsNothing);
    expect(saved, isNull);

    input = snapshot;
    await tester.tap(find.text('Open WarInfo snapshot'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Entry · #100').last);
    await tester.pumpAndSettle();
    expect(find.text('0x0000007B → 0x00000315'), findsOneWidget);

    input = {
      ...catalog,
      'planets': [terrainRows.first, ...terrainRows.take(437)],
    };
    await tester.tap(find.text('Replace terrain catalog'));
    await tester.pumpAndSettle();
    expect(
      find.text('Choose a complete 8.0.1 terrain catalog.'),
      findsOneWidget,
    );
    expect(tester.widget<FilledButton>(export).onPressed, isNull);
    expect(saved, isNull);

    input = {
      ...catalog,
      'planets': [
        {...terrainRows[0], 'settingsHash': 789},
        {...terrainRows[1], 'settingsHash': 123},
        ...terrainRows.skip(2),
      ],
    };
    await tester.tap(find.text('Open terrain catalog'));
    await tester.pumpAndSettle();
    expect(
      find.text('Choose a complete 8.0.1 terrain catalog.'),
      findsOneWidget,
    );
    expect(tester.widget<FilledButton>(export).onPressed, isNull);
    expect(saved, isNull);

    input = catalog;
    await tester.tap(find.text('Open terrain catalog'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pine Forest'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Export offline plan'));
    await tester.pumpAndSettle();
    expect(saved, {
      'build': 27243501,
      'warId': 801,
      'layoutVersion': 727,
      'changes': [
        {
          'targetIndex': 100,
          'expectedSettingsHash': 123,
          'sourceSettingsHash': 789,
        },
      ],
    });
    expect(find.text('Offline plan exported.'), findsOneWidget);
    await tester.tap(find.text('Keep original terrain'));
    await tester.pumpAndSettle();
    expect(find.text('0x0000007B → 0x0000007B'), findsOneWidget);
    expect(tester.widget<FilledButton>(export).onPressed, isNull);
    expect(snapshot['planetInfos'], [
      {'index': 100, 'settingsHash': 123},
      {'index': 101, 'settingsHash': 555},
    ]);
    expect(tester.takeException(), isNull);
  });
}
