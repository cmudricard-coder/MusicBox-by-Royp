import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';

class Track {
  final String title, artist, source, ref; // source: 'yt' | 'local'
  final String? thumb;
  Track({required this.title, required this.artist, required this.source, required this.ref, this.thumb});
  String get id => '$source:$ref';
  Map<String, dynamic> toJson() => {'t': title, 'a': artist, 's': source, 'r': ref, 'i': thumb};
  factory Track.fromJson(Map<String, dynamic> j) =>
      Track(title: j['t'], artist: j['a'], source: j['s'], ref: j['r'], thumb: j['i']);
}

class AppState extends ChangeNotifier {
  late SharedPreferences prefs;
  String apiKey = '';
  List<Track> local = [];
  Map<String, List<Track>> playlists = {};
  Track? current;
  List<Track> queue = [];
  int idx = 0;
  final audio = AudioPlayer();
  final yt = YoutubePlayerController(
      params: const YoutubePlayerParams(showControls: true, showFullscreenButton: true));
  bool get isDesktop => Platform.isWindows;

  Future<void> init() async {
    prefs = await SharedPreferences.getInstance();
    apiKey = prefs.getString('key') ?? '';
    local = _dec(prefs.getString('local'));
    final p = prefs.getString('pl');
    if (p != null) {
      (jsonDecode(p) as Map).forEach((k, v) => playlists[k as String] = _dec(jsonEncode(v)));
    }
    audio.playerStateStream.listen((s) {
      if (s.processingState == ProcessingState.completed) next();
    });
  }

  List<Track> _dec(String? s) => s == null
      ? []
      : (jsonDecode(s) as List).map((e) => Track.fromJson(Map<String, dynamic>.from(e))).toList();

  void _save() {
    prefs.setString('local', jsonEncode(local.map((e) => e.toJson()).toList()));
    prefs.setString('pl', jsonEncode(playlists.map((k, v) => MapEntry(k, v.map((e) => e.toJson()).toList()))));
    notifyListeners();
  }

  void setKey(String k) {
    apiKey = k.trim();
    prefs.setString('key', apiKey);
    notifyListeners();
  }

  String _un(String s) => s
      .replaceAll('&amp;', '&')
      .replaceAll('&#39;', "'")
      .replaceAll('&quot;', '"')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');

  Future<List<Track>> search(String q) async {
    final u = Uri.https('www.googleapis.com', '/youtube/v3/search', {
      'part': 'snippet',
      'type': 'video',
      'videoCategoryId': '10',
      'maxResults': '25',
      'q': q,
      'key': apiKey,
    });
    final r = await http.get(u);
    final j = jsonDecode(r.body);
    if (r.statusCode != 200) throw (j['error']?['message'] ?? 'Помилка ${r.statusCode}');
    return (j['items'] as List).map<Track>((e) {
      final s = e['snippet'];
      return Track(
          title: _un(s['title']),
          artist: _un(s['channelTitle']),
          source: 'yt',
          ref: e['id']['videoId'],
          thumb: s['thumbnails']?['medium']?['url']);
    }).toList();
  }

  Future<void> play(Track t, [List<Track>? q]) async {
    if (q != null) {
      queue = q;
      idx = q.indexWhere((x) => x.id == t.id);
    }
    current = t;
    notifyListeners();
    try {
      if (t.source == 'yt') {
        await audio.stop();
        if (isDesktop) {
          await launchUrl(Uri.parse('https://www.youtube.com/watch?v=${t.ref}'),
              mode: LaunchMode.externalApplication);
        } else {
          await yt.loadVideoById(videoId: t.ref);
        }
      } else {
        if (!isDesktop) await yt.pauseVideo();
        await audio.setFilePath(t.ref);
        audio.play();
      }
    } catch (_) {}
  }

  void next() {
    if (queue.isEmpty) return;
    idx = (idx + 1) % queue.length;
    play(queue[idx]);
  }

  void prev() {
    if (queue.isEmpty) return;
    idx = (idx - 1 + queue.length) % queue.length;
    play(queue[idx]);
  }

  Future<void> addLocal() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.audio, allowMultiple: true);
    if (r == null) return;
    for (final f in r.files) {
      if (f.path == null) continue;
      final t = Track(
          title: f.name.replaceAll(RegExp(r'\.[^.]+$'), ''),
          artist: 'На пристрої',
          source: 'local',
          ref: f.path!);
      if (!local.any((x) => x.id == t.id)) local.add(t);
    }
    _save();
  }

  void removeLocal(Track t) {
    local.removeWhere((x) => x.id == t.id);
    _save();
  }

  void addToPlaylist(String name, Track t) {
    final l = playlists.putIfAbsent(name, () => []);
    if (!l.any((x) => x.id == t.id)) l.add(t);
    _save();
  }

  void createPlaylist(String name) {
    playlists.putIfAbsent(name, () => []);
    _save();
  }

  void removeFromPlaylist(String name, Track t) {
    playlists[name]?.removeWhere((x) => x.id == t.id);
    _save();
  }

  void deletePlaylist(String name) {
    playlists.remove(name);
    _save();
  }
}

