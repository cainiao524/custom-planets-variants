import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core.dart';

part 'terrain_dialog.dart';
part 'terrain_sync.dart';

const _build = 27243501;
// Both builds use the same planet table for terrain JSON files.
const _compatibleBuilds = {_build, 26926980};
const _planetTableSha256 =
    'aaa219597075d517bd483bbbf531f306c9539b0d010cf4dfd4b2166449164809';
// SHA-256 of the verified table's identity fields, sorted by settingsHash.
const _planetIdentitySha256 =
    'e568cd8f71da6dbeb52f03b049e52458dc1f1189ee9cbec01d25fa9b4012ff10';
const _jsonType = XTypeGroup(label: 'JSON', extensions: ['json']);

Future<Object?> _pickJson() async {
  final file = await openFile(acceptedTypeGroups: [_jsonType]);
  if (file == null) return null;
  if (await file.length() > 4 * 1024 * 1024) {
    throw const FormatException('JSON file is too large');
  }
  final contents = await file.readAsString();
  return jsonDecode(contents.replaceFirst('\ufeff', ''));
}

Future<bool> _exportPlan(Map<String, Object> plan) async {
  final file = await getSaveLocation(
    suggestedName: 'cpv-terrain-plan.json',
    acceptedTypeGroups: [_jsonType],
  );
  if (file == null) return false;
  await File(
    file.path,
  ).writeAsString(const JsonEncoder.withIndent('  ').convert(plan));
  return true;
}

bool _isHash(Object? value) => value is int && value > 0 && value <= 0xffffffff;
String _hex(int value) =>
    '0x${value.toRadixString(16).toUpperCase().padLeft(8, '0')}';

class _Terrain {
  const _Terrain(
    this.hash,
    this.name,
    this.internal,
    this.region,
    this.setup,
    this.metadata,
  );
  final Map metadata;
  int? get layout => metadata['planetLayoutId'] as int?;
  int? get biome => metadata['biomeHash'] as int?;
  bool get template => metadata['isTemplate'] == true;

  final int hash;
  final String name;
  final String internal;
  final String region;
  final String setup;

  String get search => '$name $internal $region $setup $hash ${_hex(hash)}';
}

List<_Terrain> _readCatalog(Object input, String identitySha256) {
  if (input is! Map ||
      !_compatibleBuilds.contains(input['build']) ||
      input['planetTableSha256'] != _planetTableSha256 ||
      input['planets'] is! List ||
      (input['planets'] as List).length != 438) {
    throw const FormatException('Invalid 8.0.1 terrain catalog');
  }
  final identity = <int, List<Object>>{};
  final result = <_Terrain>[];
  for (final row in input['planets'] as List) {
    if (row is! Map ||
        !_isHash(row['settingsHash']) ||
        identity.containsKey(row['settingsHash']) ||
        row['internalName'] is! String ||
        row['lowlandRegion'] is! String ||
        row['highlandRegion'] is! String) {
      throw const FormatException('Invalid or duplicate terrain');
    }
    final hash = row['settingsHash'] as int;
    final lowland = row['lowlandRegion'] as String;
    final highland = row['highlandRegion'] as String;
    final internal = row['internalName'] as String;
    final setup = (row['setup'] as String?) ?? '';
    final region = lowland == highland ? lowland : '$lowland / $highland';
    identity[hash] = [hash, internal, lowland, highland, setup];
    result.add(
      _Terrain(
        hash,
        (row['name'] as String?) ?? internal,
        internal,
        region,
        setup,
        row,
      ),
    );
  }
  final keys = identity.keys.toList()..sort();
  final encoded = jsonEncode([for (final hash in keys) identity[hash]]);
  if (sha256.convert(utf8.encode(encoded)).toString() != identitySha256) {
    throw const FormatException('Terrain catalog identity mismatch');
  }
  return result;
}

Map<int, String> terrainTransferLabels(Object catalog, bool english) => {
  for (final row in _readCatalog(catalog, _planetIdentitySha256))
    row.hash: '${_regionLabel(row.region, english)} · ${row.name}',
};

typedef _Snapshot = ({int war, int layout, Map<int, int> planets});

_Snapshot _readSnapshot(Object input) {
  if (input is! Map ||
      input['warId'] is! int ||
      input['layoutVersion'] is! int ||
      input['planetInfos'] is! List) {
    throw const FormatException('Invalid WarInfo snapshot');
  }
  final planets = <int, int>{};
  for (final row in input['planetInfos'] as List) {
    if (row is! Map ||
        row['index'] is! int ||
        (row['index'] as int) < 0 ||
        planets.containsKey(row['index']) ||
        !_isHash(row['settingsHash'])) {
      throw const FormatException('Invalid or duplicate planet');
    }
    planets[row['index'] as int] = row['settingsHash'] as int;
  }
  if (planets.isEmpty) throw const FormatException('No planets in WarInfo');
  return (
    war: input['warId'] as int,
    layout: input['layoutVersion'] as int,
    planets: planets,
  );
}

class TerrainPreviewDialog extends StatefulWidget {
  const TerrainPreviewDialog({
    super.key,
    required this.english,
    required this.planetName,
    this.pickJson = _pickJson,
    this.exportPlan = _exportPlan,
    this.catalogIdentitySha256 = _planetIdentitySha256,
  });

  final bool english;
  final String Function(int) planetName;
  final Future<Object?> Function() pickJson;
  final Future<bool> Function(Map<String, Object>) exportPlan;
  @visibleForTesting
  final String catalogIdentitySha256;

