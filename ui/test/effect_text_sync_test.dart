import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:cpv/effect_text_reader.dart';
import 'package:cpv/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart' hide matches;
import 'official_test.dart' show IndexCore;

const tag = '"1234567890abcdef"';

class _Headers extends Fake implements HttpHeaders {
  final values = <String, String>{};
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) =>
      values[name] = value.toString();
  @override
  String? value(String name) => values[name];
}

class _Reply extends Fake implements HttpClientResponse {
  _Reply(this.statusCode, this.content);
  final List<int> content;
  @override
  final int statusCode;
  @override
  int get contentLength => content.length;
  @override
  final headers = _Headers()..set(HttpHeaders.etagHeader, tag);
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(content).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  Future<E> drain<E>([E? futureValue]) =>
      Stream.value(content).drain(futureValue);
}

class _Request extends Fake implements HttpClientRequest {
  _Request(this.reply);
  final _Reply reply;
  @override
  final headers = _Headers();
  @override
  bool followRedirects = true;
  @override
  Future<HttpClientResponse> close() async => reply;
}

class _Http extends Fake implements HttpClient {
  _Http(this.responses);
  final List<_Reply> responses;
  final visited = <Uri>[];
  final sent = <_Request>[];
  @override
  set connectionTimeout(Duration? timeout) {}
  @override
  set userAgent(String? value) {}
  @override
  Future<HttpClientRequest> getUrl(Uri uri) async {
    visited.add(uri);
    final req = _Request(responses.removeAt(0));
    sent.add(req);
    return req;
  }

  @override
  void close({bool force = false}) {}
}

class _TextCore extends IndexCore {
  _TextCore() {
    catalog['effectTexts'] = {'matched': 0};
  }
  int checks = 0;
  @override
  Future<dynamic> call(String method, [Json args = const {}]) async {
    if (method == 'sync_effect_texts') {
      checks++;
      expect(args['remote'], '{"test":true}');
      expect(args['etag'], tag);
      return {
        'catalog': {
          ...catalog,
          'effectTexts': {
            'matched': 229,
            'updatedRows': 1,
            'mismatched': 0,
            'missing': [1441],
            'revision': 'example',
            'updated': 1798687970,
            'etag': tag,
          },
        },
      };
    }
    return super.call(method, args);
  }
}

void main() {
  test(
    'reader bounds sizes, ignores arbitrary tags and rejects invalid responses',
    () async {
      expect(EffectTextReader.validTag('W/$tag'), isTrue);
      expect(EffectTextReader.validTag('secret'), isFalse);
      expect(EffectTextReader.validTag('$tag\r\n'), isFalse);
      for (final bytes in [
        utf8.encode('<html>oops</html>'),
        [255],
        List<int>.filled(EffectTextReader.maxBytes + 1, 0),
      ]) {
        await expectLater(
          EffectTextReader.decode(Stream.value(bytes), -1),
          throwsFormatException,
        );
      }
    },
  );
  test(
    'only fixed public sources with a conditional request and raw fallback',
    () async {
      final client = _Http([
        _Reply(304, []),
        _Reply(503, []),
        _Reply(200, utf8.encode('{"effects":[]}')),
      ]);
      await HttpOverrides.runZoned(() async {
        final reader = EffectTextReader();
        expect((await reader.fetch(etag: tag)).raw, isNull);
        expect((await reader.fetch(etag: tag)).raw, '{"effects":[]}');
        expect(client.visited, [
          EffectTextReader.sources.first,
          ...EffectTextReader.sources,
        ]);
        expect(
          client.sent.first.headers.value(HttpHeaders.ifNoneMatchHeader),
          tag,
        );
        expect(
          client.sent.last.headers.value(HttpHeaders.ifNoneMatchHeader),
          isNull,
        );
        expect(
          client.sent.last.headers.value(HttpHeaders.acceptHeader),
          'application/vnd.github.raw+json',
        );
        expect(client.sent.every((r) => !r.followRedirects), isTrue);
        reader.close();
      }, createHttpClient: (_) => client);
    },
  );
  testWidgets(
    'manual text refresh reports missing IDs, preserves plans and last success on error',
    (t) async {
      t.view.physicalSize = const Size(1180, 820);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final core = _TextCore();
      final client = _Http([
        _Reply(200, utf8.encode('{"test":true}')),
        _Reply(503, []),
        _Reply(503, []),
      ]);
      await HttpOverrides.runZoned(() async {
        await t.pumpWidget(
          CpvApp(core: core, initial: core.initial, nativeWindow: false),
        );
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('official-open')));
        await t.pumpAndSettle();
        final refresh = find.byKey(const ValueKey('effect-text-sync'));
        expect(refresh, findsOneWidget);
        await t.tap(refresh);
        await t.pumpAndSettle();
        expect(core.checks, 1);
        expect(find.textContaining('仓库缺项，沿用本地资料 · #1441'), findsOneWidget);
        await t.tap(refresh);
        await t.pumpAndSettle();
        expect(core.checks, 1);
        expect(find.textContaining('文案仓库暂时无法连接'), findsWidgets);
        expect(find.textContaining('匹配 229 条'), findsWidgets);
        expect(core.targets, isEmpty);
        await t.pumpWidget(const SizedBox());
      }, createHttpClient: (_) => client);
    },
  );
}
