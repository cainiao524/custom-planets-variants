// Companion to docs/MUSE_OFFICIAL_SYNC.md. No publishing or player profile access.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../ui/lib/grant_reader.dart';
import '../ui/lib/official_client.dart';
import 'check_official_grants.dart' as grants;

typedef Row = Map<String, dynamic>;
const hashKeys = {
  'gameplayEffectId32',
  'nameHash',
  'descriptionFluffHash',
  'descriptionGamePlayLongHash',
  'descriptionGamePlayShortHash',
};
const fields = {
  'id',
  'effectType',
  'flags',
  ...hashKeys,
  'valueTypes',
  'values',
};

Map<int, Row> index(List rows, {bool official = false}) {
  final result = <int, Row>{};
  for (final row in rows) {
    if (row is! Row ||
        row['id'] is! int ||
        row['id'] <= 0 ||
        row['id'] > 0x7fffffff ||
        result.containsKey(row['id']) ||
        !row.keys.toSet().containsAll(fields) ||
        (official && row.length != fields.length) ||
        row['valueTypes'] is! List ||
        row['values'] is! List ||
        row['values'].length != 2 ||
        row['valueTypes'].length != row['values'].length ||
        !(row['valueTypes'] as List).every((x) => x is int) ||
        !(row['values'] as List).every((x) => x is num && x.isFinite) ||
        ![...hashKeys, 'flags', 'effectType'].every((k) => row[k] is int) ||
        hashKeys.any((k) => row[k] < -2147483648 || row[k] > 0xffffffff)) {
      throw const FormatException(
        'Review missing, extra, malformed or duplicate effect fields.',
      );
    }
    result[row['id']] = {
      for (final k in fields)
        k: hashKeys.contains(k) ? (row[k] as int).toUnsigned(32) : row[k],
    };
  }
  if (result.isEmpty) throw const FormatException('Empty effect catalog');
  return result;
}

List<Row> fieldChanges(List bundled, List live) {
  final old = index(bundled);
  final current = index(live, official: true);
  final differences = <Row>[];
  for (final id in current.keys.toList()..sort()) {
    if (!old.containsKey(id)) continue;
    final delta = <String, dynamic>{};
    for (final key in fields) {
      final a = old[id]![key], b = current[id]![key];
      if (jsonEncode(a) != jsonEncode(b)) {
        delta[key] = {'before': a, 'after': b};
      }
    }
    if (delta.isNotEmpty) differences.add({'id': id, 'fields': delta});
  }
  return differences;
}

// Include the complete cat.10/11 projection, not only items granted via Type 32.
Row itemChanges(List bundled, List items) {
  Map<String, List> keyed(Iterable<List> rows) {
    final result = <String, List>{};
    for (final r in rows) {
      final key = jsonEncode(r);
      if (result.containsKey(key))
        throw const FormatException('Duplicate item projection');
      result[key] = r;
    }
    return result;
  }

  final before = keyed(bundled.cast<List>());
  final after = keyed([
    for (final r in items)
      if ([10, 11].contains(r['progressionCategory']))
        [r['progressionCategory'], r['itemId'], r['mixId'], r['parentId']],
  ]);
  if (after.isEmpty) throw const FormatException('Missing item catalog');
  return {
    'added': [
      for (final k in after.keys)
        if (!before.containsKey(k)) after[k],
    ],
    'removed': [
      for (final k in before.keys)
        if (!after.containsKey(k)) before[k],
    ],
  };
}

// Use the existing CPV writer and a fresh profile. The generated archive is a
// review artifact only. A second fresh core must accept it without changing it.
Future<String> project(String remote, Row live) async {
  final core = grants.source(
    Platform.isWindows
        ? 'backend/target/release/cpv-core.exe'
        : 'backend/target/release/cpv-core',
  );
  if (!core.existsSync())
    throw StateError('Build the release core from this checkout first.');
  final tmp = await Directory.systemTemp.createTemp('cpv-muse-');
  Process? child;
  try {
    final p = child = await Process.start(
      core.absolute.path,
      [],
      workingDirectory: tmp.path,
      environment: {'CPV_PROFILE': tmp.path},
    );
    final output = p.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .toList();
    final errors = p.stderr.drain<void>();
    p.stdin.writeln(
      jsonEncode({
        'id': 1,
        'method': 'merge_grant_archive',
        'args': {'remote': remote},
      }),
    );
    p.stdin.writeln(
      jsonEncode({'id': 2, 'method': 'official_sync', 'args': live}),
    );
    p.stdin.writeln(jsonEncode({'id': 3, 'method': 'shutdown', 'args': {}}));
    await p.stdin.close();
    final rc = await p.exitCode.timeout(const Duration(seconds: 45));
    await errors;
    final replies = (await output).map(jsonDecode).toList();
    if (rc != 0 ||
        replies.length < 2 ||
        replies[0]['id'] != 1 ||
        replies[1]['id'] != 2 ||
        replies[0]['result']?['view'] is! Map ||
        replies[1]['result']?['report'] is! Map) {
      throw StateError('CPV core rejected the reference or official snapshot.');
    }
    return await File('${tmp.path}/grant-archive.json').readAsString();
  } finally {
    if (child != null && child.kill()) await child.exitCode;
    await tmp.delete(recursive: true);
  }
}