  @override
  State<TerrainPreviewDialog> createState() => _TerrainPreviewDialogState();
}

class _TerrainPreviewDialogState extends State<TerrainPreviewDialog> {
  List<_Terrain> catalog = const [];
  _Snapshot? snapshot;
  int? target;
  _Terrain? source;
  String query = '';
  bool absentOnly = false;
  bool busy = false;
  String? message;

  String t(String zh, String en) => widget.english ? en : zh;

  Future<void> load({required bool terrain}) async {
    setState(() {
      busy = true;
      message = null;
    });
    try {
      final data = await widget.pickJson();
      if (!mounted || data == null) return;
      if (terrain) {
        final decoded = _readCatalog(data, widget.catalogIdentitySha256);
        setState(() {
          catalog = decoded;
          source = null;
        });
      } else {
        final decoded = _readSnapshot(data);
        setState(() {
          snapshot = decoded;
          target = null;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          if (terrain) {
            catalog = const [];
            source = null;
          } else {
            snapshot = null;
            target = null;
            absentOnly = false;
          }
          message = terrain
              ? t(
                  '请选择完整的 8.0.1 地形目录。',
                  'Choose a complete 8.0.1 terrain catalog.',
                )
              : t('请选择有效的 WarInfo 快照。', 'Choose a valid WarInfo snapshot.');
        });
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> export() async {
    final current = snapshot!;
    final original = current.planets[target]!;
    final change = {
      'targetIndex': target!,
      'expectedSettingsHash': original,
      'sourceSettingsHash': source!.hash,
    };
    setState(() {
      busy = true;
      message = null;
    });
    try {
      final saved = await widget.exportPlan({
        'build': _build,
        'warId': current.war,
        'layoutVersion': current.layout,
        'changes': [change],
      });
      if (mounted && saved) {
        setState(() => message = t('已导出离线方案。', 'Offline plan exported.'));
      }
    } catch (_) {
      if (mounted) {
        setState(() => message = t('无法导出方案。', 'Could not export plan.'));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final planets = snapshot?.planets ?? const <int, int>{};
    final present = planets.values.toSet();
    final targetIds = planets.keys.toList()..sort();
    final original = planets[target];
    final result = source?.hash ?? original;
    final words = query.trim().toLowerCase().split(RegExp(r'\s+'));
    final sources = catalog.where((entry) {
      final label = entry.search.toLowerCase();
      return (!absentOnly || !present.contains(entry.hash)) &&
          words.every(label.contains);
    }).toList();
    return AlertDialog(
      title: Text(t('离线地形预览', 'Offline terrain preview')),
      content: SizedBox(
        width: 670,
        height: math.min(568, MediaQuery.sizeOf(context).height * .67),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                OutlinedButton(
                  onPressed: busy ? null : () => load(terrain: true),
                  child: Text(
                    catalog.isEmpty
                        ? t('打开地形目录', 'Open terrain catalog')
                        : t('更换地形目录', 'Replace terrain catalog'),
                  ),
                ),
                OutlinedButton(
                  onPressed: busy ? null : () => load(terrain: false),
                  child: Text(
                    snapshot == null
                        ? t('打开 WarInfo 快照', 'Open WarInfo snapshot')
                        : t('更换 WarInfo 快照', 'Replace WarInfo snapshot'),
                  ),
                ),
              ],
            ),
            SizedBox(
              height: 56,
              child: DropdownButton<int>(
                isExpanded: true,
                hint: Text(t('入口星球', 'Entry planet')),
                value: target,
                items: [
                  for (final index in targetIds)
                    DropdownMenuItem(
                      value: index,
                      child: Text('${widget.planetName(index)} · #$index'),
                    ),
                ],
                onChanged: busy || targetIds.isEmpty
                    ? null
                    : (value) => setState(() => target = value),
              ),
            ),
            TextField(
              enabled: catalog.isNotEmpty && !busy,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                labelText: t('地形来源', 'Terrain source'),
                hintText: t(
                  '搜索地形名称、内部名、地区或哈希',
                  'Search name, internal name, region or hash',
                ),
              ),
              onChanged: (value) => setState(() => query = value),
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: FilterChip(
                selected: absentOnly,
                label: Text(t('仅快照中未出现', 'Absent from snapshot')),
                onSelected: snapshot == null || busy
                    ? null
                    : (value) => setState(() => absentOnly = value),
              ),
            ),
            ListTile(
              dense: true,
              title: Text(t('保留原地形', 'Keep original terrain')),
              selected: source == null,
              onTap: busy ? null : () => setState(() => source = null),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: sources.length,
                itemBuilder: (context, index) {
                  final entry = sources[index];
                  return ListTile(
                    dense: true,
                    title: Text(entry.name),
                    subtitle: Text(
                      '${entry.internal} · ${entry.region} · ${_hex(entry.hash)}',
                    ),
                    selected: source == entry,
                    onTap: busy ? null : () => setState(() => source = entry),
                  );
                },
              ),
            ),
            if (original != null && result != null)
              Text(
                '${_hex(original)} → ${_hex(result)}',
                key: const ValueKey('terrain-hash-preview'),
              ),
            if (source != null)
              Text(
                t(
                  '所选地形 · ${source!.name}（名称和天气也可能变化）',
                  'Terrain source · ${source!.name} (name and weather may also change)',
                ),
              ),
            if (message != null) Text(message!),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t('关闭', 'Close')),
        ),
        FilledButton(
          onPressed:
              !busy && original != null && source != null && result != original
              ? export
              : null,
          child: Text(t('导出离线方案', 'Export offline plan')),
        ),
      ],
    );
  }
}
