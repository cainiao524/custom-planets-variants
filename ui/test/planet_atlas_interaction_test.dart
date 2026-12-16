import 'package:cpv/planet_atlas.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> showAtlas(
    WidgetTester t, {
    bool small = false,
    ValueChanged<Object?>? onPick,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = small ? const Size(620, 700) : const Size(1160, 820);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final catalog = ValueNotifier<List<AtlasRow>>([
      {'id': 0, 'name': 'Earth'},
      {'id': 1, 'name': 'Dune'},
      {'id': 2, 'name': 'Forest'},
    ]);
    addTearDown(catalog.dispose);
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              child: const Text('Open'),
              onPressed: () async {
                final value = await showDialog<Object>(
                  context: context,
                  builder: (_) => PlanetAtlas(
                    catalog: catalog,
                    targets: const [],
                    english: false,
                    atlas: const {
                      'weather': {
                        '0': [],
                        '1': ['流星雨', '极寒'],
                        '2': ['流星雨'],
                      },
                    },
                    name: (row) => row['name'],
                    fetch: () async => [
                      for (final row in catalog.value)
                        {
                          ...row,
                          'index': row['id'],
                          'sector': 'Orion',
                          'currentOwner': row['id'] == 1
                              ? 'Humans'
                              : 'Terminids',
                          'position': {'x': (row['id'] as int) * .5, 'y': 0},
                        },
                    ],
                  ),
                );
                onPick?.call(value);
              },
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
  }

  Future<void> press(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.tap(f);
    await t.pumpAndSettle();
  }

  Finder key(String name) => find.byKey(ValueKey('atlas-$name'));
  testWidgets(
    'independent biome and weather filters combine and reset on a narrow atlas',
    (t) async {
      await showAtlas(t, small: true);
      await press(t, key('hazard'));
      await press(t, find.widgetWithText(CheckedPopupMenuItem<String>, '流星雨'));
      expect(find.textContaining('匹配 2 / 3'), findsOneWidget);
      await press(t, key('biome'));
      await press(t, find.widgetWithText(CheckedPopupMenuItem<String>, '沙漠'));
      expect(find.textContaining('匹配 1 / 3'), findsOneWidget);
      await press(t, find.byTooltip('星球资料'));
      expect(find.textContaining('33.3%'), findsOneWidget);
      await press(t, find.text('关闭'));
      await press(t, find.byTooltip('重置筛选'));
      expect(find.text('全部天气'), findsOneWidget);
      expect(find.text('全部地貌'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'atlas tilt, double-click focus, resize and copy select a distinct target',
    (t) async {
      Object? result;
      await showAtlas(t, onPick: (v) => result = v);
      final before = t.getSize(key('list')).width;
      await t.drag(key('resize'), const Offset(-50, 0));
      await t.pumpAndSettle();
      expect(t.getSize(key('list')).width, greaterThan(before));
      await press(t, key('tilt'));
      expect(find.byTooltip('切换到 2D 平面'), findsOneWidget);
      final center = t.getCenter(key('surface'));
      await t.tapAt(center);
      await t.pump(const Duration(milliseconds: 85));
      await t.tapAt(center);
      await t.pumpAndSettle();
      final map = t.widget<InteractiveViewer>(find.byType(InteractiveViewer));
      expect(
        map.transformationController!.value.getMaxScaleOnAxis(),
        greaterThan(1),
      );
      await press(t, key('copy'));
      await press(t, find.text('Dune'));
      expect(result, {'copyFrom': 0, 'copyTo': 1});
    },
  );
}
