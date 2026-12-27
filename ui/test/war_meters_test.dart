import 'package:cpv/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('story and individual meter overrides can be reset separately', (
    tester,
  ) async {
    final data = <String, dynamic>{};
    final base = <String, dynamic>{
      'storyBeatId32': 42,
      'globalResources': [
        {
          'id32': 194773219,
          'currentValue': 10,
          'maxValue': 500,
          'flags': 7,
          'changePerSecond': 0,
        },
      ],
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (context, update) => WarMeterSettings(
                en: false,
                data: data,
                atlas: base,
                onChange: (key, value) => update(() {
                  if (value == null) {
                    data.remove(key);
                  } else {
                    data[key] = value;
                  }
                }),
              ),
            ),
          ),
        ),
      ),
    );
    Future<void> tap(Finder f) async {
      await tester.ensureVisible(f);
      await tester.pumpAndSettle();
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    await tap(find.byKey(const ValueKey('story-null')));
    await tap(find.text('“阴霾”研究进展').last);
    expect(data['storyBeatId32'], 1569400648);
    await tap(find.text('全局资源计量'));
    await tap(find.byKey(const ValueKey('meter-194773219')));
    await tester.enterText(find.byKey(const ValueKey('currentValue')), '600');
    await tap(find.text('应用到草稿'));
    expect(data.containsKey('globalResources'), isFalse);
    await tester.enterText(find.byKey(const ValueKey('currentValue')), '200');
    await tap(find.text('应用到草稿'));
    final row = data['globalResources'].single;
    expect(row['currentValue'], 200);
    expect(row['flags'], 7);
    expect(base['globalResources'].single['currentValue'], 10);
    await tap(find.byKey(const ValueKey('meter-194773219')));
    await tap(find.text('恢复原战况'));
    expect(data, {'storyBeatId32': 1569400648});
    await tap(find.byKey(const ValueKey('story-1569400648')));
    await tap(find.text('沿用游戏').last);
    expect(data, isEmpty);
  });
}
