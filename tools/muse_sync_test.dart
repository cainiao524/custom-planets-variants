// Offline smoke test. The fabricated definitions never leave a temporary profile.
import 'dart:convert';

import 'check_official_grants.dart' as grants;
import 'muse_official_sync.dart' as muse;

Future<void> main() async {
  final seed = await grants.source('assets/grant_archive.json').readAsString();
  final old = grants.entries(seed);
  final d = old.values
      .expand((e) => e['definitions'] as List)
      .firstWhere((r) => r['id'] == 1439);
  final copy = <String, dynamic>{
    ...d,
    'values': [2257364273, 4],
  };
  final fixture = <String, dynamic>{
    'warId': 801,
    'info': {
      'warId': 801,
      'layoutVersion': 735,
      'planetInfos': [
        {'index': 100, 'planetNameId32': 9, 'settingsHash': 3515299681},
      ],
    },
    'status': {
      'warId': 801,
      'layoutVersion': 735,
      'time': 1,
      'planetStatus': [
        {'index': 100, 'owner': 2, 'players': 0},
      ],
      'planetActiveEffects': [],
      'globalEvents': [],
      'spaceStations': [],
    },
    'effects': [copy],
    'items': [
      {
        'progressionCategory': 10,
        'itemId': 2428534546,
        'mixId': 2257364273,
        'parentId': 3713958336,
      },
      {'progressionCategory': 11, 'itemId': 3713958336, 'mixId': 3713958336},
    ],
  };
  final candidate = await muse.project(seed, fixture);
  final next = grants.entries(candidate);
  grants.requireSuperset(old, next);
  grants.check(
    next.values.any((v) => v['mixId'] == 2257364273 && v['uses'] == 4),
    'Missing new combination',
  );
  grants.check(
    next.values.any((v) => v['mixId'] == 2257364273 && v['uses'] == 3),
    'Lost previous combination',
  );
  grants.check(
    await muse.project(candidate, fixture) == candidate,
    'Repeated run changed the archive',
  );
  await grants.verifyWithCore(candidate);
  final synthetic = <String, dynamic>{...d, 'id': 888888};
  fixture['effects'] = [synthetic];
  final alias = grants.entries(await muse.project(candidate, fixture));
  grants.requireSuperset(next, alias);
  grants.check(
    alias.length == next.length &&
        alias.values.any(
          (r) => (r['definitions'] as List).any((v) => v['id'] == 888888),
        ),
    'Same MixID/uses did not reuse an alias',
  );
  final effect = <String, dynamic>{
    ...d,
    'id': 1441,
    'effectType': 36,
    'values': [4294006725, -90],
  };
  final edited = <String, dynamic>{
    ...effect,
    'values': [4294006725, -45],
  };
  grants.check(
    muse
        .fieldChanges([effect], [edited])
        .single['fields']
        .containsKey('values'),
    'Missed ordinary value change',
  );
  fixture['effects'] = [d, effect];
  grants.check(
    await muse.project(candidate, fixture) == candidate,
    'Cooldown added a grant or removed history',
  );
  var rejected = false;
  try {
    muse.index([effect, effect], official: true);
  } on FormatException {
    rejected = true;
  }
  grants.check(rejected, 'Duplicate effect accepted');
  print(
    jsonEncode({
      'offline': true,
      'retainedHistory': true,
      'idempotent': true,
      'aliasReused': true,
      'type36Isolated': true,
      'duplicateRejected': true,
    }),
  );
}
