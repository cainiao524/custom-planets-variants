import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

typedef EffectTextDownload = ({String? raw, String etag});

/// Only request the public catalog. The core projects it onto plain display
/// strings and verifies the identity of each ordinary effect before use.
class EffectTextReader {
  static const maxBytes = 3 * 1024 * 1024;
  static final sources = List<Uri>.unmodifiable([
    Uri.https(
      'raw.githubusercontent.com',
      '/cainiao524/custom-planets-variants/main/assets/war_catalog.json',
    ),
    Uri.https(
      'api.github.com',
      '/repos/cainiao524/custom-planets-variants/contents/assets/war_catalog.json',
      {'ref': 'main'},
    ),
  ]);
  HttpClient? _client;
  bool _closed = false;

  static Future<String> decode(Stream<List<int>> body, int length) async {
    if (length == 0 || length > maxBytes) {
      throw const FormatException('Invalid catalog length');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in body) {
      if (bytes.length + chunk.length > maxBytes) {
        throw const FormatException('Catalog exceeds limit');
      }
      bytes.add(chunk);
    }
    final raw = utf8.decode(bytes.takeBytes());
    if (!raw.trimLeft().startsWith('{') || !raw.trimRight().endsWith('}')) {
      throw const FormatException('Invalid catalog response');
    }
    return raw;
  }

  static bool validTag(String tag) =>
      RegExp(r'^(?:W/)?"[a-fA-F0-9]{16,120}"$').hasMatch(tag);

  Future<EffectTextDownload> _get(
    HttpClient client,
    Uri uri,
    String tag,
  ) async {
    final request = await client.getUrl(uri);
    request.followRedirects = false;
    final primary = uri == sources.first;
    request.headers.set(
      HttpHeaders.acceptHeader,
      primary
          ? 'application/json, text/plain'
          : 'application/vnd.github.raw+json',
    );
    if (primary && validTag(tag)) {
      request.headers.set(HttpHeaders.ifNoneMatchHeader, tag);
    } else {
      request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
    }
    final response = await request.close();
    if (response.statusCode == HttpStatus.notModified &&
        primary &&
        validTag(tag)) {
      await response.drain<void>();
      return (raw: null, etag: tag);
    }
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException('HTTP ${response.statusCode}');
    }
    final etag = response.headers.value(HttpHeaders.etagHeader) ?? '';
    final raw = await decode(response, response.contentLength);
    return (raw: raw, etag: primary && validTag(etag) ? etag : '');
  }

  Future<EffectTextDownload> fetch({String etag = ''}) async {
    for (final uri in sources) {
      if (_closed) throw const HttpException('Cancelled');
      final client = _client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 6)
        ..userAgent = 'CPV-Effect-Texts';
      try {
        return await _get(
          client,
          uri,
          etag,
        ).timeout(const Duration(seconds: 18));
      } on IOException {
        if (uri == sources.last) rethrow;
      } on TimeoutException {
        if (uri == sources.last) rethrow;
      } finally {
        client.close(force: true);
        _client = null;
      }
    }
    throw const HttpException('Catalog unavailable');
  }

  void close() {
    _closed = true;
    _client?.close(force: true);
  }
}
