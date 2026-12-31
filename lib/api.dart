import 'dart:convert';
import 'package:http/http.dart' as http;

class Api {
  String token, owner, repo;
  Api(this.token, this.owner, this.repo);

  Map<String, String> get _h => {
        'Authorization': 'Bearer $token',
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'ksmb-control',
      };
  String get _repo => 'https://api.github.com/repos/$owner/$repo';

  Future<dynamic> _send(String method, String url, {Object? body, bool allow404 = false}) async {
    final r = http.Request(method, Uri.parse(url))..headers.addAll(_h);
    if (body != null) r.body = jsonEncode(body);
    final res = await http.Response.fromStream(await r.send().timeout(const Duration(seconds: 40)));
    if (res.statusCode == 404 && allow404) return null;
    if (res.statusCode >= 300) {
      var msg = res.body;
      try {
        msg = jsonDecode(res.body)['message'];
      } catch (_) {}
      throw Exception('GitHub ${res.statusCode}: $msg');
    }
    return res.body.isEmpty ? null : jsonDecode(utf8.decode(res.bodyBytes));
  }

  Future<String?> readFile(String path) async {
    final j = await _send('GET', '$_repo/contents/$path', allow404: true);
    if (j == null) return null;
    return utf8.decode(base64Decode((j['content'] as String).replaceAll('\n', '')));
  }

  Future<void> writeFile(String path, String text) async {
    final old = await _send('GET', '$_repo/contents/$path', allow404: true);
    await _send('PUT', '$_repo/contents/$path', body: {
      'message': 'KSMB: $path',
      'content': base64Encode(utf8.encode(text)),
      if (old != null) 'sha': old['sha'],
    });
  }

  /// Sends a file request to the running server and waits for its answer.
  Future<Map<String, dynamic>> fileRequest(String op, String path, [String? content]) async {
    final id = '${DateTime.now().millisecondsSinceEpoch}';
    await writeFile('request.txt',
        jsonEncode({'id': id, 'op': op, 'path': path, if (content != null) 'content': content}));
    for (var i = 0; i < 25; i++) {
      await Future.delayed(const Duration(seconds: 3));
      final text = await readFile('reply.json');
      if (text == null) continue;
      final j = jsonDecode(text) as Map<String, dynamic>;
      if (j['id'] != id) continue;
      if (j['ok'] != true) throw Exception(j['error']);
      return j;
    }
    throw Exception('السيرفر ما رد، تأكد إنه شغال');
  }

  /// Creates the private repository if it does not exist.
  Future<void> ensureRepo() async {
    if (await _send('GET', _repo, allow404: true) != null) return;
    await _send('POST', 'https://api.github.com/user/repos',
        body: {'name': repo, 'private': true, 'auto_init': true});
  }

  Future<Map<String, dynamic>?> codespace() async {
    final j = await _send('GET', '$_repo/codespaces');
    final list = j['codespaces'] as List;
    return list.isEmpty ? null : list.first as Map<String, dynamic>;
  }

  Future<void> create() => _send('POST', '$_repo/codespaces', body: {'machine': 'standardLinux32gb', 'idle_timeout_minutes': 240});
  Future<void> start(String name) =>
      _send('POST', 'https://api.github.com/user/codespaces/$name/start');
  Future<void> stop(String name) =>
      _send('POST', 'https://api.github.com/user/codespaces/$name/stop');
}

Future<dynamic> getJson(Uri u) async {
  final r = await http.get(u, headers: {'User-Agent': 'ksmb-control'}).timeout(const Duration(seconds: 30));
  if (r.statusCode != 200) throw Exception('خطأ ${r.statusCode}');
  return jsonDecode(utf8.decode(r.bodyBytes));
}