Future<void> main(List<String> args) async {
  if (args.length > 1 || (args.isNotEmpty && args.single != '--prepare')) {
    stderr.writeln('dart tools/muse_official_sync.dart [--prepare]');
    exitCode = 64;
    return;
  }
  final client = OfficialClient();
  try {
    final local = grants.entries(
      await grants.source('assets/grant_archive.json').readAsString(),
    );
    final bundled =
        jsonDecode(
              await grants.source('assets/war_catalog.json').readAsString(),
            )['effects']
            as List;
    final history =
        jsonDecode(
              await grants
                  .source('assets/registration_history.json')
                  .readAsString(),
            )['snapshots']
            as List;
    final remote = await GrantReader().fetch();
    final archive = grants.entries(remote);
    grants.requireSuperset(local, archive);
    final live = await client.fetch();
    final report = grants.compare(live, archive, local, bundled);
    final edits = fieldChanges(bundled, live['effects']);
    final items = itemChanges(history.last['rows'], live['items']);
    final added = report['catalogAddedIds'] as List;
    final changedIds = {...added, for (final e in edits) e['id']};
    final now = DateTime.now().toUtc();
    report.addAll({
      'checkedAt': now.toIso8601String(),
      'catalogFieldChanges': edits,
      'newEffects': [
        for (final r in live['effects'])
          if (added.contains(r['id'])) r,
      ],
      'registrationDelta': items,
      'changedEffectItems': [
        for (final r in live['effects'])
          if (changedIds.contains(r['id']) &&
              [32, 36].contains(r['effectType']) &&
              (r['valueTypes'] as List).isNotEmpty &&
              r['valueTypes'][0] == 4)
            {
              'id': r['id'],
              'matches': [
                for (final i in live['items'])
                  if (i['mixId'] == r['values'][0]) i,
              ],
            },
      ],
      'coreVerified': false,
      'candidate': null,
      'published': false,
    });
    final changed =
        [
          ...edits,
          ...added,
          ...report['catalogRemovedIds'],
          ...report['newParameters'],
          ...report['changedItemMixIds'],
          ...report['unresolvedItemMixIds'],
          ...items['added'],
          ...items['removed'],
        ].isNotEmpty ||
        report['missingInBundle'] != 0;
    if (args.isNotEmpty) {
      final raw = await project(remote, live);
      final candidate = grants.entries(raw);
      grants.requireSuperset(archive, candidate);
      final after = grants.compare(live, candidate, local, bundled);
      if ((after['newParameters'] as List).isNotEmpty ||
          (after['changedItemMixIds'] as List).isNotEmpty ||
          (after['unresolvedItemMixIds'] as List).isNotEmpty ||
          utf8.encode(raw).length > GrantReader.maxBytes) {
        throw StateError(
          'Unresolved grant or public archive size conflict. No candidate written.',
        );
      }
      await grants.verifyWithCore(raw);
      report['coreVerified'] = true;
      if (raw != remote) {
        final base = Directory('${grants.root.path}/build/muse');
        await base.create(recursive: true);
        final run = await base.createTemp('candidate-');
        final dest = File('${run.path}/official-grants.json');
        await dest.writeAsString(raw, flush: true);
        report['candidate'] =
            'build/muse/${run.uri.pathSegments.where((s) => s.isNotEmpty).last}/official-grants.json';
      }
    }
    print(const JsonEncoder.withIndent('  ').convert(report));
    if (changed || report['candidate'] != null) exitCode = 2;
  } catch (e) {
    stderr.writeln('Incomplete audit. Do not publish. ${e.runtimeType}: $e');
    exitCode = 1;
  } finally {
    client.close();
  }
}
