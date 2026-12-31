// Smoke test the actual CPV core in a fresh disposable profile.
// Default mode compares the published file with live GWE. --local validates
// the local guide against live GWE before the maintainer updates GitHub.
import 'dart:convert';
import 'dart:io';

import '../ui/lib/effect_text_reader.dart';
import '../ui/lib/official_client.dart';
import 'check_official_grants.dart' as grants;
import 'muse_official_sync.dart' as muse;

const display = ['name', 'englishName', 'description', 'englishDescription'];

Future<Map> checkInCore(String raw, Map live) async {
  final exe = grants.source(
    Platform.isWindows
        ? 'backend/target/release/cpv-core.exe'
        : 'backend/target/release/cpv-core',
  );
  if (!exe.existsSync())
    throw StateError('Build the updated release core first.');
  final tmp = await Directory.systemTemp.createTemp('cpv-text-check-');
  Process? child;
  try {
    final p = child = await Process.start(
      exe.absolute.path,
      [],
      workingDirectory: tmp.path,
      environment: {'CPV_PROFILE': tmp.path},
    );
    final replies = p.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .map(jsonDecode)
        .toList();
    final errors = p.stderr.drain<void>();
    p.stdin.writeln(
      jsonEncode({'id': 1, 'method': 'official_sync', 'args': live}),
    );
    p.stdin.writeln(
      jsonEncode({
        'id': 2,
        'method': 'sync_effect_texts',
        'args': {'remote': raw},
      }),
    );
    p.stdin.writeln(jsonEncode({'id': 3, 'method': 'shutdown', 'args': {}}));
    await p.stdin.close();
    final result = await p.exitCode.timeout(const Duration(seconds: 60));
    await errors;
    final rows = await replies;
    if (result != 0 ||
        rows.length < 2 ||
        rows[0]['result']?['catalog'] == null ||
        rows[1]['result']?['catalog']?['effectTexts'] == null) {
      throw StateError(
        'Core rejected the official snapshot or text catalog. ${rows.take(2).map((r) => r["error"]).toList()}',
      );
    }
    final before = rows[0]['result']['catalog']['effects'] as List;
    final catalog = rows[1]['result']['catalog'] as Map;
    final after = catalog['effects'] as List;
    grants.check(before.length == after.length, 'Effect count changed');
    for (var i = 0; i < before.length; i++) {
      Map keep(Map row) => Map.from(row)
        ..removeWhere(
          (k, v) =>
              row['effectType'] != 32 &&
              (display.contains(k) || k == 'onlineText'),
        );
      grants.check(
        jsonEncode(keep(before[i])) == jsonEncode(keep(after[i])),
        'Unexpected data change',
      );
    }
    return catalog;
  } finally {
    if (child != null && child.kill()) await child.exitCode;
    await tmp.delete(recursive: true);
  }
}

Future<void> main(List<String> args) async {
  final local = args.contains('--local');
  final sourceOnly = args.contains('--source-only');
  final selected = args
      .where((a) => a != '--local' && a != '--source-only')
      .map(int.tryParse)
      .toSet();
  if (selected.contains(null)) {
    stderr.writeln(
      'dart tools/check_effect_texts.dart [--local] [--source-only] [ID ...]',
    );
    exitCode = 64;
    return;
  }
  final client = OfficialClient();
  final reader = EffectTextReader();
  try {
    final file = await grants.source('assets/war_catalog.json').readAsString();
    final raw = local ? file : (await reader.fetch()).raw!;
    final live = await client.fetch();
    final doc = jsonDecode(raw);
    grants.check(
      utf8.encode(raw).length <= EffectTextReader.maxBytes &&
          doc['catalog_revision'] is String &&
          (doc['catalog_revision'] as String).trim().isNotEmpty,
      'Invalid source',
    );
    Map<int, dynamic> ordinary(List rows) => {
      for (final r in rows)
        if (r['effectType'] != 32) r['id'] as int: r,
    };
    muse.index(doc['effects']);
    final source = ordinary(doc['effects']);
    for (final row in source.values) {
      for (final k in display) {
        final s = row[k];
        final title = k == 'name' || k == 'englishName';
        grants.check(
          s is String &&
              s.trim().isNotEmpty &&
              s == s.trim() &&
              s.runes.length <= (title ? 180 : 6000) &&
              !RegExp(
                r'[<>\x00-\x09\x0b-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]',
              ).hasMatch(s) &&
              !(title && s.contains('\n')),
          'Invalid text #${row["id"]} / $k',
        );
      }
    }
    final expected = ordinary(jsonDecode(file)['effects']);
    final remoteIdentity = muse
        .fieldChanges(doc['effects'], live['effects'])
        .where((r) => source.containsKey(r['id']))
        .map((r) => r['id'])
        .toSet();
    final catalog = sourceOnly ? null : await checkInCore(raw, live);
    final actual = ordinary(catalog?['effects'] ?? live['effects']);
    final report = catalog?['effectTexts'] as Map?;
    final missing = actual.keys.where((id) => !source.containsKey(id)).toList()
      ..sort();
    final different =
        actual.keys
            .where(
              (id) =>
                  !sourceOnly &&
                  source.containsKey(id) &&
                  display.any(
                    (k) => actual[id][k] != source[id][k].toString().trim(),
                  ),
            )
            .toList()
          ..sort();
    final unverified = selected
        .where(
          (id) =>
              !source.containsKey(id) ||
              !expected.containsKey(id) ||
              !actual.containsKey(id) ||
              remoteIdentity.contains(id) ||
              display.any(
                (k) =>
                    source[id][k] != expected[id][k] ||
                    (!sourceOnly && source[id][k] != actual[id][k]),
              ),
        )
        .toList();
    print(
      const JsonEncoder.withIndent('  ').convert({
        'source': local ? 'local' : 'main/assets/war_catalog.json',
        'checkedAt': DateTime.now().toUtc().toIso8601String(),
        'revision': doc['catalog_revision'],
        'coreVerified': !sourceOnly,
        'liveOrdinary': actual.length,
        'matched':
            report?['matched'] ??
            actual.keys
                .where(
                  (id) =>
                      source.containsKey(id) && !remoteIdentity.contains(id),
                )
                .length,
        'updatedRows': report?['updatedRows'],
        'identityMismatches': report?['mismatched'] ?? remoteIdentity.length,
        'identityMismatchIds': remoteIdentity.toList()..sort(),
        'missingIds': missing,
        'differentDisplayIds': different,
        'unverifiedRequestedIds': unverified,
        'numericFieldsAndGrantsUnchanged': sourceOnly ? null : true,
        'published': false,
      }),
    );
    if (missing.isNotEmpty ||
        different.isNotEmpty ||
        unverified.isNotEmpty ||
        remoteIdentity.isNotEmpty ||
        (report?['mismatched'] ?? 0) != 0) {
      exitCode = 2;
    }
  } catch (e) {
    stderr.writeln('Text verification failed. $e');
    exitCode = 1;
  } finally {
    client.close();
    reader.close();
  }
}
