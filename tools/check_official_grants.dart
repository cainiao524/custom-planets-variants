// Run from this checkout. No account, game session, or profile is used.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../ui/lib/grant_reader.dart';
import '../ui/lib/official_client.dart';

typedef Row = Map<String, dynamic>;
final root = File.fromUri(Platform.script).parent.parent;
File source(String path) => File('${root.path}/$path');
const _hashes = [
  'gameplayEffectId32',
  'nameHash',
  'descriptionFluffHash',
  'descriptionGamePlayLongHash',
  'descriptionGamePlayShortHash',
];

void check(bool ok, String message) {
  if (!ok) throw FormatException(message);
}

String signature(Row row) {
  final values = row['values'], types = row['valueTypes'];
  check(
    row['effectType'] == 32 &&
        row['id'] is int &&
        row['id'] > 0 &&
        values is List &&
        values.length == 2 &&
        values.every(
          (n) => n is num && n >= 0 && n <= 0xffffffff && n == n.toInt(),
        ) &&
        values.first > 0 &&
        values.last <= 65535 &&
        types is List &&
        types.length == 2 &&
        types[0] == 4 &&
        (types[1] == 1 || (types[1] == 0 && values[1] == 0)),
    'Unsupported grant #${row["id"]}',
  );
  check(
    row.length == 10 &&
        row['flags'] is int &&
        _hashes.every(
          (k) => row[k] is int && row[k] >= -2147483648 && row[k] <= 0xffffffff,
        ),
    'Unexpected fields in grant #${row["id"]}',
  );
  return jsonEncode([
    row['id'],
    row['flags'],
    for (final k in _hashes) (row[k] as int).toUnsigned(32),
    ...types,
    for (final n in values) (n as num).toInt(),
  ]);
}

Map<int, Row> entries(String raw) {
  final doc = jsonDecode(raw);
  check(
    doc is Map &&
        doc.length == 2 &&
        doc['schema'] == 1 &&
        doc['entries'] is List &&
        doc['entries'].isNotEmpty &&
        doc['entries'].length <= 8192,
    'Invalid archive',
  );
  final result = <int, Row>{};
  final identities = <String>{};
  for (final r in doc['entries']) {
    final id = r['extensionId'];
    check(
      id is int &&
          id > 0 &&
          !result.containsKey(id) &&
          identities.add('${r["mixId"]}/${r["uses"]}') &&
          r['definitions'] is List &&
          r['definitions'].isNotEmpty,
      'Duplicate or incomplete grant',
    );
    for (final d in r['definitions']) {
      signature(d);
      check(
        d['values'][0] == r['mixId'] && d['values'][1] == r['uses'],
        'Unexpected binding for #$id',
      );
    }
    result[id] = r;
  }
  return result;
}

Set<String> history(Row row) => {
  for (final d in row['definitions']) signature(d),
};

void requireSuperset(Map<int, Row> baseline, Map<int, Row> candidate) {
  for (final e in baseline.entries) {
    final old = e.value, next = candidate[e.key];
    check(
      next != null &&
          next['mixId'] == old['mixId'] &&
          next['uses'] == old['uses'] &&
          history(next).containsAll(history(old)),
      'Archive would drop or rewrite #${e.key}',
    );
    if (old['item'] != null) {
      final before = old['item'], after = next!['item'];
      check(
        after != null &&
            before['category'] == after['category'] &&
            before['itemId'] == after['itemId'] &&
            (before['permitMixId'] == 0 ||
                before['permitMixId'] == after['permitMixId']),
        'Item conflict #${e.key}',
      );
    }
  }
}

Row compare(
  Row live,
  Map<int, Row> repo,
  Map<int, Row> local,
  List bundledEffects,
) {
  final all = <int, int>{};
  for (final row in live['effects']) {
    check(
      row['id'] is int &&
          !all.containsKey(row['id']) &&
          row['effectType'] is int,
      'Invalid or duplicate effect',
    );
    all[row['id']] = row['effectType'];
  }
  final baseline = <int, int>{
    for (final row in bundledEffects)
      row['id'] as int: row['effectType'] as int,
  };
  final items = live['items'] as List;
  final permits = {
    for (final row in items)
      if (row['progressionCategory'] == 11) row['mixId'],
  };
  check(
    permits.isNotEmpty && items.any((v) => v['progressionCategory'] == 10),
    'Missing licence or item catalogue',
  );
  final itemChanges = <int>{}, itemMissing = <int>{};
  final definitions = <String, int>{};
  final stored = <String, int>{};
  for (final row in repo.values) {
    for (final d in row['definitions']) {
      stored[signature(d)] = d['id'];
    }
  }
  for (final d in live['effects']) {
    if (d['effectType'] == 32) {
      definitions[signature(d)] = d['id'];
    }
  }
  check(
    definitions.isNotEmpty,
    'No valid Type 32 grants returned. Review the API before updating.',
  );
  final fromGame = definitions.values.toSet(), fromRepo = stored.values.toSet();
  final changed = {
    for (final kv in definitions.entries)
      if (fromRepo.contains(kv.value) && !stored.containsKey(kv.key)) kv.value,
  };
  final missing = {...fromGame.difference(fromRepo), ...changed};
  final currentMixes = {
    for (final row in live['effects'])
      if (row['effectType'] == 32) row['values'][0],
  };
  for (final record in repo.values) {
    final mix = record['mixId'] as int;
    if (!currentMixes.contains(mix)) continue;
    final matches = items.where((r) => r['mixId'] == mix).toList();
    if (matches.isEmpty) {
      itemMissing.add(mix);
      continue;
    }
    if (matches.length != 1) {
      itemChanges.add(mix);
      continue;
    }
    final row = matches.single, storedItem = record['item'];
    final parent =
        row['progressionCategory'] == 10 && permits.contains(row['parentId'])
        ? row['parentId']
        : 0;
    if (storedItem == null ||
        storedItem['itemId'] != row['itemId'] ||
        storedItem['category'] != row['progressionCategory'] ||
        storedItem['permitMixId'] != parent) {
      itemChanges.add(mix);
    }
  }
  final bundled = {for (final r in local.values) ...history(r)};
  return {
    'warId': live['warId'],
    'layout': live['info']['layoutVersion'],
    'totalEffects': live['effects'].length,
    'catalogAddedIds':
        all.keys.toSet().difference(baseline.keys.toSet()).toList()..sort(),
    'catalogRemovedIds':
        baseline.keys.toSet().difference(all.keys.toSet()).toList()..sort(),
    'catalogChangedTypeIds': [
      for (final id in all.keys)
        if (baseline.containsKey(id) && baseline[id] != all[id]) id,
    ]..sort(),
    'grantDefinitions': definitions.length,
    'changedItemMixIds': itemChanges.toList()..sort(),
    'unresolvedItemMixIds': itemMissing.toList()..sort(),
    'repositoryDefinitions': stored.length,
    'repositoryPicks': repo.length,
    'bundledDefinitions': bundled.length,
    'bundledPicks': local.length,
    'addedIds': fromGame.difference(fromRepo).toList()..sort(),
    'changedIds': changed.toList()..sort(),
    'retiredIds': fromRepo.difference(fromGame).toList()..sort(),
    'missingInBundle': stored.keys.where((k) => !bundled.contains(k)).length,
    'newParameters': [
      for (final d in live['effects'])
        if (d['effectType'] == 32 && missing.contains(d['id']))
          {'id': d['id'], 'mixId': d['values'][0], 'uses': d['values'][1]},
    ],
  };
}

