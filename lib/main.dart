import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'api.dart';

const defaults = [
  'viaversion', 'viabackwards', 'viarewind', 'simple-voice-chat',
  'essentialsx', 'vaultunlocked', 'economyshopgui'
];
const tokenUrl = 'https://github.com/settings/tokens/new?scopes=repo,codespace&description=KSMB';

void main() => runApp(MaterialApp(
      title: 'KSMB',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: Colors.green, brightness: Brightness.dark)),
      builder: (_, child) => Directionality(textDirection: TextDirection.rtl, child: child!),
      home: const Home(),
    ));

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  final token = TextEditingController();
  final owner = TextEditingController();
  final repo = TextEditingController(text: 'ksmb-server');
  final address = TextEditingController();
  final query = TextEditingController();
  final command = TextEditingController();
  SharedPreferences? prefs;
  Map<String, dynamic>? space;
  List<String> plugins = [];
  List results = [];
  String status = '', players = '';
  bool busy = false;
  int tab = 0;
  String dir = '';
  List? entries;
  Timer? timer;

  Api get api => Api(token.text.trim(), owner.text.trim(), repo.text.trim());
  bool get ready => token.text.isNotEmpty && owner.text.isNotEmpty && repo.text.isNotEmpty;

  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      prefs = p;
      token.text = p.getString('token') ?? '';
      owner.text = p.getString('owner') ?? '';
      repo.text = p.getString('repo') ?? 'ksmb-server';
      address.text = p.getString('address') ?? '';
      plugins = p.getStringList('plugins') ?? [...defaults];
      setState(() => tab = ready ? 0 : 3);
      if (ready) run(refresh);
    });
    timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (ready && !busy) refresh().catchError((_) {});
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  void toast(String m) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> run(Future<void> Function() job) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await job();
    } on SocketException {
      toast('ما في إنترنت');
    } on TimeoutException {
      toast('النت بطيء، حاول مرة تانية');
    } catch (e) {
      toast('$e'.replaceFirst('Exception: ', ''));
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> refresh() async {
    final s = await api.codespace();
    final st = await api.readFile('status.txt') ?? '';
    final list = await api.readFile('plugins.txt');
    var pl = '';
    if (address.text.trim().isNotEmpty) {
      try {
        final j = await getJson(Uri.https('api.mcsrvstat.us', '/3/${address.text.trim()}'));
        pl = j['online'] == true
            ? 'متصل • ${j['players']['online']}/${j['players']['max']} لاعب'
            : 'العنوان غير متصل';
      } catch (_) {
        pl = 'تعذر فحص العنوان';
      }
    }
    if (!mounted) return;
    setState(() {
      space = s;
      status = st;
      players = pl;
      if (list != null) plugins = list.split('\n').where((e) => e.trim().isNotEmpty).toList();
    });
  }

  Future<void> save() async {
    await prefs?.setString('token', token.text.trim());
    await prefs?.setString('owner', owner.text.trim());
    await prefs?.setString('repo', repo.text.trim());
    await prefs?.setString('address', address.text.trim());
  }

  Future<void> savePlugins() async {
    await prefs?.setStringList('plugins', plugins);
    await api.writeFile('plugins.txt', '${plugins.join('\n')}\n');
  }

  Future<void> setup() async {
    if (!ready) throw Exception('عبي التوكن واسم الحساب واسم المستودع');
    await save();
    await api.ensureRepo();
    await api.writeFile('run.sh', await rootBundle.loadString('assets/server/run.sh'));
    await api.writeFile('.devcontainer/devcontainer.json',
        await rootBundle.loadString('assets/server/devcontainer.json'));
    final saved = await api.readFile('plugins.txt');
    if (saved != null) {
      plugins = saved.split('\n').where((e) => e.trim().isNotEmpty).toList();
      await prefs?.setStringList('plugins', plugins);
    } else {
      await savePlugins();
    }
    await refresh();
    toast('تم التجهيز، اضغط تشغيل');
  }

  Future<void> startServer() async {
    final s = await api.codespace();
    if (s == null) {
      await api.create();
    } else if (s['state'] == 'Shutdown') {
      await api.start(s['name']);
    }
    toast('عم يشتغل، انتظر كم دقيقة');
    await refresh();
  }

  Future<void> stopServer() async {
    final s = await api.codespace();
    if (s == null) throw Exception('ما في Codespace');
    await api.stop(s['name']);
    toast('تم طلب الإيقاف');
    await refresh();
  }

  Future<void> sendCommand() async {
    final c = command.text.trim();
    if (c.isEmpty) return;
    if (space?['state'] != 'Available') throw Exception('شغل السيرفر أولا');
    await api.writeFile('commands.txt', '${DateTime.now().millisecondsSinceEpoch}|$c');
    command.clear();
    toast('انبعت الأمر، حدث الحالة بعد 20 ثانية');
  }

  Future<void> open(String url) async {
    if (!await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication)) {
      toast('ما قدرت أفتح الرابط');
    }
  }

  Future<void> search() async {
    final facets = jsonEncode([
      ['categories:paper', 'categories:spigot', 'categories:bukkit', 'categories:purpur']
    ]);
    final j = await getJson(Uri.https('api.modrinth.com', '/v2/search',
        {'query': query.text.trim(), 'facets': facets, 'limit': '20'}));
    setState(() => results = j['hits']);
  }

  Future<Map<String, dynamic>> files(String op, String path, [String? content]) async {
    if ((await api.codespace())?['state'] != 'Available') throw Exception('شغل السيرفر أولا');
    return api.fileRequest(op, path, content);
  }

  String join(String name) => dir.isEmpty ? name : '$dir/$name';

  Future<void> list(String path) async {
    final j = await files('ls', path);
    if (!mounted) return;
    setState(() {
      dir = path;
      entries = j['items'];
    });
  }

  Future<void> edit(String path, {bool isNew = false}) async {
    final text = isNew ? '' : (await files('get', path))['content'] as String;
    if (!mounted) return;
    // not awaited: the progress bar must stop while the editor is open
    Navigator.push(context,
        MaterialPageRoute(builder: (_) => Editor(path, text, (t) => files('put', path, t))));
  }

  Future<String?> askName() {
    final c = TextEditingController();
    return showDialog<String>(
        context: context,
        builder: (d) => AlertDialog(
              title: const Text('اسم الملف الجديد'),
              content: TextField(controller: c, textDirection: TextDirection.ltr),
              actions: [
                TextButton(onPressed: () => Navigator.pop(d), child: const Text('إلغاء')),
                TextButton(onPressed: () => Navigator.pop(d, c.text.trim()), child: const Text('إنشاء')),
              ],
            ));
  }

  Future<bool> confirm(String message) async =>
      await showDialog<bool>(
          context: context,
          builder: (d) => AlertDialog(
                content: Text(message),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('لا')),
                  TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('نعم')),
                ],
              )) ??
      false;

  List<Widget> fileTab() {
    VoidCallback? act(Future<void> Function() job) => busy || !ready ? null : () => run(job);
    return [
      const Text('السيرفر لازم يكون شغال. كل عملية بتاخد حوالي 20 ثانية. بعد التعديل أوقف وشغل.'),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        OutlinedButton(onPressed: act(() => list('')), child: const Text('كل الملفات')),
        OutlinedButton(
            onPressed: act(() => edit('server.properties')), child: const Text('إعدادات السيرفر')),
        OutlinedButton(
            onPressed: act(() => edit('plugins/voicechat/voicechat-server.properties')),
            child: const Text('إعدادات المايك')),
      ]),
      if (entries != null) ...[
        const Divider(),
        Text('/$dir', textDirection: TextDirection.ltr),
        Row(children: [
          TextButton.icon(
              onPressed: dir.isEmpty
                  ? null
                  : act(() => list(dir.contains('/') ? dir.substring(0, dir.lastIndexOf('/')) : '')),
              icon: const Icon(Icons.arrow_upward),
              label: const Text('رجوع')),
          TextButton.icon(
              onPressed: act(() => list(dir)),
              icon: const Icon(Icons.refresh),
              label: const Text('تحديث')),
          TextButton.icon(
              onPressed: act(() async {
                final n = await askName();
                if (n != null && n.isNotEmpty) await edit(join(n), isNew: true);
              }),
              icon: const Icon(Icons.note_add),
              label: const Text('ملف جديد')),
        ]),
        for (final e in entries!)
          ListTile(
            leading: Icon(e['d'] ? Icons.folder : Icons.description),
            title: Text(e['n'], textDirection: TextDirection.ltr),
            onTap: act(() => e['d'] ? list(join(e['n'])) : edit(join(e['n']))),
            trailing: e['d']
                ? null
                : IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: act(() async {
                      if (!await confirm('حذف ${e['n']}؟')) return;
                      await files('del', join(e['n']));
                      await list(dir);
                    })),
          ),
      ],
    ];
  }

  Widget card(List<Widget> c) => Card(
      child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: c)));

  Widget field(TextEditingController c, String label, {bool secret = false}) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
          controller: c,
          obscureText: secret,
          autocorrect: false,
          enableSuggestions: false,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(labelText: label, border: const OutlineInputBorder())));

  List<Widget> control() {
    final link = RegExp(r'https://playit\.gg/claim/\w+').firstMatch(status)?.group(0);
    return [
      card([
        Text('الجهاز: ${space?['state'] ?? 'غير منشأ'}'),
        const SizedBox(height: 8),
        Text(space?['state'] != 'Available'
            ? 'السيرفر طافي أو لسا عم يتجهز'
            : (status.isEmpty ? 'لا توجد حالة بعد' : status)),
        if (players.isNotEmpty) Text(players),
      ]),
      const SizedBox(height: 8),
      FilledButton.icon(
          onPressed: busy || !ready ? null : () => run(startServer),
          icon: const Icon(Icons.play_arrow),
          label: const Text('تشغيل السيرفر')),
      FilledButton.tonalIcon(
          onPressed: busy || !ready ? null : () => run(stopServer),
          icon: const Icon(Icons.stop),
          label: const Text('إيقاف')),
      OutlinedButton.icon(
          onPressed: busy || !ready ? null : () => run(refresh),
          icon: const Icon(Icons.refresh),
          label: const Text('تحديث الحالة')),
      if (link != null)
        OutlinedButton.icon(
            onPressed: () => open(link),
            icon: const Icon(Icons.link),
            label: const Text('ربط playit والحصول على العنوان')),
      const SizedBox(height: 8),
      card([
        const Text('واجهة الأوامر (اكتب بدون /)'),
        const SizedBox(height: 8),
        field(command, 'مثال: op Steve'),
        FilledButton.icon(
            onPressed: busy || !ready ? null : () => run(sendCommand),
            icon: const Icon(Icons.send),
            label: const Text('إرسال')),
      ]),
      card([
        field(address, 'عنوان السيرفر من playit'),
        TextButton.icon(
            onPressed: () {
              save();
              Clipboard.setData(ClipboardData(text: address.text.trim()));
              toast('انحفظ وانتسخ');
            },
            icon: const Icon(Icons.copy),
            label: const Text('حفظ ونسخ')),
      ]),
    ];
  }

  List<Widget> pluginTab() => [
        const Text('التغييرات تتطبق بعد إيقاف السيرفر وتشغيله. Geyser و Floodgate و playit مضافين دائما.'),
        const SizedBox(height: 8),
        field(query, 'ابحث عن إضافة، أو الصق رابط jar مباشر'),
        FilledButton(
            onPressed: busy
                ? null
                : () => run(() async {
                      final q = query.text.trim();
                      if (q.startsWith('https://')) {
                        if (!plugins.contains(q)) plugins.add(q);
                        await savePlugins();
                        query.clear();
                        toast('انضاف الرابط');
                      } else {
                        await search();
                      }
                    }),
            child: const Text('بحث / إضافة')),
        for (final r in results)
          ListTile(
            title: Text(r['title']),
            subtitle: Text(r['description'], maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: plugins.contains(r['slug'])
                ? const Icon(Icons.check)
                : IconButton(
                    icon: const Icon(Icons.add),
                    onPressed: () => run(() async {
                          plugins.add(r['slug']);
                          await savePlugins();
                        })),
          ),
        const Divider(),
        const Text('إضافاتك'),
        for (final p in plugins)
          ListTile(
            title: Text(p, textDirection: TextDirection.ltr),
            trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                onPressed: () => run(() async {
                      plugins.remove(p);
                      await savePlugins();
                    })),
          ),
      ];

  List<Widget> settings() => [
        const Text('1. أنشئ توكن (Generate token) وانسخه. لا تعطيه لأي أحد.'),
        OutlinedButton(onPressed: () => open(tokenUrl), child: const Text('إنشاء توكن GitHub')),
        const SizedBox(height: 12),
        field(token, 'التوكن', secret: true),
        field(owner, 'اسم حساب GitHub'),
        field(repo, 'اسم المستودع'),
        FilledButton(
            onPressed: busy ? null : () => run(setup), child: const Text('2. حفظ وتجهيز السيرفر')),
      ];

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('KSMB Server'), centerTitle: true),
        body: Column(children: [
          if (busy) const LinearProgressIndicator(),
          Expanded(
              child: ListView(
                  key: ValueKey(tab),
                  padding: const EdgeInsets.all(16),
                  children: [control, pluginTab, fileTab, settings][tab]())),
        ]),
        bottomNavigationBar: NavigationBar(
          selectedIndex: tab,
          onDestinationSelected: (i) => setState(() => tab = i),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.dns), label: 'السيرفر'),
            NavigationDestination(icon: Icon(Icons.extension), label: 'الإضافات'),
            NavigationDestination(icon: Icon(Icons.folder), label: 'الملفات'),
            NavigationDestination(icon: Icon(Icons.settings), label: 'الإعدادات'),
          ],
        ),
      );
}

class Editor extends StatefulWidget {
  final String path, text;
  final Future<void> Function(String) save;
  const Editor(this.path, this.text, this.save, {super.key});
  @override
  State<Editor> createState() => _EditorState();
}

class _EditorState extends State<Editor> {
  late final c = TextEditingController(text: widget.text);
  bool saving = false;

  Future<void> submit() async {
    setState(() => saving = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.save(c.text);
      messenger.showSnackBar(const SnackBar(content: Text('انحفظ، أوقف وشغل السيرفر')));
      if (mounted) Navigator.pop(context);
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('ما انحفظ: $e')));
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
            title: Text(widget.path, textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 13)),
            actions: [IconButton(onPressed: saving ? null : submit, icon: const Icon(Icons.save))]),
        body: Column(children: [
          if (saving) const LinearProgressIndicator(),
          Expanded(
              child: TextField(
                  controller: c,
                  expands: true,
                  maxLines: null,
                  autocorrect: false,
                  enableSuggestions: false,
                  textDirection: TextDirection.ltr,
                  textAlignVertical: TextAlignVertical.top,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                  decoration: const InputDecoration(contentPadding: EdgeInsets.all(12), border: InputBorder.none))),
        ]),
      );
}
