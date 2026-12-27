import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

typedef OfficialReader = Future<dynamic> Function(String path);

/// Collect all four public datasets before committing any of them. No login,
/// game proxy, session cookies, local server or personal inventory is needed.
Future<Map<String, dynamic>> collectOfficial(OfficialReader read) async {
  final current = await read('WarSeason/current/WarID');
  final id = current['id'];
  if (id is! int || id <= 0 || id > 0xffffffff) {
    throw const FormatException('Invalid WarID');
  }
  final parts = await Future.wait([
    read('WarSeason/$id/WarInfo'),
    read('WarSeason/$id/Status'),
    read('WarSeason/GalacticWarEffects'),
    read('Progression/items'),
  ], eagerError: true);
  final info = parts[0], status = parts[1];
  final effects = parts[2] is List ? parts[2] : parts[2]['galacticEffects'];
  final items = parts[3] is List ? parts[3] : parts[3]['items'];
  if (info['warId'] != id ||
      status['warId'] != id ||
      info['layoutVersion'] is! int ||
      status['layoutVersion'] != info['layoutVersion'] ||
      effects is! List ||
      effects.isEmpty ||
      items is! List ||
      items.isEmpty) {
    throw const FormatException('Inconsistent official snapshot');
  }
  final grantMixes = {
    for (final r in effects)
      if (r is Map &&
          r['effectType'] == 32 &&
          r['values'] is List &&
          r['values'].isNotEmpty)
        r['values'][0],
  };
  return {
    'warId': id,
    'info': {
      for (final key in [
        'warId',
        'layoutVersion',
        'planetInfos',
        'planetRegions',
      ])
        key: info[key],
    },
    'status': {
      for (final key in [
        'warId',
        'layoutVersion',
        'time',
        'planetStatus',
        'planetActiveEffects',
        'globalEvents',
        'spaceStations',
        'storyBeatId32',
        'globalResources',
      ])
        key: status[key],
    },
    'effects': effects,
    'items': [
      for (final row in items)
        if (row['progressionCategory'] == 10 ||
            row['progressionCategory'] == 11 ||
            (row['progressionCategory'] == 0 &&
                grantMixes.contains(row['mixId'])))
          {
            for (final k in [
              'progressionCategory',
              'mixId',
              'itemId',
              'parentId',
            ])
              k: row[k],
          },
    ],
  };
}

bool publicIPv4(InternetAddress ip) {
  if (ip.type != InternetAddressType.IPv4 ||
      ip.isLoopback ||
      ip.isLinkLocal ||
      ip.isMulticast) {
    return false;
  }
  final b = ip.rawAddress;
  return b[0] != 0 &&
      b[0] != 10 &&
      b[0] < 224 &&
      !(b[0] == 100 && b[1] >= 64 && b[1] <= 127) &&
      !(b[0] == 172 && b[1] >= 16 && b[1] <= 31) &&
      !(b[0] == 192 && b[1] == 168);
}

class OfficialClient {
  OfficialClient({this.lookup});
  final Future<List<InternetAddress>> Function(String)? lookup;
  static const host = 'api.live.prod.thehelldiversgame.com';
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 6)
    ..findProxy = ((_) => 'DIRECT')
    ..maxConnectionsPerHost = 4;
  void close() => _client.close(force: true);

  Future<dynamic> _get(Uri uri) async {
    final request = await _client.getUrl(uri);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    request.headers.set(HttpHeaders.acceptLanguageHeader, 'en-US');
    final response = await request.close();
    if (response.statusCode != 200) {
      throw HttpException('HTTP ${response.statusCode}');
    }
    final buffer = BytesBuilder(copy: false);
    await for (final bytes in response) {
      if (buffer.length + bytes.length > 4 * 1024 * 1024) {
        throw const FormatException('Oversized public catalogue');
      }
      buffer.add(bytes);
    }
    return jsonDecode(utf8.decode(buffer.takeBytes()));
  }

  Future<Map<String, dynamic>> fetch() async {
    try {
      return await _fetch().timeout(const Duration(seconds: 32));
    } finally {
      close();
    }
  }

  Future<Map<String, dynamic>> _fetch() async {
    final local = await (lookup ?? InternetAddress.lookup)(host);
    if (local.isEmpty || local.any((x) => x.isLoopback)) {
      // A local HellForge hosts entry must never be labelled an official response.
      // Choose a public IPv4 for the TCP socket only. SecureSocket performs TLS
      // with the original hostname and its default trust/hostname verification.
      final dns = await _get(
        Uri.https('dns.google', '/resolve', {'name': host, 'type': 'A'}),
      );
      final candidates = (dns['Answer'] as List)
          .where((r) => r['type'] == 1)
          .map((r) => InternetAddress(r['data'] as String))
          .where(publicIPv4)
          .toList();
      if (candidates.isEmpty) throw const SocketException('No public address');
      var i = 0;
      _client.connectionFactory = (uri, proxyHost, proxyPort) {
        if (uri.host != host ||
            !uri.isScheme('https') ||
            uri.port != 443 ||
            proxyHost != null) {
          throw const HttpException('Unexpected catalogue route');
        }
        return Socket.startConnect(
          candidates[i++ % candidates.length],
          443,
        ).then((task) {
          Socket? active;
          final secure = task.socket.then((socket) async {
            active = socket;
            try {
              return await SecureSocket.secure(
                socket,
                host: host,
              ).timeout(const Duration(seconds: 8));
            } catch (_) {
              socket.destroy();
              rethrow;
            }
          });
          return ConnectionTask.fromSocket(secure, () {
            task.cancel();
            active?.destroy();
          });
        });
      };
    }
    return collectOfficial((path) => _get(Uri.https(host, '/api/$path')));
  }
}