final app = AppState();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await app.init();
  runApp(const MusicBox());
}

class MusicBox extends StatelessWidget {
  const MusicBox({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'MusicBox',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple, brightness: Brightness.dark),
            useMaterial3: true),
        builder: (ctx, child) => Column(children: [
          Expanded(child: MediaQuery.removePadding(context: ctx, removeBottom: true, child: child!)),
          Material(child: SafeArea(top: false, child: const NowPlaying())),
        ]),
        home: const Home(),
      );
}

Future<String?> askText(BuildContext c, String title, {String initial = '', String? hint}) {
  final ctl = TextEditingController(text: initial);
  return showDialog<String>(
      context: c,
      builder: (ctx) => AlertDialog(
            title: Text(title),
            content: TextField(controller: ctl, autofocus: true, decoration: InputDecoration(hintText: hint)),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Скасувати')),
              FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text.trim()), child: const Text('OK')),
            ],
          ));
}

Future<void> keyDialog(BuildContext c) async {
  final k = await askText(c, 'YouTube API ключ',
      initial: app.apiKey, hint: 'Вставте ключ з Google Cloud Console');
  if (k != null) app.setKey(k);
}

Future<void> addToPlaylistDialog(BuildContext c, Track t) async {
  final name = await showDialog<String>(
      context: c,
      builder: (ctx) => SimpleDialog(title: const Text('Додати в плейлист'), children: [
            for (final n in app.playlists.keys)
              SimpleDialogOption(onPressed: () => Navigator.pop(ctx, n), child: Text(n)),
            SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, '\u0000new'), child: const Text('+ Новий плейлист')),
          ]));
  if (name == null) return;
  if (name == '\u0000new') {
    if (!c.mounted) return;
    final n = await askText(c, 'Назва плейлиста');
    if (n == null || n.isEmpty) return;
    app.addToPlaylist(n, t);
  } else {
    app.addToPlaylist(name, t);
  }
}

class TrackTile extends StatelessWidget {
  final Track t;
  final List<Track> queue;
  final VoidCallback? onRemove;
  const TrackTile(this.t, this.queue, {super.key, this.onRemove});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: app,
      builder: (c, _) => ListTile(
            selected: app.current?.id == t.id,
            leading: t.thumb != null
                ? ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Image.network(t.thumb!, width: 56, height: 56, fit: BoxFit.cover))
                : const CircleAvatar(child: Icon(Icons.music_note)),
            title: Text(t.title, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: Text(t.artist, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: PopupMenuButton<String>(
              onSelected: (v) {
                if (v == 'pl') addToPlaylistDialog(context, t);
                if (v == 'rm') onRemove?.call();
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'pl', child: Text('Додати в плейлист')),
                if (onRemove != null) const PopupMenuItem(value: 'rm', child: Text('Видалити')),
              ],
            ),
            onTap: () => app.play(t, queue),
          ));
}

class NowPlaying extends StatelessWidget {
  const NowPlaying({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: app,
      builder: (c, _) {
        final t = app.current;
        if (t == null) return const SizedBox.shrink();
        final ytOn = t.source == 'yt' && !app.isDesktop;
        return Column(mainAxisSize: MainAxisSize.min, children: [
          if (!app.isDesktop)
            Visibility(
                visible: ytOn,
                maintainState: true,
                child: SizedBox(height: 200, child: YoutubePlayer(controller: app.yt, aspectRatio: 16 / 9))),
          ListTile(
            dense: true,
            title: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(t.artist, maxLines: 1, overflow: TextOverflow.ellipsis),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(icon: const Icon(Icons.skip_previous), onPressed: app.prev),
              if (t.source == 'local')
                StreamBuilder<bool>(
                    stream: app.audio.playingStream,
                    builder: (c, s) => IconButton(
                        icon: Icon(s.data == true ? Icons.pause : Icons.play_arrow),
                        onPressed: () => s.data == true ? app.audio.pause() : app.audio.play())),
              IconButton(icon: const Icon(Icons.skip_next), onPressed: app.next),
            ]),
          ),
          if (t.source == 'local')
            StreamBuilder<Duration>(
                stream: app.audio.positionStream,
                builder: (c, s) {
                  final d = app.audio.duration?.inMilliseconds ?? 0;
                  final p = s.data?.inMilliseconds ?? 0;
                  return Slider(
                      value: d == 0 ? 0 : (p > d ? d : p).toDouble(),
                      max: d == 0 ? 1 : d.toDouble(),
                      onChanged: (v) => app.audio.seek(Duration(milliseconds: v.round())));
                }),
        ]);
      });
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int tab = 0;
  static const titles = ['Пошук', 'Моя музика', 'Плейлисти'];
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(titles[tab]), actions: [
          IconButton(icon: const Icon(Icons.key), tooltip: 'API ключ', onPressed: () => keyDialog(context)),
        ]),
        body: IndexedStack(index: tab, children: const [SearchPage(), LocalPage(), PlaylistsPage()]),
        bottomNavigationBar: NavigationBar(
          selectedIndex: tab,
          onDestinationSelected: (i) => setState(() => tab = i),
          destinations: const [
            NavigationDestination(icon: Icon(Icons.search), label: 'Пошук'),
            NavigationDestination(icon: Icon(Icons.library_music), label: 'Моя музика'),
            NavigationDestination(icon: Icon(Icons.queue_music), label: 'Плейлисти'),
          ],
        ),
      );
}

