import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'planet_positions.dart';
import 'catalog_reference.dart';

typedef AtlasRow = Map<String, dynamic>;

const _hazardEnglish = {
  '沙尘暴': 'Sandstorms',
  '浓雾': 'Dense fog',
  '极寒': 'Extreme cold',
  '离子风暴': 'Ion storms',
  '酷热': 'Intense heat',
  '酸雨风暴': 'Acid storms',
  '流星雨': 'Meteor storms',
  '暴雨': 'Rainstorms',
  '火焰龙卷风': 'Fire tornadoes',
  '火山活动': 'Volcanic activity',
  '地震': 'Tremors',
  '暴风雪': 'Blizzards',
};

// Project the map plane and invert the same transform when moving a planet.
// The grid, links, text and picking use the same projected coordinates.
class _Projection {
  const _Projection(this.tilt);
  final bool tilt;
  Offset project(Offset p) =>
      tilt ? Offset(.93 * p.dx, .71 * p.dy) / (1 - .23 * p.dy) : p;
  Offset unproject(Offset p) {
    if (!tilt) return p;
    final y = p.dy / (.71 + .23 * p.dy).clamp(.1, 5);
    return Offset(p.dx * (1 - .23 * y) / .93, y);
  }
}

Future<List<AtlasRow>> fetchAtlas() async {
  try {
    return await _readAtlas(false);
  } catch (_) {
    return _readAtlas(true);
  }
}

List<AtlasRow> decodeAtlas(Object? document, {required bool backup}) {
  final raw = backup && document is Map ? document['planets'] : document;
  if (raw is! List) throw const FormatException('Missing planets');
  final timestamp = document is Map
      ? DateTime.tryParse(document['fetchedAt'].toString())
      : null;
  final entries = <AtlasRow>[];
  for (final row in raw.whereType<AtlasRow>()) {
    final position = row['position'];
    if (row['index'] is! int ||
        row['name'] is! String ||
        position is! Map ||
        position['x'] is! num ||
        position['y'] is! num) {
      continue;
    }
    final stats = row['statistics'];
    entries.add({
      ...row,
      'players': row['players'] ?? (stats is Map ? stats['playerCount'] : null),
      'snapshot': timestamp?.toLocal().toString().split('.').first,
      'source': backup ? 'HD2-Galatic_war-Map' : 'Helldivers 2 API',
    });
  }
  if (entries.isEmpty) throw const FormatException('Empty map');
  return entries;
}

Future<List<AtlasRow>> _readAtlas(bool backup) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
  try {
    return await (() async {
      final request = await client.getUrl(
        backup
            ? Uri.https(
                'jerry114514.github.io',
                '/HD2-Galatic_war-Map/data.json',
              )
            : Uri.https('api.helldivers2.dev', '/api/v1/planets'),
      );
      if (!backup) {
        request.headers.set('X-Super-Client', 'custom-planets-variants');
        request.headers.set(
          'X-Super-Contact',
          'https://github.com/cainiao524/custom-planets-variants',
        );
      }
      final response = await request.close();
      if (response.statusCode != 200) {
        throw const HttpException('Map unavailable');
      }
      final bytes = <int>[];
      await for (final chunk in response) {
        if (bytes.length + chunk.length > 8388608) {
          throw const FormatException('Map too large');
        }
        bytes.addAll(chunk);
      }
      return decodeAtlas(jsonDecode(utf8.decode(bytes)), backup: backup);
    })().timeout(Duration(seconds: backup ? 9 : 5));
  } finally {
    client.close(force: true);
  }
}

/// Retain the view while a planet is edited or its reward scope is open.
/// A marker drag is a draft, never a write to the star map.
class AtlasSession {
  Matrix4? transform;
  String query = '';
  int? planet;
  int filter = 0;
  String? faction, biome, hazard;
  bool tilt = false, routes = true, leftPanel = false;
  final selection = <int>{};
}

class PlanetAtlas extends StatefulWidget {
  const PlanetAtlas({
    super.key,
    required this.catalog,
    required this.targets,
    required this.english,
    required this.name,
    this.fetch = fetchAtlas,
    this.effectNames = const {},
    this.atlas = const {},
    this.session,
  });
  final ValueNotifier<List<AtlasRow>> catalog;
  final List<AtlasRow> targets;
  final AtlasRow atlas;
  final AtlasSession? session;
  final Map<int, String> effectNames;
  final bool english;
  final Future<List<AtlasRow>> Function()? fetch;
  final String Function(AtlasRow) name;
  @override
  State<PlanetAtlas> createState() => _PlanetAtlasState();
}

class _PlanetAtlasState extends State<PlanetAtlas> {
  final camera = TransformationController();
  final search = TextEditingController();
  final online = <int, AtlasRow>{};
  final positions = <int, Offset>{...planetPositions};
  final sectors = <int, String>{...planetSectors};
  List<(int, int)> links = supplyRoutes;
  String? refreshed;
  bool loading = false;
  bool moving = false;
  bool tilt = false, leftPanel = false;
  double panelWidth = 320, panelHeight = 288;
  String? biome, hazard;
  int? copySource;
  (int, DateTime)? lastTap;
  final hover = ValueNotifier<int?>(null);
  final multi = <int>{};
  final moved = <int, Offset>{};
  Iterable<String> hazards(int id) =>
      (widget.atlas['weather']?['$id'] as List? ?? []).whereType<String>();
  String hazardName(String key) =>
      widget.english ? _hazardEnglish[key] ?? key : key;
  String weather(int id) => hazards(id).map(hazardName).join(' · ');
  List regions(int id, AtlasRow? plan) =>
      plan?['atlas']?['regions'] ??
      widget.atlas['worlds']?['$id']?['regions'] ??
      [];
  String regionNames(int id, AtlasRow? plan) => regions(id, plan)
      .map(
        (r) => (widget.atlas['regions']?['${r['settingsHash']}'] as List? ?? [])
            .join(' '),
      )
      .join(' ');
  void mark(int id) {
    if (!multi.remove(id)) multi.add(id);
  }