/// Only the anonymous repository download may become the embedded baseline.
/// The same validators used by the app run with a new disposable profile.
Future<void> verifyWithCore(String raw) async {
  final core = source(
    Platform.isWindows
        ? 'backend/target/release/cpv-core.exe'
        : 'backend/target/release/cpv-core',
  );
  if (!core.existsSync())
    throw StateError(
      'Build the current release core first. See docs/UPDATE_OFFICIAL_GRANTS.md',
    );
  final temp = await Directory.systemTemp.createTemp('cpv-archive-check-');
  Process? child;
  try {
    final p = child = await Process.start(
      core.path,
      [],
      workingDirectory: temp.path,
      environment: {'CPV_PROFILE': temp.path},
    );
    final errors = p.stderr.drain<void>();
    final result = p.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .toList();
    p.stdin.writeln(
      jsonEncode({
        'id': 1,
        'method': 'merge_grant_archive',
        'args': {'remote': raw},
      }),
    );
    p.stdin.writeln(jsonEncode({'id': 2, 'method': 'shutdown', 'args': {}}));
    await p.stdin.close();
    final exit = await p.exitCode.timeout(const Duration(seconds: 30));
    await errors;
    final lines = await result;
    check(
      exit == 0 &&
          lines.isNotEmpty &&
          jsonDecode(lines.first)['result']?['view'] is Map,
      'Core rejected the archive',
    );
    final normalized = await File('${temp.path}/grant-archive.json')
        .readAsString();
    check(
      normalized == raw,
      'Unexpected normalization or missing data. No changes made.',
    );
  } finally {
    if (child != null) {
      if (child.kill()) await child.exitCode;
    }
    await temp.delete(recursive: true);
  }
}

Future<void> main(List<String> args) async {
  if (args.contains('--help')) {
    print(
      'dart tools/check_official_grants.dart [--offline | --refresh-bundled]',
    );
    return;
  }
  final offline = args.contains('--offline');
  final refresh = args.contains('--refresh-bundled');
  if (args.length > 1 || (args.isNotEmpty && !offline && !refresh)) {
    stderr.writeln('Invalid arguments. Use --help.');
    exitCode = 64;
    return;
  }
  try {
    final seed = source('assets/grant_archive.json');
    final previous = await seed.readAsString();
    final local = entries(previous);
    if (offline) {
      print(
        jsonEncode({
          'mode': 'offline',
          'bundledDefinitions': local.values.expand(history).length,
          'bundledPicks': local.length,
          'modified': false,
        }),
      );
      return;
    }
    final remote = await GrantReader().fetch();
    final archive = entries(remote);
    requireSuperset(local, archive);
    final live = await OfficialClient().fetch();
    final catalog = jsonDecode(
      await source('assets/war_catalog.json').readAsString(),
    );
    final report = compare(live, archive, local, catalog['effects']);
    report['checkedAt'] = DateTime.now().toUtc().toIso8601String();
    report['modified'] = false;
    final pending =
        report['newParameters'].isNotEmpty ||
        report['changedItemMixIds'].isNotEmpty;
    if (refresh && !pending) {
      await verifyWithCore(remote);
      report['coreVerified'] = true;
      if (previous != remote) {
        final tmp = await seed.parent.createTemp('.grants-check-');
        try {
          final next = File('${tmp.path}/candidate.json');
          await next.writeAsString(remote, flush: true);
          check(
            await seed.readAsString() == previous,
            'Local baseline changed during validation',
          );
          await next.rename(seed.path);
          report['modified'] = true;
        } finally {
          await tmp.delete(recursive: true);
        }
      }
    }
    print(const JsonEncoder.withIndent('  ').convert(report));
    if (pending) {
      stderr.writeln(
        'Official changes pending in the public archive. Keep this report for the maintainer.',
      );
      exitCode = 2;
    }
  } catch (e) {
    stderr.writeln('Archive check failed. No update applied. $e');
    exitCode = 1;
  }
}