class SearchPage extends StatefulWidget {
  const SearchPage({super.key});
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final ctl = TextEditingController();
  List<Track> res = [];
  bool loading = false;
  String? err;

  Future<void> go() async {
    final q = ctl.text.trim();
    if (q.isEmpty) return;
    if (app.apiKey.isEmpty) {
      await keyDialog(context);
      if (app.apiKey.isEmpty) return;
    }
    setState(() {
      loading = true;
      err = null;
    });
    try {
      res = await app.search(q);
    } catch (e) {
      err = '$e';
    }
    if (mounted) setState(() => loading = false);
  }

  @override
  Widget build(BuildContext context) => Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            controller: ctl,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => go(),
            decoration: InputDecoration(
              hintText: 'Пошук треків на YouTube',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: IconButton(icon: const Icon(Icons.arrow_forward), onPressed: go),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(30)),
            ),
          ),
        ),
        if (loading) const LinearProgressIndicator(),
        if (err != null) Padding(padding: const EdgeInsets.all(12), child: Text(err!, style: const TextStyle(color: Colors.redAccent))),
        Expanded(child: ListView.builder(itemCount: res.length, itemBuilder: (c, i) => TrackTile(res[i], res))),
      ]);
}

class LocalPage extends StatelessWidget {
  const LocalPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.transparent,
        floatingActionButton: FloatingActionButton.extended(
            onPressed: app.addLocal, icon: const Icon(Icons.add), label: const Text('Додати файли')),
        body: ListenableBuilder(
            listenable: app,
            builder: (c, _) => app.local.isEmpty
                ? const Center(child: Text('Додайте музику з пристрою'))
                : ListView.builder(
                    padding: const EdgeInsets.only(bottom: 80),
                    itemCount: app.local.length,
                    itemBuilder: (c, i) =>
                        TrackTile(app.local[i], app.local, onRemove: () => app.removeLocal(app.local[i])))),
      );
}

class PlaylistsPage extends StatelessWidget {
  const PlaylistsPage({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.transparent,
        floatingActionButton: FloatingActionButton.extended(
            onPressed: () async {
              final n = await askText(context, 'Назва плейлиста');
              if (n != null && n.isNotEmpty) app.createPlaylist(n);
            },
            icon: const Icon(Icons.add),
            label: const Text('Новий плейлист')),
        body: ListenableBuilder(
            listenable: app,
            builder: (c, _) {
              final names = app.playlists.keys.toList();
              if (names.isEmpty) return const Center(child: Text('Плейлистів ще немає'));
              return ListView.builder(
                  padding: const EdgeInsets.only(bottom: 80),
                  itemCount: names.length,
                  itemBuilder: (c, i) => ListTile(
                        leading: const CircleAvatar(child: Icon(Icons.queue_music)),
                        title: Text(names[i]),
                        subtitle: Text('${app.playlists[names[i]]!.length} треків'),
                        trailing: IconButton(
                            icon: const Icon(Icons.delete_outline), onPressed: () => app.deletePlaylist(names[i])),
                        onTap: () => Navigator.push(
                            c, MaterialPageRoute(builder: (_) => PlaylistDetail(names[i]))),
                      ));
            }),
      );
}

class PlaylistDetail extends StatelessWidget {
  final String name;
  const PlaylistDetail(this.name, {super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(name)),
        body: ListenableBuilder(
            listenable: app,
            builder: (c, _) {
              final l = app.playlists[name] ?? [];
              if (l.isEmpty) return const Center(child: Text('Порожній плейлист'));
              return ListView.builder(
                  itemCount: l.length,
                  itemBuilder: (c, i) => TrackTile(l[i], l, onRemove: () => app.removeFromPlaylist(name, l[i])));
            }),
      );
}
