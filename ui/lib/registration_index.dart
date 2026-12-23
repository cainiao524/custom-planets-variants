/// Display-only joins. A matching title never creates an ID association.
typedef Registration = Map<String, dynamic>;

List<Registration> buildRegistrationIndex(
  Registration data,
  Registration armory,
  List<Registration> effects,
) {
  final history = data['history']['snapshots'] as List;
  final refs = armory['stratagemReference'];
  final reference = {
    for (final r in [...refs['live'], ...refs['unreleased']])
      if (r['id'] is int) r['id']: r,
  };
  final hidden = {
    for (final r in armory['hiddenStratagems']) r['stratagemTypeId']: r,
  };
  // Private candidate bindings are separate from native links and history.
  final localOptions = <int, List<int>>{
    for (final row in data['localPermitOptions'] as List? ?? const [])
      if (row is List &&
          row.length == 4 &&
          row.every((n) => n is int && n > 0 && n <= 0xffffffff))
        row[0] as int: row.cast<int>(),
  };
  final result = <Registration>[];
  final records = <int, Registration>{};
  final versions = <String, List>{};
  for (final v in history) {
    final permits = {
      for (final r in v['rows'])
        if (r[0] == 11) r[2],
    };
    versions[v['date']] = [
      for (final r in v['rows'])
        if (r[0] == 10 && permits.contains(r[3])) [r[1], r[2], r[3]],
    ];
  }
  if (data['publicLinks'] is List) versions['public'] = data['publicLinks'];
  if (data['gameLinks'] is List) versions['game'] = data['gameLinks'];
  final dates = versions.keys.toList();
  final gameUpdated = data['gameUpdated'] as num? ?? 0;
  final publicUpdated = data['publicUpdated'] as num? ?? 0;
  if (gameUpdated < publicUpdated && dates.contains('public')) {
    dates.remove('public');
    dates.add('public');
  }
  final latest = dates.last;
  for (final entry in data['entries']) {
    final r = Registration.from(entry);
    records[r['itemId']] = r;
    result.add(r);
  }
  for (final v in versions.values) {
    for (final link in v) {
      final item = link[0] as int;
      if (!records.containsKey(item)) {
        final row = <String, dynamic>{
          'itemId': item,
          'stratagemTypeId': null,
          'name': 'Unbound item #$item',
          'zh': '未绑定物品 #$item',
        };
        records[item] = row;
        result.add(row);
      }
    }
  }
  final shred = hidden[null];
  if (shred != null) {
    result.add({
      'name': shred['name'],
      'zh': shred['zh'],
      'stratagemTypeId': null,
      'itemId': null,
    });
  }
  for (final r in result) {
    final item = r['itemId'];
    final type = r['stratagemTypeId'];
    final archived = item == null || type != null ? hidden[type] : null;
    final historical = reference[item];
    final links = <String, List>{
      for (final key in dates)
        key: [
          for (final pair in versions[key]!)
            if (pair[0] == item) pair,
        ],
    };
    final current = links[latest]!;
    final pair = current.length == 1 ? current.single : null;
    final local = localOptions[type];
    final previous = r['mixId'];
    final mix = pair?[1] ?? previous;
    final permit = pair?[2];
    final official = <int>{};
    final old = <int>{...(r['effectIds'] as List? ?? []).cast<int>()};
    for (final e in effects) {
      if (e['effectType'] != 32 || e['catalogMissing'] == true) continue;
      final m = e['stratagemMixId'] ?? e['mixId'];
      if (m != null && (m == mix || m == permit)) official.add(e['id']);
    }
    final native = pair == null ? null : true;
    final aliases = {
      for (final s in [
        r['name'],
        r['zh'],
        r['rawName'],
        historical?['name'],
        historical?['zh'],
        historical?['code'],
        historical?['internalName'],
        archived?['name'],
        archived?['zh'],
        ...?(archived?['names'] as List?),
      ])
        if (s is String && s.isNotEmpty) s,
    };
    r.addAll({
      'links': links,
      if (local != null && local[1] == item && current.isEmpty)
        'localPermit': local,
      'linkSource': latest,
      'licenseMixId': permit,
      'childMixId': pair?[1],
      'trialMixId': previous,
      'registered': native,
      'ambiguous': current.length > 1,
      'archivedBuild': archived?['build'],
      'archivedCard': archived == null || type == null || type == 155
          ? null
          : {46, 79, 109, 125, 156}.contains(type),
      'hidden': archived != null,
      'effectIds': official.toList()..sort(),
      'historicalEffects': old.difference(official).toList()..sort(),
      'names': aliases.toList(),
      'loadoutReference': historical?['loadoutEligible'],
      'referenceBuild': refs['dataBuild'],
      'code': historical?['code'],
      'locIds': [
        ...?(archived?['displayNameLocIds'] as List?),
        ...?(archived?['descriptionLocIds'] as List?),
        if (historical?['nameLocId'] is int) historical['nameLocId'],
      ],
      'entities': archived?['entityHashes'] ?? [],
      'verified': {
        'armory': null,
        'loadout': null,
        'inMission': null,
        'trial': null,
        'multiplayer': null,
      },
    });
  }
  return result;
}

bool registrationMatches(Registration row, String text) {
  final value = text.trim().toLowerCase().replaceFirst(RegExp(r'^[#＃]'), '');
  if (value.isEmpty) return true;
  final number = BigInt.tryParse(value);
  if (number == null) {
    return (row['names'] as List).any(
      (s) => s.toString().toLowerCase().contains(value),
    );
  }
  final fields = [
    row['stratagemTypeId'],
    row['itemId'],
    row['trialMixId'],
    row['extendedId'],
    ...row['effectIds'],
    ...row['historicalEffects'],
    ...row['locIds'],
    ...row['entities'],
    ...?row['aliases'] as List?,
    ...?row['localPermit'] as List?,
    for (final version in (row['links'] as Map).values)
      for (final link in version) ...link,
  ];
  return fields.any(
    (n) => n != null && BigInt.tryParse(n.toString()) == number,
  );
}
