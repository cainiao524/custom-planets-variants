import 'package:cpv/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide matches;
import 'widget_test.dart' show FakeCore;

void main() {
  testWidgets('proxy route remains opt-in and accepts a user-specified port', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 960);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final core = FakeCore();
    await tester.pumpWidget(
      CpvApp(core: core, initial: core.initial, nativeWindow: false),
    );
    await tester.tap(find.byKey(const ValueKey('nav-2')));
    await tester.pumpAndSettle();
    expect(find.text('自动探测本机'), findsNothing);
    await tester.tap(find.text('使用上游 HTTP 代理'));
    await tester.pumpAndSettle();
    expect(core.settings['useSystemProxy'], isTrue);
    await tester.tap(find.text('自动探测本机'));
    await tester.pumpAndSettle();
    expect(core.settings['upstreamMode'], 'auto');
    await tester.tap(find.text('手填地址'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '7897');
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(core.settings['upstreamMode'], 'manual');
    expect(core.settings['upstreamAddress'], '7897');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('delivery status separates readiness from grant collisions', (
    tester,
  ) async {
    final core = FakeCore();
    core.settings['useSystemProxy'] = true;
    core.state.addAll({
      'ready': true,
      'active': true,
      'upstream': 'http://127.0.0.1:7890',
      'playfabRelay': true,
      'health': {
        'last_status_at': 1800000000,
        'status_poll_seconds': 15,
        'extended_total': 100,
        'extended_ready': 98,
        'extended_pending': [9002],
        'extended_collisions': [9007],
        'atlas_cache_hits': 3,
      },
    });
    await tester.pumpWidget(
      CpvApp(core: core, initial: core.initial, nativeWindow: false),
    );
    await tester.tap(find.byKey(const ValueKey('nav-2')));
    await tester.pumpAndSettle();
    expect(find.textContaining('预计下次'), findsOneWidget);
    expect(find.textContaining('98 / 100'), findsOneWidget);
    expect(find.textContaining('注册冲突 · #9007'), findsOneWidget);
    expect(find.textContaining('待注册 · #9002'), findsOneWidget);
    expect(find.textContaining('http://127.0.0.1:7890'), findsOneWidget);
    expect(find.text('复制日志'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
