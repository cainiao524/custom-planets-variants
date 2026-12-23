import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Anonymous, fixed-destination GETs. No local data is attached to a request.
/// The core rejects malformed definitions and ID conflicts before saving.
class GrantReader {
  static const maxBytes = 960000;
  static final sources = List<Uri>.unmodifiable([
    Uri.https(
      'raw.githubusercontent.com',
      '/cainiao524/custom-planets-variants/official-grants/official-grants.json',
    ),
    Uri.https(
      'api.github.com',
      '/repos/cainiao524/custom-planets-variants/contents/official-grants.json',
      {'ref': 'official-grants'},
    ),
  ]);
  HttpClient? _client;
  bool _closed = false;

  void close() {
    _closed = true;
    _client?.close(force: true);
  }

  static Future<String> decode(Stream<List<int>> bytes, int length) async {
    if (length == 0 || length > maxBytes) {
      throw const FormatException('Invalid archive length');
    }
    final buf = BytesBuilder(copy: false);
    await for (final chunk in bytes) {
      if (buf.length + chunk.length > maxBytes) {
        throw const FormatException('Archive too large');
      }
      buf.add(chunk);
    }
    final raw = utf8.decode(buf.takeBytes());
    final data = jsonDecode(raw);
    if (data is! Map ||
        data.length != 2 ||
        data['schema'] != 1 ||
        data['entries'] is! List ||
        (data['entries'] as List).isEmpty ||
        (data['entries'] as List).length > 8192) {
      throw const FormatException('Unexpected archive');
    }
    return raw;
  }

  Future<String> _get(HttpClient client, Uri uri) async {
    final req = await client.getUrl(uri);
    req.followRedirects = false;
    req.headers.set(
      HttpHeaders.acceptHeader,
      uri.host == 'api.github.com'
          ? 'application/vnd.github.raw+json'
          : 'application/json, text/plain',
    );
    final res = await req.close();
    if (res.statusCode != 200) {
      throw HttpException('HTTP ${res.statusCode}');
    }
    return decode(res, res.contentLength);
  }

  Future<String> fetch() async {
    for (final uri in sources) {
      if (_closed) throw const HttpException('Cancelled');
      final client = _client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 6)
        ..userAgent = 'CPV-Grant-Reader';
      try {
        return await _get(client, uri).timeout(const Duration(seconds: 12));
      } on FormatException {
        rethrow;
      } on IOException {
        if (uri == sources.last) rethrow;
      } on TimeoutException {
        if (uri == sources.last) rethrow;
      } finally {
        client.close(force: true);
        _client = null;
      }
    }
    throw const HttpException('Archive unreachable');
  }
}