  @override
  void initState() {
    super.initState();
    final view = widget.session;
    if (view != null) {
      selected = view.planet;
      tilt = view.tilt;
      routes = view.routes;
      leftPanel = view.leftPanel;
      filter = view.filter;
      faction = view.faction;
      biome = view.biome;
      hazard = view.hazard;
      multi.addAll(view.selection);
      search.text = view.query;
      if (view.transform != null) camera.value = view.transform!.clone();
    }
    if (widget.fetch != null) refresh();
  }

  Future<void> refresh() async {
    loading = true;
    try {
      final data = await widget.fetch!();
      if (!mounted) return;
      final fresh = <int, AtlasRow>{};
      final coords = <int, Offset>{};
      final areas = <int, String>{};
      final edges = <(int, int)>{};
      for (final row in data) {
        final id = row['index'], p = row['position'], title = row['name'];
        if (id is! int ||
            id < 0 ||
            id > 10000 ||
            p is! Map ||
            title is! String ||
            title.trim().isEmpty ||
            p['x'] is! num ||
            p['y'] is! num) {
          continue;
        }
        final pos = Offset(p['x'].toDouble(), p['y'].toDouble());
        if (!pos.isFinite || pos.dx.abs() > 2 || pos.dy.abs() > 2) continue;
        fresh[id] = {
          'id': id,
          'name': title,
          'native': title,
          for (final key in [
            'source',
            'snapshot',
            'players',
            'currentOwner',
            'health',
            'maxHealth',
            'activeEffects',
          ])
            key: row[key],
        };
        if (pos != Offset.zero || id == 0) coords[id] = pos;
        if (row['sector'] is String) areas[id] = row['sector'];
        if (row['waypoints'] is List) {
          for (final other in (row['waypoints'] as List).whereType<int>()) {
            if (other != id) {
              edges.add((math.min(id, other), math.max(id, other)));
            }
          }
        }
      }
      if (coords.isEmpty) return;
      online.addAll(fresh);
      positions.removeWhere((id, _) => fresh.containsKey(id));
      positions.addAll(coords);
      sectors.addAll(areas);
      if (data.every((r) => r['waypoints'] is List) &&
          fresh.length >= planetPositions.length) {
        links = edges.toList();
      }
      final now = DateTime.now();
      refreshed =
          '${now.hour.toString().padLeft(2, "0")}:${now.minute.toString().padLeft(2, "0")}';
    } catch (_) {
      // Keep the bundled coordinates and localized catalog usable offline.
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  String ownerName(String value) => switch (value) {
    'Humans' => t('超级地球', 'Super Earth'),
    'Automaton' || 'Automatons' => t('机器人', 'Automatons'),
    'Terminids' => t('终结族', 'Terminids'),
    'Illuminate' => t('光能者', 'Illuminate'),
    _ => value,
  };
  String? faction;
  int? selected;
  int filter = 0;
  bool routes = true;
  String t(String zh, String en) => widget.english ? en : zh;
  @override
  void dispose() {
    final view = widget.session;
    if (view != null) {
      view.transform = camera.value.clone();
      view.query = search.text;
      view.planet = selected;
      view.tilt = tilt;
      view.routes = routes;
      view.leftPanel = leftPanel;
      view.filter = filter;
      view.faction = faction;
      view.biome = biome;
      view.hazard = hazard;
      view.selection
        ..clear()
        ..addAll(multi);
    }
    camera.dispose();
    hover.dispose();
    search.dispose();
    super.dispose();
  }

  Offset? position(AtlasRow? plan, int id) {
    if (moved.containsKey(id)) return moved[id];
    final p = (plan?['atlas']?['x'] != null)
        ? (plan?['atlas'])
        : (plan?['position'] ?? widget.atlas['worlds']?['$id']?['position']);
    if (p is Map && p['x'] is num && p['y'] is num) {
      final point = Offset(p['x'].toDouble(), p['y'].toDouble());
      if (point.isFinite && point.dx.abs() <= 2 && point.dy.abs() <= 2) {
        return point;
      }
    }
    return positions[id];
  }

  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: const EdgeInsets.all(18),
    clipBehavior: Clip.antiAlias,
    child: SizedBox(
      width: 1120,
      height: 760,
      child: ValueListenableBuilder<List<AtlasRow>>(
        valueListenable: widget.catalog,
        builder: (context, rows, _) {
          final plans = {for (final p in widget.targets) p['planet'] as int: p};
          final all = {...online, for (final p in rows) p['id'] as int: p};
          for (final id in plans.keys) {
            final settings = plans[id]?['atlas'];
            if (settings is Map &&
                (settings['new'] == true || settings['dormant'] == true)) {
              plans[id] = {...plans[id]!, 'dormant': true};
            }
          }
          final graph = [...links];
          for (final e in plans.entries) {
            final to = e.value['atlas']?['waypoints'];
            if (to is List) {
              graph.removeWhere((link) => link.$1 == e.key || link.$2 == e.key);
              for (final id in to.cast<int>()) {
                graph.add((e.key, id));
              }
            }
          }
          for (final id in plans.keys) {
            all.putIfAbsent(id, () => {'id': id});
          }
          final query = search.text.trim().toLowerCase().replaceFirst(
            RegExp(r'^#'),
            '',
          );
          final sameNames = <String, List<int>>{};
          for (final entry in online.entries) {
            final key = (entry.value['native'] as String).trim().toUpperCase();
            if (positions.containsKey(entry.key)) {
              (sameNames[key] ??= []).add(entry.key);
            }
          }
          final matches = all.keys.where((id) {
            final row = all[id]!;
            if (biome != null && biomeByPlanet[id] != biome) return false;
            if (hazard != null && !hazards(id).contains(hazard)) return false;
            if (faction != null && online[id]?['currentOwner'] != faction) {
              return false;
            }
            if (filter == 1 && !plans.containsKey(id) ||
                filter == 2 &&
                    plans[id]?['atlas']?['dormant'] != true &&
                    plans[id]?['atlas']?['new'] != true ||
                filter == 3 &&
                    !regionNames(id, plans[id]).contains('Metropolis') ||
                filter == 4 &&
                    !regionNames(id, plans[id]).contains('factory') ||
                filter == 5 && weather(id).isNotEmpty) {
              return false;
            }
            return [
              id,
              row['name'],
              row['native'],
              row['englishName'],
              row['aliases'],
              sectors[id],
              weather(id),
              ...hazards(id),
              regionNames(id, plans[id]),
              if (regions(id, plans[id]).isNotEmpty) '城市 分区',
              if (regionNames(id, plans[id]).contains('factory')) '工厂 工廠',
              plans[id]?['atlas']?['name'],
              if (biomeByPlanet[id] case final key?) ...[
                key,
                biomeName(key, true),
                biomeName(key, false),
              ],
            ].whereType<Object>().join(' ').toLowerCase().contains(query);
          }).toList();
          final visible = matches.toSet();
          final filtering =
              query.isNotEmpty ||
              faction != null ||
              filter != 0 ||
              biome != null ||
              hazard != null;
          final points = <int, Offset>{};
          for (final id in all.keys) {
            final pos = position(plans[id], id);
            if (pos != null) points[id] = pos;
          }
          final chosen = matches.contains(selected)
              ? selected
              : matches.length == 1
              ? matches.first
              : null;
          final colors = Theme.of(context).colorScheme;
          String name(int id) =>
              plans[id]?['atlas']?['name'] as String? ??
              (all[id]!['name'] == null && plans[id]?['atlas']?['new'] == true
                  ? t('休眠星 #$id', 'Dormant #$id')
                  : widget.name(all[id]!));
          void pick(int id) {
            final source = copySource;
            if (source != null) {
              if (id != source) {
                Navigator.pop(context, {'copyFrom': source, 'copyTo': id});
              }
              return;
            }
            setState(() {
              selected = id;
              if (HardwareKeyboard.instance.isControlPressed) mark(id);
            });
          }

          void edit(int id, {int tab = 0}) => Navigator.pop(context, {
            'planet': id,
            'tab': tab,
            'move': moved[id],
          });
          void reset() {
            camera.value = Matrix4.identity();
            hover.value = null;
          }

          void clearFilters() {
            reset();
            faction = biome = hazard = null;
            filter = 0;
            search.clear();
          }

          String? owner(int id) {
            final reported = online[id]?['currentOwner'];
            if (reported is String && reported.isNotEmpty) return reported;
            return switch (all[id]?['owner']) {
              1 => 'Humans',
              2 => 'Terminids',
              3 => 'Automaton',
              4 => 'Illuminate',
              _ => null,
            };
          }

          String? sectorControl(int id) {
            final sector = sectors[id];
            if (sector == null) return null;
            final known = all.keys
                .where((n) => sectors[n] == sector)
                .map(owner)
                .whereType<String>()
                .toList();
            if (known.isEmpty) return null;
            final liberated = known.where((s) => s == 'Humans').length;
            final percent = (100 * liberated / known.length).toStringAsFixed(1);
            return t(
              '星区解放度 · $percent%（已知星球 $liberated/${known.length}）',
              'Sector control · $percent% ($liberated/${known.length} reported)',
            );
          }

          Future<void> details(int id) async {
            final pos = position(plans[id], id);
            final status = online[id];
            final active = status?['activeEffects'];
            final publicEffects = active is List
                ? active.whereType<int>().toSet()
                : null;
            final nearby =
                <int>{
                  if (plans[id]?['dormant'] != true)
                    for (final (a, b) in links)
                      if (a == id || b == id) a == id ? b : a,
                }..removeWhere(
                  (n) => !all.containsKey(n) || plans[n]?['dormant'] == true,
                );
            final neighbor = await showDialog<int>(
              context: context,
              builder: (ctx) => AlertDialog(
                scrollable: true,
                title: Text(name(id)),
                content: SizedBox(
                  width: 420,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '#$id · ${sectors[id] ?? t("星区未知", "Unknown sector")}',
                      ),
                      const SizedBox(height: 12),
                      if (biomeByPlanet[id] case final biome?)
                        Text(
                          '${t("生态", "Biome")} · ${biomeName(biome, widget.english)}',
                        ),
                      if (sectorControl(id) case final liberation?)
                        Text(liberation),
                      Text(
                        weather(id).isEmpty
                            ? t('无特殊天气', 'No weather hazards')
                            : weather(id),
                      ),
                      for (final r in regions(
                        id,
                        plans[id],
                      ).whereType<Map>()) ...[
                        const SizedBox(height: 6),
                        Text(
                          [
                            r['label'] ??
                                widget
                                    .atlas['regions']?['${r['settingsHash']}']?[widget
                                        .english
                                    ? 1
                                    : 0] ??
                                '#${r["settingsHash"]}',
                            if (r['isAvailable'] is bool)
                              r['isAvailable']
                                  ? t('开放', 'Open')
                                  : t('关闭', 'Closed'),
                            if (r['maxHealth'] is num)
                              '${t("耐久上限", "Max HP")} ${r["maxHealth"]}',
                          ].join(' · '),
                        ),
                      ],
                      Text(
                        pos == null
                            ? t('坐标待确认', 'Position unconfirmed')
                            : 'X  ${pos.dx.toStringAsFixed(4)}    Y  ${pos.dy.toStringAsFixed(4)}',
                      ),
                      if (biomeByPlanet.containsKey(id))
                        TextButton.icon(
                          icon: const Icon(Icons.landscape_outlined),
                          label: Text(t('查看同生态星球', 'Find similar planets')),
                          onPressed: () => Navigator.pop(ctx, -1),
                        ),
                      if (plans.containsKey(id))
                        Text(
                          plans[id]?['enabled'] == true
                              ? t('方案已启用', 'Plan enabled')
                              : t('方案已暂停', 'Plan paused'),
                        ),
                      if (status != null) ...[
                        const Divider(height: 28),
                        Text(
                          t('公开战况', 'Public war status'),
                          style: Theme.of(ctx).textTheme.titleMedium,
                        ),
                        if (status['source'] case final String source)
                          Text(
                            [
                              source,
                              if (status['snapshot'] != null)
                                status['snapshot'],
                            ].join(' · '),
                            style: Theme.of(ctx).textTheme.bodySmall,
                          ),
                        const SizedBox(height: 8),
                        if (status['currentOwner'] case final String owner)
                          Text('${t("控制方", "Owner")} · ${ownerName(owner)}'),
                        if (status['players'] case final int players)
                          Text('${t("玩家人数", "Players")} · $players'),
                        if (status['health'] is num &&
                            status['maxHealth'] is num &&
                            status['maxHealth'] > 0)
                          Text(
                            '${t("星球耐久", "Planet HP")} · ${status["health"]} / ${status["maxHealth"]}',
                          ),
                        if (publicEffects != null) ...[
                          const SizedBox(height: 8),
                          Text(t('公开效果', 'Reported effects')),
                          if (publicEffects.isEmpty)
                            Text(t('暂无记录', 'None reported')),
                          Wrap(
                            spacing: 6,
                            children: [
                              for (final effect in publicEffects)
                                Chip(
                                  label: Text(
                                    widget.effectNames[effect] ?? '#$effect',
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ],
                      const Divider(height: 28),
                      Text(
                        t('补给线相邻星球', 'Connected planets'),
                        style: Theme.of(ctx).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      if (nearby.isEmpty)
                        Text(t('当前资料没有记录相邻星球。', 'No connections recorded.')),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          for (final n in nearby)
                            ActionChip(
                              label: Text(name(n)),
                              onPressed: () => Navigator.pop(ctx, n),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text(t('关闭', 'Close')),
                  ),
                ],
              ),
            );
            if (!mounted || neighbor == null) return;
            setState(() {
              clearFilters();
              if (neighbor == -1) {
                search.text = biomeName(biomeByPlanet[id]!, widget.english);
                selected = id;
              } else {
                search.clear();
                selected = neighbor;
              }
            });
          }

          final factions =
              online.values
                  .map((row) => row['currentOwner'])
                  .whereType<String>()
                  .toSet()
                  .toList()
                ..sort();
          final biomesHere =
              all.keys
                  .map((id) => biomeByPlanet[id])
                  .whereType<String>()
                  .toSet()
                  .toList()
                ..sort(
                  (a, b) => biomeName(
                    a,
                    widget.english,
                  ).compareTo(biomeName(b, widget.english)),
                );
          final weatherHere = all.keys.expand(hazards).toSet().toList()
            ..sort((a, b) => hazardName(a).compareTo(hazardName(b)));
          Widget dropdown(
            String key,
            String title,
            String? current,
            List<String> values,
            String Function(String) label,
            ValueChanged<String?> change,
          ) => Expanded(
            child: PopupMenuButton<String>(
              key: ValueKey('atlas-$key'),
              tooltip: title,
              onSelected: (v) {
                reset();
                setState(() {
                  selected = null;
                  change(v.isEmpty ? null : v);
                });
              },
              itemBuilder: (_) => [
                CheckedPopupMenuItem(
                  value: '',
                  checked: current == null,
                  child: Text(title),
                ),
                for (final v in values)
                  CheckedPopupMenuItem(
                    value: v,
                    checked: current == v,
                    child: Text(label(v)),
                  ),
              ],
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: current == null
                      ? colors.surfaceContainer
                      : colors.secondaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 8,
                    horizontal: 10,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          current == null ? title : label(current),
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                      ),
                      const Icon(Icons.arrow_drop_down, size: 18),
                    ],
                  ),
                ),
              ),
            ),
          );
          final list = CustomScrollView(
            key: const ValueKey('atlas-list'),
            slivers: [
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: search,
                      onChanged: (_) {
                        reset();
                        setState(() => selected = null);
                      },
                      decoration: InputDecoration(
                        hintText: t(
                          '星球、星区、地貌、天气、城市',
                          'Planet, sector, biome, hazard, city',
                        ),
                        prefixIcon: const Icon(Icons.search),
                        isDense: true,
                        suffixIcon: search.text.isEmpty
                            ? null
                            : IconButton(
                                icon: const Icon(Icons.clear),
                                onPressed: () {
                                  search.clear();
                                  reset();
                                  setState(() => selected = null);
                                },
                              ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        dropdown(
                          'biome',
                          t('全部地貌', 'All biomes'),
                          biome,
                          biomesHere,
                          (k) => biomeName(k, widget.english),
                          (v) => biome = v,
                        ),
                        const SizedBox(width: 6),
                        dropdown(
                          'hazard',
                          t('全部天气', 'All hazards'),
                          hazard,
                          weatherHere,
                          hazardName,
                          (v) {
                            hazard = v;
                            if (v != null && filter == 5) filter = 0;
                          },
                        ),
                        if (filtering)
                          IconButton(
                            tooltip: t('重置筛选', 'Clear filters'),
                            onPressed: () => setState(clearFilters),
                            icon: const Icon(
                              Icons.filter_alt_off_outlined,
                              size: 19,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 4,
                      children: [
                        if (factions.isNotEmpty)
                          PopupMenuButton<String>(
                            tooltip: t('按控制方筛选', 'Filter by owner'),
                            icon: Icon(
                              faction == null
                                  ? Icons.filter_alt_outlined
                                  : Icons.filter_alt,
                            ),
                            onSelected: (value) {
                              reset();
                              setState(() {
                                faction = value.isEmpty ? null : value;
                                selected = null;
                              });
                            },
                            itemBuilder: (_) => [
                              PopupMenuItem(
                                value: '',
                                child: Text(t('全部阵营', 'All factions')),
                              ),
                              for (final value in factions)
                                CheckedPopupMenuItem(
                                  value: value,
                                  checked: faction == value,
                                  child: Text(ownerName(value)),
                                ),
                            ],
                          ),
                        if (faction != null)
                          InputChip(
                            label: Text(ownerName(faction!)),
                            onDeleted: () => setState(() => faction = null),
                          ),
                        for (final i in [0, 1, 2, 3, 4, 5])
                          ChoiceChip(
                            showCheckmark: false,
                            label: Text(
                              [
                                t('全部', 'All'),
                                t('有方案', 'Planned'),
                                t('休眠星', 'Dormant'),
                                t('有城市', 'Cities'),
                                t('有工厂', 'Factories'),
                                t('无天气', 'No hazards'),
                              ][i],
                            ),
                            selected: filter == i,
                            onSelected: (_) {
                              reset();
                              setState(() {
                                filter = i;
                                if (i == 5) hazard = null;
                              });
                            },
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                  ],
                ),
              ),
              if (matches.isEmpty)
                SliverToBoxAdapter(
                  child: Center(
                    child: Text(
                      filter == 2
                          ? t('没有匹配的休眠星方案', 'No matching dormant plans')
                          : t('没有匹配的星球', 'No matches'),
                    ),
                  ),
                )
              else
                SliverList.builder(
                  key: ValueKey((query, filter, biome, hazard, faction)),
                  itemCount: matches.length,
                  itemBuilder: (context, i) {
                    final id = matches[i];
                    return ListTile(
                      dense: true,
                      leading: Checkbox(
                        value: multi.contains(id),
                        onChanged: (_) => setState(() => mark(id)),
                      ),
                      selected: chosen == id || multi.contains(id),
                      selectedTileColor: colors.secondaryContainer,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      title: Text(
                        name(id),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '#$id${!points.containsKey(id)
                            ? t(' · 坐标待确认', ' · Unlocated')
                            : plans[id]?['dormant'] == true
                            ? t(' · 休眠星', ' · Dormant')
                            : plans.containsKey(id)
                            ? t(' · 已有方案', ' · Planned')
                            : ''}',
                      ),
                      onTap: () {
                        reset();
                        pick(id);
                      },
                      trailing: copySource != null
                          ? const Icon(Icons.content_copy, size: 18)
                          : IconButton(
                              tooltip: t('编辑方案', 'Edit plan'),
                              icon: const Icon(Icons.edit_outlined, size: 18),
                              onPressed: () => edit(id),
                            ),
                    );
                  },
                ),
            ],
          );
          final map = ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: ColoredBox(
              color: const Color(0xff101f30),
              child: LayoutBuilder(
                builder: (context, c) {
                  final size = c.biggest;
                  final center = size.center(Offset.zero);
                  final extent = points.values.fold<double>(
                    1,
                    (r, p) => math.max(r, math.max(p.dx.abs(), p.dy.abs())),
                  );
                  final radius = math.max(1.0, size.shortestSide / 2 - 20);
                  final projection = _Projection(tilt);
                  final mapped = {
                    for (final e in points.entries)
                      e.key:
                          center +
                          projection.project(
                                Offset(e.value.dx, -e.value.dy) / extent,
                              ) *
                              radius,
                  };
                  int? closest(Offset point) {
                    int? id;
                    var limit = 14 / camera.value.getMaxScaleOnAxis();
                    for (final entry in mapped.entries) {
                      if (!visible.contains(entry.key)) continue;
                      final d = (entry.value - point).distance;
                      if (d < limit) {
                        id = entry.key;
                        limit = d;
                      }
                    }
                    return id;
                  }

                  void moveTo(int id, Offset point) {
                    final p =
                        projection.unproject((point - center) / radius) *
                        extent;
                    setState(
                      () => moved[id] = Offset(
                        p.dx.clamp(-1, 1).toDouble(),
                        (-p.dy).clamp(-1, 1).toDouble(),
                      ),
                    );
                  }

                  void focus(int id) {
                    final point = mapped[id]!;
                    const zoom = 3.5;
                    final delta = center - point * zoom;
                    camera.value = Matrix4.diagonal3Values(zoom, zoom, 1)
                      ..setTranslationRaw(
                        delta.dx.clamp(size.width * (1 - zoom), 0).toDouble(),
                        delta.dy.clamp(size.height * (1 - zoom), 0).toDouble(),
                        0,
                      );
                  }

                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      InteractiveViewer(
                        transformationController: camera,
                        panEnabled: !moving,
                        maxScale: 8,
                        child: MouseRegion(
                          onHover: (event) =>
                              hover.value = closest(event.localPosition),
                          onExit: (_) => hover.value = null,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onPanUpdate: !moving || chosen == null
                                ? null
                                : (event) =>
                                      moveTo(chosen, event.localPosition),
                            onTapUp: (event) {
                              if (moving && chosen != null) {
                                moveTo(chosen, event.localPosition);
                                return;
                              }
                              final id = closest(event.localPosition);
                              if (id == null) {
                                lastTap = null;
                                return;
                              }
                              final now = DateTime.now();
                              if (lastTap?.$1 == id &&
                                  now.difference(lastTap!.$2).inMilliseconds <
                                      350 &&
                                  !HardwareKeyboard.instance.isControlPressed &&
                                  copySource == null) {
                                focus(id);
                                lastTap = null;
                              } else {
                                lastTap = (id, now);
                              }
                              pick(id);
                            },
                            child: CustomPaint(
                              key: const ValueKey("atlas-surface"),
                              painter: _Stars(
                                mapped,
                                plans,
                                chosen,
                                radius,
                                routes,
                                graph,
                                multi,
                                filtering ? visible : null,
                                projection,
                              ),
                            ),
                          ),
                        ),
                      ),
                      IgnorePointer(
                        child: CustomPaint(
                          painter: _Names(
                            camera,
                            {
                              for (final e in mapped.entries)
                                if (visible.contains(e.key)) e.key: e.value,
                            },
                            {for (final id in mapped.keys) id: name(id)},
                            plans.keys.toSet(),
                            chosen,
                          ),
                        ),
                      ),
                      Positioned(
                        right: 8,
                        top: 104,
                        child: IconButton.filledTonal(
                          key: const ValueKey('atlas-tilt'),
                          tooltip: tilt
                              ? t('切换到 2D 平面', 'Show 2D map')
                              : t('切换到 2.5D 倾角', 'Show 2.5D map'),
                          icon: Icon(
                            tilt ? Icons.map_outlined : Icons.layers_outlined,
                          ),
                          onPressed: () => setState(() {
                            tilt = !tilt;
                            reset();
                          }),
                        ),
                      ),
                      Positioned(
                        right: 8,
                        top: 56,
                        child: IconButton.filledTonal(
                          tooltip: routes
                              ? t('隐藏补给线', 'Hide supply lines')
                              : t('显示补给线', 'Show supply lines'),
                          icon: Icon(
                            routes ? Icons.route : Icons.route_outlined,
                          ),
                          onPressed: () => setState(() => routes = !routes),
                        ),
                      ),
                      Positioned(
                        right: 8,
                        top: 8,
                        child: IconButton.filledTonal(
                          tooltip: t('重置视图', 'Reset view'),
                          icon: const Icon(Icons.center_focus_strong),
                          onPressed: reset,
                        ),
                      ),
                      Positioned(
                        left: 12,
                        top: 12,
                        right: 56,
                        child: IgnorePointer(
                          child: Text(
                            copySource != null
                                ? t(
                                    '复制自 #$copySource · 请选择目标星球',
                                    'Copy from #$copySource · Pick a destination',
                                  )
                                : filtering
                                ? t(
                                    '匹配 ${matches.length} / ${all.length} · 双击聚焦',
                                    '${matches.length} / ${all.length} matches · Double-click to focus',
                                  )
                                : loading
                                ? t('正在更新星图…', 'Refreshing…')
                                : refreshed == null
                                ? t(
                                    '离线星图 · 双击聚焦，滚轮缩放，拖动平移',
                                    'Offline map · Double-click to focus, scroll to zoom, drag to pan',
                                  )
                                : t(
                                    online.values.first['snapshot'] != null
                                        ? '备用快照 · ${online.values.first['snapshot']}'
                                        : '$refreshed 已更新 · 滚轮缩放，拖动平移',
                                    online.values.first['snapshot'] != null
                                        ? 'Snapshot · ${online.values.first['snapshot']}'
                                        : 'Updated $refreshed · Scroll to zoom, drag to pan',
                                  ),
                            style: const TextStyle(
                              color: Color(0xffc2d6e8),
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: 12,
                        right: 54,
                        bottom: 34,
                        child: IgnorePointer(
                          child: ValueListenableBuilder<int?>(
                            valueListenable: hover,
                            builder: (context, id, _) {
                              if (id == null ||
                                  !visible.contains(id) ||
                                  moving ||
                                  size.height < 180) {
                                return const SizedBox.shrink();
                              }
                              return Align(
                                alignment: Alignment.bottomLeft,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: const Color(0xee1a384c),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.all(10),
                                    child: Text(
                                      [
                                        '#$id  ${name(id)}',
                                        ?sectors[id],
                                        if (biomeByPlanet[id] case final b?)
                                          biomeName(b, widget.english),
                                        if (weather(id).isNotEmpty) weather(id),
                                        if (owner(id) case final o?)
                                          ownerName(o),
                                        ?sectorControl(id),
                                      ].join(' · '),
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      Positioned(
                        left: 12,
                        bottom: 8,
                        child: IgnorePointer(
                          child: Row(
                            children: [
                              for (final item in [
                                (0xffbed3eb, t('普通', 'Planet')),
                                (0xff62e5b1, t('有方案', 'Planned')),
                                (0xffffb967, t('休眠星', 'Dormant')),
                              ]) ...[
                                Icon(
                                  Icons.circle,
                                  size: 8,
                                  color: Color(item.$1),
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  item.$2,
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 12,
                                  ),
                                ),
                                const SizedBox(width: 12),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          );
          return Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        t('星图', 'Map'),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    IconButton(
                      tooltip: t('新建星球', 'New planet'),
                      onPressed: () => Navigator.pop(context, -2),
                      icon: const Icon(Icons.add_circle_outline),
                    ),
                    IconButton(
                      tooltip: t('生态资料库', 'Biome library'),
                      icon: const Icon(Icons.landscape_outlined),
                      onPressed: () async {
                        final key = await showDialog<String>(
                          context: context,
                          builder: (_) => _BiomeLibrary(
                            english: widget.english,
                            sameNames: sameNames,
                          ),
                        );
                        if (!mounted || key == null) return;
                        setState(() {
                          clearFilters();
                          selected = null;
                          search.text = biomeName(key, widget.english);
                        });
                      },
                    ),
                    TextButton.icon(
                      onPressed: () => Navigator.pop(context, -1),
                      icon: const Icon(Icons.add_location_alt_outlined),
                      label: Text(t('添加休眠星', 'Add dormant planet')),
                    ),
                    const CloseButton(),
                  ],
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, c) {
                      final narrow = c.maxWidth < 640;
                      final w = panelWidth
                          .clamp(276.0, math.max(276.0, c.maxWidth * .55))
                          .toDouble();
                      final h = panelHeight
                          .clamp(c.maxHeight * .33, c.maxHeight * .63)
                          .toDouble();
                      final panel = SizedBox(
                        width: narrow ? null : w,
                        height: narrow ? h : null,
                        child: list,
                      );
                      final splitter = MouseRegion(
                        cursor: narrow
                            ? SystemMouseCursors.resizeUpDown
                            : SystemMouseCursors.resizeLeftRight,
                        child: GestureDetector(
                          key: const ValueKey('atlas-resize'),
                          behavior: HitTestBehavior.opaque,
                          onHorizontalDragUpdate: narrow
                              ? null
                              : (e) => setState(() {
                                  panelWidth =
                                      (w + e.delta.dx * (leftPanel ? 1 : -1))
                                          .clamp(276, c.maxWidth * .55)
                                          .toDouble();
                                  reset();
                                }),
                          onVerticalDragUpdate: !narrow
                              ? null
                              : (e) => setState(() {
                                  panelHeight = (h - e.delta.dy)
                                      .clamp(
                                        c.maxHeight * .33,
                                        c.maxHeight * .63,
                                      )
                                      .toDouble();
                                  reset();
                                }),
                          onDoubleTap: narrow
                              ? null
                              : () => setState(() => leftPanel = !leftPanel),
                          child: Tooltip(
                            message: narrow
                                ? t('拖动调整高度', 'Drag to resize')
                                : t(
                                    '拖动调整宽度，双击交换左右',
                                    'Drag to resize, double-click to switch sides',
                                  ),
                            child: SizedBox(
                              width: narrow ? null : 16,
                              height: narrow ? 16 : null,
                              child: Center(
                                child: Container(
                                  width: narrow ? 42 : 4,
                                  height: narrow ? 4 : 42,
                                  decoration: BoxDecoration(
                                    color: colors.outlineVariant,
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                      return Flex(
                        direction: narrow ? Axis.vertical : Axis.horizontal,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (leftPanel && !narrow)
                            panel
                          else
                            Expanded(child: map),
                          splitter,
                          if (leftPanel && !narrow)
                            Expanded(child: map)
                          else
                            panel,
                        ],
                      );
                    },
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        chosen == null
                            ? t('选择星球查看方案', 'Select a planet')
                            : '${name(chosen)}  ·  #$chosen${sectors[chosen] == null ? '' : '  ·  ${sectors[chosen]}'}${biomeByPlanet[chosen] == null ? '' : '  ·  ${biomeName(biomeByPlanet[chosen]!, widget.english)}'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (multi.isNotEmpty) ...[
                      TextButton(
                        onPressed: () => setState(multi.clear),
                        child: Text(t('取消多选', 'Clear')),
                      ),
                      FilledButton.tonal(
                        onPressed: () =>
                            Navigator.pop(context, {'batch': multi.toList()}),
                        child: Text('${t("批量编辑", "Batch")} ${multi.length}'),
                      ),
                    ] else ...[
                      if (widget.session != null)
                        IconButton(
                          key: const ValueKey('atlas-rewards'),
                          tooltip: t('星球奖励战备', 'Planet rewards'),
                          icon: const Icon(Icons.card_giftcard_outlined),
                          onPressed: chosen == null
                              ? null
                              : () =>
                                    Navigator.pop(context, {'rewards': chosen}),
                        ),
                      IconButton(
                        key: const ValueKey('atlas-copy'),
                        isSelected: copySource != null,
                        tooltip: copySource != null
                            ? t('取消复制', 'Cancel copy')
                            : t('复制词条到其他星球', 'Copy effects to another planet'),
                        onPressed: copySource == null && chosen == null
                            ? null
                            : () => setState(() {
                                moving = false;
                                copySource = copySource == null ? chosen : null;
                                clearFilters();
                              }),
                        icon: Icon(
                          copySource != null
                              ? Icons.cancel_outlined
                              : Icons.copy_outlined,
                        ),
                      ),
                      IconButton(
                        isSelected: moving,
                        tooltip: t(
                          '移动星球 · 拖动后编辑保存',
                          'Move planet, then edit and save',
                        ),
                        onPressed: chosen == null || copySource != null
                            ? null
                            : () => setState(() => moving = !moving),
                        icon: const Icon(Icons.open_with),
                      ),
                      TextButton.icon(
                        onPressed: chosen == null
                            ? null
                            : () => edit(chosen, tab: 4),
                        icon: const Icon(Icons.location_city),
                        label: Text(t('城市与工厂', 'Regions')),
                      ),
                      IconButton(
                        onPressed: chosen == null
                            ? null
                            : () => edit(chosen, tab: 5),
                        tooltip: t('星图参数', 'Map edits'),
                        icon: const Icon(Icons.tune),
                      ),
                    ],
                    IconButton(
                      tooltip: t('星球资料', 'Planet details'),
                      icon: const Icon(Icons.info_outline),
                      onPressed: chosen == null ? null : () => details(chosen),
                    ),
                    FilledButton.icon(
                      onPressed: chosen == null ? null : () => edit(chosen),
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      label: Text(
                        plans.containsKey(chosen)
                            ? t('编辑方案', 'Edit plan')
                            : t('创建方案', 'Create plan'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    ),
  );
}

class _Stars extends CustomPainter {
  _Stars(
    this.points,
    this.plans,
    this.selected,
    this.radius,
    this.routes,
    this.links,
    this.multi,
    this.visible,
    this.projection,
  );
  final Set<int>? visible;
  final _Projection projection;
  final Set<int> multi;
  final bool routes;
  final List<(int, int)> links;
  final Map<int, Offset> points;
  final Map<int, AtlasRow> plans;
  final int? selected;
  final double radius;
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final grid = Paint()
      ..color = const Color(0xff294054)
      ..style = PaintingStyle.stroke
      ..strokeWidth = .7;
    Offset spoke(double angle, double length) =>
        center +
        projection.project(Offset.fromDirection(angle, length)) * radius;
    for (int i = 1; i <= 5; i++) {
      if (projection.tilt) {
        canvas.drawPath(
          Path()..addPolygon([
            for (var a = 0; a < 96; a++) spoke(a * math.pi / 48, i / 5),
          ], true),
          grid,
        );
      } else {
        canvas.drawCircle(center, radius * i / 5, grid);
      }
    }
    for (int i = 0; i < 12; i++) {
      canvas.drawLine(center, spoke(i * math.pi / 6, 1), grid);
    }
    if (routes) {
      final line = Paint();
      for (final (a, b) in links) {
        final from = points[a], to = points[b];
        if (from == null || to == null) {
          continue;
        }
        final adjacent = selected == a || selected == b;
        line.color = adjacent
            ? const Color(0xff86e8e1)
            : visible != null
            ? const Color(0x285884a1)
            : const Color(0x665884a1);
        line.strokeWidth = adjacent ? 1.8 : .8;
        canvas.drawLine(from, to, line);
      }
    }
    final dot = Paint();
    for (final e in points.entries) {
      if (visible != null && !visible!.contains(e.key)) {
        canvas.drawCircle(e.value, 2, dot..color = const Color(0x604d6b84));
        continue;
      }
      if (visible != null) {
        canvas.drawCircle(e.value, 7, dot..color = const Color(0x5592e8ff));
      }
      dot.color = plans[e.key]?['dormant'] == true
          ? const Color(0xffffb967)
          : plans.containsKey(e.key)
          ? const Color(0xff62e5b1)
          : const Color(0xffbed3eb);
      canvas.drawCircle(e.value, plans.containsKey(e.key) ? 4.8 : 3, dot);
      if (multi.contains(e.key)) {
        canvas.drawCircle(
          e.value,
          8,
          Paint()
            ..style = PaintingStyle.stroke
            ..color = const Color(0xffffd05a)
            ..strokeWidth = 1.7,
        );
      }
    }
    final here = points[selected];
    if (here != null) {
      canvas.drawCircle(
        here,
        9,
        grid
          ..color = Colors.white
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(_Stars old) => true;
}

class _Names extends CustomPainter {
  _Names(this.camera, this.points, this.names, this.plans, this.selected)
    : super(repaint: camera);
  final TransformationController camera;
  final Map<int, Offset> points;
  final Map<int, String> names;
  final Set<int> plans;
  final int? selected;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = camera.value.getMaxScaleOnAxis();
    final screen = {
      for (final e in points.entries)
        e.key: MatrixUtils.transformPoint(camera.value, e.value),
    };
    final occupied = <Rect>[
      Rect.fromLTWH(0, 0, size.width, 36),
      Rect.fromLTWH(0, size.height - 30, size.width, 30),
      Rect.fromLTWH(size.width - 58, 0, 58, 154),
    ];
    final ids = <int>{?selected, ...plans, 0, ...points.keys};
    final bounds = Offset.zero & size;
    for (final id in ids) {
      final p = screen[id];
      if (p == null || !bounds.contains(p)) continue;
      final active = selected == id;
      final text = TextPainter(
        text: TextSpan(
          text: names[id],
          style: TextStyle(
            fontFamily: 'Microsoft YaHei UI',
            fontSize: active ? 14 : 11.5,
            color: active ? Colors.white : const Color(0xffdeebfa),
            shadows: const [Shadow(blurRadius: 4, color: Colors.black)],
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: math.max(1, math.min(165, size.width - 16)));
      final gap = (active ? 11 : 5) * scale + 3;
      for (final at in [
        Offset(p.dx - text.width / 2, p.dy - gap - text.height),
        Offset(p.dx - text.width / 2, p.dy + gap),
        Offset(p.dx + gap, p.dy - text.height / 2),
        Offset(p.dx - gap - text.width, p.dy - text.height / 2),
      ]) {
        final rect = (at & text.size).inflate(3);
        if (!bounds.contains(rect.topLeft) ||
            !bounds.contains(rect.bottomRight) ||
            occupied.any((r) => r.overlaps(rect))) {
          continue;
        }
        if (!active &&
            screen.values.any((point) => rect.inflate(2).contains(point))) {
          continue;
        }
        occupied.add(
          rect.inflate(
            active
                ? 4
                : scale < 1.5
                ? 6
                : 2,
          ),
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(5)),
          Paint()
            ..color = active
                ? const Color(0xff21637a)
                : const Color(0xbb101f30),
        );
        text.paint(canvas, at);
        break;
      }
      text.dispose();
    }
  }

  @override
  bool shouldRepaint(_Names old) => true;
}

class _BiomeLibrary extends StatefulWidget {
  const _BiomeLibrary({required this.english, required this.sameNames});
  final Map<String, List<int>> sameNames;
  final bool english;
  @override
  State<_BiomeLibrary> createState() => _BiomeLibraryState();
}

class _BiomeLibraryState extends State<_BiomeLibrary> {
  bool archive = false;
  String query = '';
  @override
  Widget build(BuildContext context) {
    final en = widget.english;
    final items = unlocatedRecords
        .where(
          (r) =>
              '${r.$1} ${r.$2} ${biomeName(r.$3, true)} ${biomeName(r.$3, false)}'
                  .toLowerCase()
                  .contains(query),
        )
        .toList();
    return AlertDialog(
      title: Text(en ? 'Biome library' : '生态资料库'),
      content: SizedBox(
        width: 470,
        height: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: false,
                  label: Text(en ? 'Biomes' : '按生态查找'),
                ),
                ButtonSegment(
                  value: true,
                  label: Text(en ? 'Unmapped' : '未定位资料'),
                ),
              ],
              selected: {archive},
              onSelectionChanged: (v) => setState(() {
                archive = v.first;
                query = '';
              }),
            ),
            const SizedBox(height: 12),
            if (archive) ...[
              Text(
                en
                    ? 'Archive numbers are not game IDs. These records have no confirmed map position.'
                    : '资料序号不是游戏编号。这些记录没有可靠坐标，仅供查阅。',
              ),
              TextField(
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: en ? 'Name, record or biome' : '搜索名称、资料序号或生态',
                ),
                onChanged: (v) =>
                    setState(() => query = v.trim().toLowerCase()),
              ),
              Expanded(
                child: items.isEmpty
                    ? Center(child: Text(en ? 'No matches' : '没有匹配的资料'))
                    : ListView.builder(
                        itemCount: items.length,
                        itemBuilder: (_, i) {
                          final row = items[i];
                          final same =
                              widget.sameNames[row.$2.trim().toUpperCase()] ??
                              const <int>[];
                          return ListTile(
                            isThreeLine: same.isNotEmpty,
                            title: Text(
                              row.$2.isEmpty
                                  ? (en ? 'Unnamed' : '未命名')
                                  : row.$2,
                            ),
                            subtitle: Text(
                              '${en ? "Record" : "资料"} ${row.$1} · ${biomeName(row.$3, en)}${same.isEmpty ? '' : '\n${en ? "Same name in public data" : "公开目录同名星球"} · #${same.join(", #")}'}',
                            ),
                          );
                        },
                      ),
              ),
            ] else
              Expanded(
                child: ListView(
                  children: [
                    for (final key in biomes.keys)
                      ListTile(
                        title: Text(biomeName(key, en)),
                        trailing: Text(
                          '${biomeByPlanet.values.where((k) => k == key).length}  ›',
                        ),
                        onTap: () => Navigator.pop(context, key),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(en ? 'Close' : '关闭'),
        ),
      ],
    );
  }
}
