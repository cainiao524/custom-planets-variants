import 'dart:convert';

const _fields = {
  'id',
  'effectType',
  'flags',
  'gameplayEffectId32',
  'nameHash',
  'descriptionFluffHash',
  'descriptionGamePlayLongHash',
  'descriptionGamePlayShortHash',
  'valueTypes',
  'values',
};

/// Create a standalone HellForge war-script. Does not alter CPV's allowlist,
/// active plan, network settings, profile or the source definition.
Map<String, dynamic> experimentScript(
  String text, {
  required Set<int> officialIds,
  required Set<int> planets,
  int? target,
}) {
  if (text.length > 16384) throw const FormatException('JSON');
  final dynamic decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    throw const FormatException('JSON');
  }
  if (decoded is! Map<String, dynamic> ||
      decoded.length != _fields.length ||
      !decoded.keys.every(_fields.contains)) {
    throw const FormatException('fields');
  }
  bool uint(dynamic value) => value is int && value >= 0 && value <= 0xffffffff;
  for (final key in _fields.difference({'values', 'valueTypes'})) {
    if (!uint(decoded[key])) throw FormatException(key);
  }
  final id = decoded['id'] as int;
  if (id == 0 ||
      id >= 0x43500000 ||
      (id >= 9001 && id <= 9100) ||
      (id >= 1000000 && id < 2000000) ||
      officialIds.contains(id)) {
    throw const FormatException('id');
  }
  final kinds = decoded['valueTypes'], values = decoded['values'];
  if (kinds is! List ||
      values is! List ||
      kinds.length != values.length ||
      kinds.length > 64 ||
      !kinds.every(uint) ||
      !values.every(
        (v) => v is num && v.isFinite && v >= -0x80000000 && v <= 0xffffffff,
      )) {
    throw const FormatException('values / valueTypes');
  }
  if (target != null && !planets.contains(target)) {
    throw const FormatException('planet');
  }
  return {
    'effects': [decoded],
    if (target != null)
      'status': {
        'planetActiveEffects': [
          {'index': target, 'galacticEffectId': id},
        ],
      },
  };
}
