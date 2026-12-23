import 'dart:convert';
import 'dart:io';
import 'package:cpv/grant_reader.dart';
import 'package:flutter_test/flutter_test.dart';
import '../../tools/check_official_grants.dart' as audit;

void main() {
  final seed = File('../assets/grant_archive.json').readAsStringSync();
  final repo = audit.entries(seed);
  final entry = repo[1501858]!;
  final original = Map<String, dynamic>.from(
    (entry['definitions'] as List).firstWhere((d) => d['id'] == 1439),
  );
  Map<String, dynamic> live(List definitions, {int? permit}) => {
    'warId': 801,
    'info': {'layoutVersion': 732},
    'effects': definitions,
    'items': [
      {
        'itemId': entry['item']['itemId'],
        'mixId': entry['mixId'],
        'parentId': permit ?? entry['item']['permitMixId'],
        'progressionCategory': 10,
      },
      {
        'itemId': 1,
        'mixId': permit ?? entry['item']['permitMixId'],
        'progressionCategory': 11,
      },
    ],
  };
  test(
    'reader accepts only a bounded document from fixed HTTPS destinations',
    () async {
      expect(GrantReader.sources.map((uri) => uri.host), [
        'raw.githubusercontent.com',
        'api.github.com',
      ]);
      expect(
        GrantReader.sources.every(
          (uri) =>
              uri.scheme == 'https' &&
              uri.userInfo.isEmpty &&
              uri.path.endsWith('/official-grants.json'),
        ),
        isTrue,
      );
      expect(
        await GrantReader.decode(Stream.value(utf8.encode(seed)), -1),
        seed,
      );
      for (final s in [
        '{}',
        '{"schema":2,"entries":[{}]}',
        '{"schema":1,"entries":[]}',
        '{"schema":1,"entries":[{}],"extra":true}',
        'bad',
      ]) {
        await expectLater(
          GrantReader.decode(Stream.value(utf8.encode(s)), -1),
          throwsFormatException,
        );
      }
      await expectLater(
        GrantReader.decode(const Stream.empty(), GrantReader.maxBytes + 1),
        throwsFormatException,
      );
      await expectLater(
        GrantReader.decode(
          Stream.fromIterable([
            List.filled(GrantReader.maxBytes, 32),
            [123],
          ]),
          -1,
        ),
        throwsFormatException,
      );
      final reader = GrantReader()..close();
      await expectLater(reader.fetch(), throwsA(isA<HttpException>()));
    },
  );
  test(
    'updating the bundle never drops historical definitions, allowance or stable identity',
    () {
      audit.requireSuperset(repo, audit.entries(seed));
      for (final p in [
        'extensionId',
        'mixId',
        'uses',
        'itemId',
        'permitMixId',
        'nameHash',
      ]) {
        final data = jsonDecode(seed);
        final row = (data['entries'] as List).singleWhere(
          (e) => e['extensionId'] == 1501858,
        );
        if (p == 'itemId' || p == 'permitMixId') {
          row['item'][p] = 1;
        } else if (p == 'nameHash') {
          row['definitions'][0][p] = 1;
        } else {
          row[p] = 1234;
        }
        expect(
          () => audit.requireSuperset(repo, audit.entries(jsonEncode(data))),
          throwsFormatException,
        );
      }
      expect(
        () => audit.requireSuperset(repo, Map.of(repo)..remove(1501858)),
        throwsFormatException,
      );
    },
  );
  test(
    'audit separates new, revised and retired grants from local effects',
    () {
      final game = live([
        {
          ...original,
          'values': [original['values'][0], 5],
        },
        {...original, 'id': 99001},
        {'id': 99002, 'effectType': 40},
      ]);
      final result = audit.compare(game, repo, repo, [
        original,
        {'id': 1200, 'effectType': 5},
      ]);
      expect(result['addedIds'], [99001]);
      expect(result['changedIds'], [1439]);
      expect(result['retiredIds'], contains(1438));
      expect(result['retiredIds'], isNot(contains(1439)));
      expect(result['catalogAddedIds'], [99001, 99002]);
      expect(result['catalogRemovedIds'], [1200]);
      expect(result['changedItemMixIds'], isEmpty);
      expect(result['newParameters'], hasLength(2));
    },
  );
  test('audit catches changed parents, malformed values and duplicate IDs', () {
    final report = audit.compare(live([original], permit: 111), repo, repo, [
      original,
    ]);
    expect(report['changedItemMixIds'], [entry['mixId']]);
    expect(
      () => audit.compare(live([original, original]), repo, repo, [original]),
      throwsFormatException,
    );
    expect(
      () => audit.compare(
        live([
          {
            ...original,
            'values': [500, 1.25],
          },
        ]),
        repo,
        repo,
        [original],
      ),
      throwsFormatException,
    );
  });
}
