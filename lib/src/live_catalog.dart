import 'dart:async';
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'account_state.dart';
import 'account_ui.dart';
import 'api.dart';
import 'auth.dart';
import 'data.dart';
import 'design.dart';
import 'detail.dart';
import 'home.dart';
import 'home_video_pool.dart';
import 'localization.dart';
import 'library_guest.dart';
import 'library.dart';
import 'live_player.dart';
import 'poster.dart';
export 'auth.dart' show requireAccount;
export 'live_category.dart';

DramaInfo remoteDrama(Json d) => DramaInfo(
  serverId: integer(d['id']),
  title: string(d['name']),
  image: string(d['cover']),
  description: string(d['workIntroduction']),
  preview: string(d['previewVideo']),
  genre: objects(d['genres']).map((g) => string(g['genre'])).join(' · '),
);

class ApiView extends StatefulWidget {
  const ApiView({
    super.key,
    required this.load,
    required this.builder,
    this.placeholder,
    this.cachePath,
  });
  final Widget? placeholder;
  final String? cachePath;
  final Future<dynamic> Function(SkitApi api) load;
  final Widget Function(dynamic value, VoidCallback refresh) builder;
  @override
  State<ApiView> createState() => _ApiViewState();
}

class _ApiViewState extends State<ApiView> {
  Future<dynamic>? pending;
  String? identity;
  String identityFor(SkitApi api) => widget.cachePath == null
      ? '${api.token}:${api.language}:${api.catalogRevision}'
      : api.catalogIdentity(widget.cachePath!);
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final api = AccountScope.of(context).api!;
    final next = identityFor(api);
    if (pending == null || identity != next) {
      identity = next;
      pending = widget.load(api);
    }
  }

  @override
  void didUpdateWidget(covariant ApiView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final api = AccountScope.of(context).api!;
    final next = identityFor(api);
    if (identity != next) {
      identity = next;
      pending = widget.load(api);
    }
  }

  void refresh() => setState(() {
    pending = widget.load(AccountScope.of(context).api!);
  });
  @override
  Widget build(BuildContext context) => FutureBuilder<dynamic>(
    future: pending,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return snapshot.hasData
            ? widget.builder(snapshot.data, refresh)
            : widget.placeholder ??
                  const Center(
                    child: CircularProgressIndicator(strokeWidth: 2),
                  );
      }
      if (snapshot.hasError) {
        return widget.placeholder ??
            ApiProblem('${snapshot.error}', retry: refresh);
      }
      return widget.builder(snapshot.data, refresh);
    },
  );
}

class ApiProblem extends StatelessWidget {
  const ApiProblem(this.message, {super.key, this.retry});
  final String message;
  final VoidCallback? retry;
  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            englishApiMessage(message),
            textAlign: TextAlign.center,
            style: type(13, color: accountMuted, height: 1.5),
          ),
          if (retry != null)
            TextButton(
              onPressed: retry,
              child: Text(tr(context, 'Retry', '重试')),
            ),
        ],
      ),
    ),
  );
}

Future<Json?> _lastWatched(AccountStore store, int? skitId) async {
  final scope = store.historyScope;
  if (scope == null || skitId == null) return null;
  await store.watchHistory.load(scope);
  if (scope != store.historyScope) return null;
  return store.watchHistory
      .rows(scope)
      .where(
        (row) =>
            integer(row['skitId']) == skitId && integer(row['dramaId']) > 0,
      )
      .firstOrNull;
}

Duration _resumePosition(Json? saved) =>
    saved == null || saved['completed'] == true
    ? Duration.zero
    : Duration(milliseconds: integer(saved['positionMs']));

bool _recentlyFree(Json? saved) {
  if (saved?['wasFree'] != true) return false;
  final at = DateTime.tryParse(string(saved?['watchedAt']));
  if (at == null) return false;
  final age = DateTime.now().difference(at);
  return !age.isNegative && age < const Duration(minutes: 30);
}

class PreviewSource {
  PreviewSource(
    this.skitId,
    this.id,
    this.uri,
    this.identity, {
    this.resume,
    Stopwatch? age,
  }) : age = age ?? (Stopwatch()..start());
  final int skitId, id;
  final Uri uri;
  final String identity;
  final ({String scope, Json episode})? resume;
  final Stopwatch age;

  bool matches(SkitApi api, int? skit, int episode) =>
      skitId == skit &&
      id == episode &&
      age.elapsed < const Duration(seconds: 15) &&
      identity == api.catalogIdentity('skit/dramaList');
}

class LiveHome extends StatefulWidget {
  const LiveHome({
    super.key,
    required this.active,
    required this.openDetail,
    this.openPreview,
    required this.openSearch,
  });
  final bool active;
  final ValueChanged<DramaInfo> openDetail;
  final void Function(DramaInfo, PreviewSource)? openPreview;
  final VoidCallback openSearch;
  @override
  State<LiveHome> createState() => _LiveHomeState();
}

class _LiveHomeState extends State<LiveHome> {
  final _links = <String, PreviewSource>{};
  HomeVideoPool? _starting;
  String? _startingKey, _startingIdentity;
  bool _waitingForFeed = true;
  PreviewSource? _resume;
  Timer? _resumeTimer;
  String? filter;
  int previewRequest = 0;
  ({int dramaId, String? session})? preview;

  String _videoKey(int skit, int episode, int user) => '$skit/$episode/$user';

  @override
  void initState() {
    super.initState();
    if (widget.active) {
      final account = context
          .getInheritedWidgetOfExactType<AccountScope>()!
          .notifier!;
      _prepareFirstPreview(account).ignore();
    }
  }

  // Race a fresh authorization against the public feed. Keep the decoder paused
  // and off screen until the feed confirms the episode and the current session.
  Future<void> _prepareFirstPreview(AccountStore account) async {
    final api = account.api!;
    if (api.peekCachedGet('skit/show') != null) return;
    final hint = await api.startupPreview;
    if (hint == null || !mounted || !_waitingForFeed || !widget.active) return;
    final cover = string(hint['cover']);
    if (cover.isNotEmpty) {
      precacheImage(NetworkImage(cover), context, onError: (_, _) {}).ignore();
    }
    if (account.restoring) await account.prepareSession();
    if (!mounted || !_waitingForFeed || !widget.active) return;
    final skit = integer(hint['skitId']), id = integer(hint['dramaId']);
    final key = _videoKey(skit, id, account.user?.id ?? 0);
    _startingKey = key;
    _startingIdentity = api.catalogIdentity('skit/dramaList');
    _starting = HomeVideoPool()
      ..resolveSource = ((_, cancelled) => _resolve(api, key, hint, cancelled))
      ..configure([key], {});
  }

  void _discardPreview() {
    if (_starting == null) return;
    _links.remove(_startingKey);
    _starting?.dispose();
    _starting = null;
  }

  @override
  void didUpdateWidget(covariant LiveHome oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active) _discardPreview();
  }

  Future<Uri> _resolve(
    SkitApi api,
    String source,
    Json entry,
    Future<void> cancelled,
  ) async {
    final skit = integer(entry['skitId']);
    final id = integer(entry['dramaId']);
    final identity = api.catalogIdentity('skit/dramaList');
    _links.remove(source);
    final uri = await api.playbackUri(skit, id, cancelled: cancelled);
    if (mounted &&
        widget.active &&
        widget.openPreview != null &&
        identity == api.catalogIdentity('skit/dramaList') &&
        integer(entry['needPay']) == 0 &&
        integer(entry['isLogin']) == 0) {
      if (_links.length >= 3) _links.remove(_links.keys.first);
      _links[source] = PreviewSource(skit, id, uri, identity);
    }
    return uri;
  }

  @override
  void dispose() {
    _discardPreview();
    _resumeTimer?.cancel();
    super.dispose();
  }

  // Only prepare metadata for a settled, recently watched title. The home
  // video keeps its decoder and all media bandwidth until detail opens.
  Future<void> _prepareResume(AccountStore store, int skit, int request) async {
    final api = store.api!;
    final scope = store.historyScope;
    final identity = api.catalogIdentity('skit/dramaList');
    bool current() =>
        mounted &&
        widget.active &&
        request == previewRequest &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
        ModalRoute.of(context)?.isCurrent == true &&
        store.historyScope == scope &&
        api.catalogIdentity('skit/dramaList') == identity;
    if (scope == null || !current()) return;
    try {
      final saved = await _lastWatched(store, skit);
      if (!current() ||
          !_recentlyFree(saved) ||
          _resumePosition(saved) <= Duration.zero) {
        return;
      }
      final id = integer(saved!['dramaId']);
      final user = store.user?.id ?? 0;
      final rows = await api.episodeList(skit, user);
      final row = rows.where((e) => integer(e['id']) == id).firstOrNull;
      if (!current() || row == null || !FirstEpisode.free(row, skit)) return;
      // A preview of the same episode already has a short-lived authorization.
      final link = _links[_videoKey(skit, id, user)];
      final existing = link != null && link.matches(api, skit, id)
          ? link
          : null;
      final uri = existing?.uri ?? await api.playbackUri(skit, id);
      if (!current()) return;
      _resume = PreviewSource(
        skit,
        id,
        uri,
        identity,
        age: existing?.age,
        resume: (scope: scope, episode: row),
      );
    } catch (_) {
      // Opening detail will retry through the normal authorization path.
    }
  }

  Future<void> checkPreview(Json entry) async {
    final request = ++previewRequest;
    _resumeTimer?.cancel();
    _resume = null;
    final account = AccountScope.of(context);
    if (!kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android &&
        widget.openPreview != null &&
        integer(entry['isLogin']) != 1) {
      _resumeTimer = Timer(
        const Duration(milliseconds: 650),
        () => _prepareResume(account, integer(entry['skitId']), request),
      );
    }
    final id = integer(entry['dramaId']);
    final missing = string(entry['dramaSerie']).trim().isEmpty;
    final lookup = missing && id > 0 && entry['isLogin'] == null;
    if (!lookup && integer(entry['isLogin']) != 1) return;
    final api = account.api!;
    bool current() =>
        mounted &&
        widget.active &&
        request == previewRequest &&
        ModalRoute.of(context)?.isCurrent == true;

    await account.initialize();
    if (!current()) return;
    // Public recommendations can omit both the URL and the access flags.
    Future<Json?> episode() async {
      final session = api.token;
      final rows = await api.episodeList(
        integer(entry['skitId']),
        account.user?.id ?? 0,
      );
      if (session != api.token) return null;
      return rows.where((row) => integer(row['id']) == id).firstOrNull;
    }

    try {
      Json? row;
      if (lookup) {
        row = await episode();
        if (row == null) return;
      }
      if (!mounted || !current()) return;
      if (integer((row ?? entry)['isLogin']) == 1 && !account.signedIn) {
        await showLoginDrawer(context);
        if (!current() || !account.signedIn) return;
        row = null;
      }
      if (!missing || id <= 0) return;
      row ??= await episode();
      if (!current() || row == null) return;
      if (integer(row['needPay']) == 1 && integer(row['isUnlocked']) != 1) {
        return;
      }
      setState(() => preview = (dramaId: id, session: api.token));
    } on ApiException catch (e) {
      if (e.code == 401 && mounted && current() && !account.signedIn) {
        await showLoginDrawer(context);
      }
    }
  }

  @override
  Widget build(BuildContext context) => ApiView(
    cachePath: 'skit/show',
    load: (api) async {
      try {
        return await api.cachedGet('skit/show');
      } catch (_) {
        _discardPreview();
        rethrow;
      } finally {
        _waitingForFeed = false;
      }
    },
    builder: (data, refresh) {
      final tabs =
          objects(object(data)['tabs'])
              .where((v) => v['status'] == null || integer(v['status']) == 1)
              .toList()
            ..sort((a, b) => integer(a['sort']).compareTo(integer(b['sort'])));
      final labels = tabs.map((v) => string(v['tabName'])).toList();
      final tab =
          tabs.where((v) => v['tabName'] == filter).firstOrNull ??
          tabs.firstOrNull;
      final selected = string(tab?['tabName']);
      final entries = objects(
        tab?['dramas'],
      ).where((v) => integer(v['skitId']) > 0).toList();
      if (entries.isEmpty) {
        _discardPreview();
        return AccountFrame(
          title: 'Reel Max',
          back: false,
          tabPage: true,
          children: [
            if (labels.isNotEmpty)
              AccountSegments(
                labels: labels,
                selected: labels.indexOf(selected),
                onChanged: (i) => setState(() => filter = labels[i]),
              ),
            ApiProblem(
              tr(context, 'No videos available yet.', '暂无可播放内容。'),
              retry: () {
                AccountScope.of(
                  context,
                ).api!.invalidateCatalog(includePublic: true);
                refresh();
              },
            ),
          ],
        );
      }
      final account = AccountScope.of(context);
      final api = account.api!;
      // Keep the decoder keyed by episode, even when its CDN address changes.
      String video(Json entry) {
        final id = integer(entry['dramaId']);
        final skitId = integer(entry['skitId']);
        if (id <= 0 || skitId <= 0) return '';
        if (integer(entry['isLogin']) == 1 && !account.signedIn) return '';
        if (integer(entry['needPay']) == 1 &&
            integer(entry['isUnlocked']) != 1) {
          return '';
        }
        if (entry['isLogin'] == null &&
            string(entry['dramaSerie']).trim().isEmpty &&
            preview != (dramaId: id, session: api.token)) {
          return '';
        }
        return _videoKey(skitId, id, account.user?.id ?? 0);
      }

      return HomePage(
        key: ValueKey(selected),
        takePreview: () {
          if (!widget.active ||
              _startingKey != video(entries.first) ||
              integer(entries.first['needPay']) != 0 ||
              integer(entries.first['isLogin']) != 0 ||
              _startingIdentity != api.catalogIdentity('skit/dramaList')) {
            _discardPreview();
          }
          final pool = _starting;
          _starting = null;
          return pool;
        },
        onLoginRequired: () async {
          if (mounted &&
              widget.active &&
              !account.signedIn &&
              ModalRoute.of(context)?.isCurrent == true) {
            await showLoginDrawer(context);
          }
        },
        active: widget.active,
        openDetail: (drama) {
          _resumeTimer?.cancel();
          final prepared = _resume;
          _resume = null;
          if (prepared != null &&
              widget.openPreview != null &&
              prepared.resume?.scope == account.historyScope &&
              prepared.matches(api, drama.serverId, prepared.id)) {
            widget.openPreview!(drama, prepared);
            return;
          }
          final entry = entries
              .where((e) => integer(e['skitId']) == drama.serverId)
              .firstOrNull;
          final link = entry == null ? null : _links.remove(video(entry));
          if (link != null &&
              widget.openPreview != null &&
              link.matches(api, drama.serverId, integer(entry!['dramaId']))) {
            widget.openPreview!(drama, link);
          } else {
            widget.openDetail(drama);
          }
        },
        openSearch: widget.openSearch,
        onFeatureVisible: (index) => checkPreview(entries[index]),
        resolveSource: (source, cancelled) async {
          final entry = entries.firstWhere((e) => video(e) == source);
          final uri = await _resolve(api, source, entry, cancelled);
          if (mounted &&
              entry == entries.first &&
              tab == tabs.first &&
              integer(entry['needPay']) == 0 &&
              integer(entry['isLogin']) == 0) {
            api
                .rememberPreview(
                  integer(entry['skitId']),
                  integer(entry['dramaId']),
                  string(entry['cover']),
                )
                .ignore();
          }
          return uri;
        },
        selectedFilter: selected,
        filters: labels,
        onFilter: (v) => setState(() => filter = v),
        items: entries
            .map(
              (d) => Feature(
                string(d['skitName']),
                objects(
                  d['skitGenres'],
                ).map((e) => string(e['genre'])).join(' · '),
                '',
                string(d['skitDescription']),
                string(d['cover']),
                video(d),
                serverId: integer(d['skitId']),
              ),
            )
            .toList(),
      );
    },
  );
}

class _RemoteLibraryDrama extends Drama {
  factory _RemoteLibraryDrama(Json entry) => _RemoteLibraryDrama._(
    entry.containsKey('skit') ? object(entry['skit']) : entry,
  );
  _RemoteLibraryDrama._(Json skit)
    : data = remoteDrama(skit),
      super(
        '${integer(skit['id'])}',
        string(skit['cover']),
        description: string(skit['workIntroduction']),
        favorites: string(skit['likeTimes'] ?? skit['likeCount'] ?? 0),
        readers: string(skit['collectTimes'] ?? 0),
      );
  final DramaInfo data;
  @override
  String get title => data.title;
  @override
  String get genre => data.genre;
  @override
  DramaInfo get detail => data;
}

class _HistoryLibraryDrama extends Drama {
  _HistoryLibraryDrama(this.row)
    : super('${integer(row['skitId'])}', string(row['cover']));
  final Json row;
  @override
  String get title => string(row['skitName']);
  @override
  String get genre => string(row['genre']);
  @override
  double get progress => row['completed'] == true
      ? 1
      : integer(row['durationMs']) > 0
      ? (integer(row['positionMs']) / integer(row['durationMs']))
            .clamp(0, 1)
            .toDouble()
      : 0;
  @override
  String get episodeTitle {
    final number = RegExp(
      r'\d+',
    ).firstMatch(string(row['episodeTitle']))?.group(0);
    return number == null ? 'Episode' : 'Episode $number';
  }

  @override
  String? get viewed {
    final watchedAt = DateTime.tryParse(string(row['watchedAt']));
    if (watchedAt == null) return null;
    final elapsed = DateTime.now().difference(watchedAt);
    if (elapsed.inMinutes < 1) return 'Last viewed just now';
    final (count, unit) = elapsed.inDays > 0
        ? (elapsed.inDays, 'day')
        : elapsed.inHours > 0
        ? (elapsed.inHours, 'hour')
        : (elapsed.inMinutes, 'minute');
    return 'Last viewed $count $unit${count == 1 ? '' : 's'} ago';
  }

  @override
  DramaInfo get detail => DramaInfo(
    serverId: integer(row['skitId']),
    title: title,
    image: image,
    genre: genre,
  );
}

class LiveListPage extends StatefulWidget {
  const LiveListPage({
    super.key,
    required this.title,
    required this.path,
    required this.openDetail,
    this.openPoster,
    this.query = const {},
    this.search = false,
    this.library = false,
    this.historyRequest = 0,
  });
  final String title, path;
  final Json query;
  final bool search, library;
  final int historyRequest;
  final ValueChanged<DramaInfo> openDetail;
  final OpenPoster? openPoster;
  @override
  State<LiveListPage> createState() => _LiveListPageState();
}

class _LiveListPageState extends State<LiveListPage> {
  final input = TextEditingController();
  Timer? debounce;
  int page = 0, generation = 0, tab = 0;
  bool busy = false, more = true;
  String? error, identity;
  final entries = <Json>[];
  // Keep only the previous first page visible during a tab refresh.
  final _previews = <int, List<Json>>{};
  String? deletingId;
  @override
  void initState() {
    super.initState();
    if (widget.library && widget.historyRequest > 0) tab = 2;
  }

  String get path => widget.library
      ? (tab == 0 ? 'skit/myCollectList' : 'skit/myLikeList')
      : widget.path;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncList();
  }

  @override
  void didUpdateWidget(covariant LiveListPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final history =
        widget.library && widget.historyRequest != oldWidget.historyRequest;
    if (history) tab = 2;
    _syncList(force: history);
  }

  void _syncList({bool force = false}) {
    final store = AccountScope.of(context);
    final api = store.api!;
    final next =
        '${api.token}:${api.language}:${api.catalogRevision}:${widget.library ? store.historyScope : ''}';
    if (identity == next && !force) return;
    if (identity != next) _previews.clear();
    identity = next;
    load(reset: true);
  }

  Future<void> load({bool reset = false, bool afterDelete = false}) async {
    if (busy && !reset) return;
    final attempt = ++generation;
    if (reset) {
      page = 0;
      if (!afterDelete) {
        entries.clear();
        deletingId = null;
      }
      more = true;
    }
    if (widget.library && tab == 2) {
      setState(() {
        busy = true;
        error = null;
        more = false;
      });
      final store = AccountScope.of(context);
      await store.prepareSession();
      final scope = store.historyScope;
      if (scope != null) await store.watchHistory.load(scope);
      if (mounted && attempt == generation) setState(() => busy = false);
      return;
    }
    if (widget.library && !AccountScope.of(context).signedIn) {
      setState(() {
        busy = false;
        error = null;
        more = false;
      });
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final data = await AccountScope.of(context).api!.get(path, {
        ...widget.query,
        'page': page + 1,
        'pageSize': 20,
        if (widget.search) 'keyword': input.text.trim(),
      });
      if (!mounted || attempt != generation) return;
      final rows = objects(data);
      setState(() {
        if (widget.library && page == 0) {
          _previews[tab] = rows.take(20).toList();
        }
        if (afterDelete) entries.clear();
        entries.addAll(rows);
        page++;
        more = data is Map && data['pages'] != null
            ? page < integer(data['pages'])
            : rows.length >= 20;
      });
    } catch (e) {
      if (mounted && attempt == generation) {
        setState(() {
          if (afterDelete) entries.clear();
          error = englishApiMessage('$e');
        });
      }
    } finally {
      if (mounted && attempt == generation) {
        setState(() {
          busy = false;
          if (afterDelete) deletingId = null;
        });
      }
    }
  }

  Future<void> removeItem(String key) async {
    final id = int.tryParse(key);
    if (busy || id == null || id <= 0) return;
    final store = AccountScope.of(context);
    final scope = store.historyScope;
    if (tab == 2 && scope == null) return;
    final attempt = generation;
    _previews.remove(tab);
    setState(() {
      deletingId = key;
      busy = true;
      error = null;
    });
    try {
      if (tab == 2) {
        // History notifies listeners before the local write completes.
        entries.addAll(store.watchHistory.rows(scope!));
        await store.watchHistory.remove(scope, id);
        return;
      }
      await store.api!.removeLibraryItem(
        id,
        store.user?.id ?? 0,
        liked: tab == 1,
      );
      if (!mounted || generation != attempt) return;
      await load(reset: true, afterDelete: true);
    } catch (e) {
      if (mounted && generation == attempt) error = englishApiMessage('$e');
    } finally {
      if (mounted && generation == attempt) {
        setState(() {
          if (tab == 2) entries.clear();
          deletingId = null;
          busy = false;
        });
      }
    }
  }

  @override
  void dispose() {
    debounce?.cancel();
    input.dispose();
    generation++;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final store = AccountScope.of(context);
    void changeLibraryTab(int value) {
      setState(() => tab = value);
      load(reset: true);
    }

    if (widget.library) {
      return AnimatedBuilder(
        animation: store.watchHistory,
        builder: (context, _) {
          if (tab == 2) {
            final scope = store.historyScope;
            final rows = deletingId != null
                ? entries
                : scope == null
                ? <Json>[]
                : store.watchHistory.rows(scope);
            return LibraryPage(
              entries: rows.map(_HistoryLibraryDrama.new).toList(),
              labels: const ['History', 'Collect', 'Liked'],
              selectedTab: 0,
              historyMode: true,
              busy: busy,
              deletingId: deletingId,
              onTabChanged: deletingId != null
                  ? null
                  : (value) => changeLibraryTab(const [2, 0, 1][value]),
              onRemove: removeItem,
              openDetail: (drama) {
                final row = rows.firstWhere(
                  (row) => integer(row['skitId']) == drama.serverId,
                );
                Navigator.of(context).push(
                  reelRoute(
                    LivePlayer(
                      skit: drama,
                      initialDramaId: integer(row['dramaId']),
                      initialPosition: row['completed'] == true
                          ? Duration.zero
                          : Duration(milliseconds: integer(row['positionMs'])),
                    ),
                    player: true,
                  ),
                );
              },
              status: busy
                  ? const Center(
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : null,
            );
          }
          final visible = busy && entries.isEmpty
              ? _previews[tab] ?? entries
              : entries;
          return LibraryPage(
            entries: store.signedIn
                ? visible.map(_RemoteLibraryDrama.new).toList()
                : const [],
            labels: const ['History', 'Collect', 'Liked'],
            selectedTab: tab + 1,
            busy: busy,
            deletingId: deletingId,
            onTabChanged: deletingId != null
                ? null
                : (value) => changeLibraryTab(const [2, 0, 1][value]),
            onRemove: removeItem,
            openDetail: widget.openDetail,
            openPoster: widget.openPoster,
            status: !store.signedIn
                ? LibraryGuest(
                    liked: tab == 1,
                    onSignIn: () async {
                      if (await requireAccount(context) && mounted) {
                        load(reset: true);
                      }
                    },
                  )
                : LibraryStatus(
                    loading: busy,
                    liked: tab == 1,
                    error: error,
                    retry: () => load(reset: true),
                  ),
            footer: entries.isEmpty
                ? null
                : Column(
                    children: [
                      if (error != null)
                        ApiProblem(error!, retry: () => load(reset: true)),
                      if (busy && deletingId == null)
                        const Center(
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      if (!busy && more)
                        TextButton(
                          onPressed: load,
                          child: const Text('Load more'),
                        ),
                    ],
                  ),
          );
        },
      );
    }

    return AccountFrame(
      title: widget.title,
      back: !widget.library,
      tabPage: widget.library,
      children: [
        if (widget.search)
          SizedBox(
            height: 56,
            child: TextField(
              key: const ValueKey('live-search-input'),
              controller: input,
              style: type(16, weight: 500, spacing: -.24),
              cursorColor: ink,
              textInputAction: TextInputAction.search,
              textAlignVertical: TextAlignVertical.center,
              decoration: InputDecoration(
                hintText: tr(context, 'Search titles', '搜索剧名'),
                hintStyle: type(16, weight: 450, color: accountMuted),
                filled: true,
                fillColor: const Color(0xff1c2220),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 17,
                ),
                prefixIcon: const Icon(
                  Icons.search,
                  size: 22,
                  color: accountMuted,
                ),
                prefixIconConstraints: const BoxConstraints(minWidth: 48),
                suffixIcon: input.text.isEmpty
                    ? null
                    : IconButton(
                        key: const ValueKey('live-search-clear'),
                        tooltip: 'Clear search',
                        icon: const Icon(
                          Icons.cancel,
                          size: 20,
                          color: accountMuted,
                        ),
                        onPressed: () {
                          debounce?.cancel();
                          input.clear();
                          load(reset: true);
                        },
                      ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(17),
                  borderSide: const BorderSide(color: Color(0x18ffffff)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(17),
                  borderSide: const BorderSide(color: Color(0x18ffffff)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(17),
                  borderSide: const BorderSide(color: Color(0x60ffffff)),
                ),
              ),
              onChanged: (_) {
                setState(() {});
                debounce?.cancel();
                debounce = Timer(
                  const Duration(milliseconds: 350),
                  () => load(reset: true),
                );
              },
              onSubmitted: (_) {
                debounce?.cancel();
                load(reset: true);
              },
            ),
          ),

        const SizedBox(height: 18),
        for (final (index, entry) in entries.indexed)
          Builder(
            builder: (context) {
              final d = remoteDrama(
                entry.containsKey('skit') ? object(entry['skit']) : entry,
              );
              final poster = PosterLink(
                context,
                d,
                ('search', index),
                openDetail: widget.openDetail,
                openPoster: widget.openPoster,
                radius: 12,
              );
              return Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Pressable(
                  onTap: poster.open,
                  child: Row(
                    children: [
                      poster.wrap(
                        Art(
                          d.image,
                          width: 84,
                          height: 116,
                          radius: 12,
                          previewFromCache: true,
                        ),
                      ),
                      const SizedBox(width: 15),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(d.title, style: type(17, weight: 600)),
                            const SizedBox(height: 8),
                            Text(d.genre, style: type(12, color: accountMuted)),
                            const SizedBox(height: 8),
                            Text(
                              d.description,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: type(11, color: accountMuted),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        if (error != null)
          ApiProblem(error!, retry: () => load(reset: page == 0)),
        if (busy)
          if (widget.search)
            _SearchSkeleton(
              rows: entries.isEmpty
                  ? (MediaQuery.sizeOf(context).height / 134).ceil()
                  : 2,
            )
          else
            const Center(child: CircularProgressIndicator(strokeWidth: 2)),
        if (!busy && error == null && entries.isEmpty)
          ApiProblem(tr(context, 'No results yet.', '暂无内容。')),
        if (!busy && more && entries.isNotEmpty)
          TextButton(
            onPressed: load,
            child: Text(tr(context, 'Load more', '加载更多')),
          ),
      ],
    );
  }
}

class _SearchSkeleton extends StatefulWidget {
  const _SearchSkeleton({required this.rows});
  final int rows;

  @override
  State<_SearchSkeleton> createState() => _SearchSkeletonState();
}

class _SearchSkeletonState extends State<_SearchSkeleton>
    with SingleTickerProviderStateMixin {
  late final pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 950),
    lowerBound: .55,
    value: 1,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      pulse.value = 1;
    } else if (!pulse.isAnimating) {
      pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    pulse.dispose();
    super.dispose();
  }

  Widget bar(double width, double height, {bool bright = false}) =>
      FractionallySizedBox(
        widthFactor: width,
        child: Container(
          height: height,
          decoration: BoxDecoration(
            color: bright ? const Color(0x24ffffff) : const Color(0x14ffffff),
            borderRadius: BorderRadius.circular(6),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => Semantics(
    key: const ValueKey('search-skeleton'),
    label: tr(context, 'Loading search results', '正在加载搜索结果'),
    child: FadeTransition(
      opacity: pulse,
      child: Column(
        children: [
          for (var i = 0; i < widget.rows; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: Row(
                children: [
                  Container(
                    width: 84,
                    height: 116,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0x22ffffff), Color(0x10ffffff)],
                      ),
                    ),
                  ),
                  const SizedBox(width: 15),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        bar(i.isEven ? .82 : .66, 16, bright: true),
                        const SizedBox(height: 12),
                        bar(.38, 11),
                        const SizedBox(height: 14),
                        bar(1, 10),
                        const SizedBox(height: 6),
                        bar(i.isEven ? .65 : .8, 10),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  );
}

String _detailImage(dynamic value) {
  final uri = Uri.tryParse(string(value).trim());
  return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty
      ? uri.toString()
      : '';
}

class LiveDetail extends StatefulWidget {
  const LiveDetail({
    super.key,
    required this.drama,
    this.posterTag,
    this.preview,
  });
  final PreviewSource? preview;
  final Object? posterTag;
  final DramaInfo drama;
  @override
  State<LiveDetail> createState() => _LiveDetailState();
}

class _LiveDetailState extends State<LiveDetail> with WidgetsBindingObserver {
  FirstEpisode? _first;
  Future<void>? _closingPlayer;
  int _revision = 0;
  bool _played = false;
  (SkitApi, String?, String, int?)? _recommendationScope;
  int _recommendationRequest = 0;
  List<DramaInfo> _recommendations = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncRecommendations();
  }

  @override
  void didUpdateWidget(LiveDetail oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncRecommendations();
  }

  Future<void> _syncRecommendations() async {
    final api = AccountScope.of(context).api!;
    final id = widget.drama.serverId;
    // Episode changes and catalog invalidations do not change the series.
    final scope = (api, api.token, api.language, id);
    if (scope == _recommendationScope) return;
    _recommendationScope = scope;
    final request = ++_recommendationRequest;
    _recommendations = const [];
    if (id == null || id <= 0) return;
    try {
      final data = await api.get('skit/v2/guessLike', {
        'itemType': 2,
        'itemKey': '$id',
        'language': api.language,
        if (api.channelId.isNotEmpty) 'channelId': api.channelId,
        'limit': 6,
      });
      if (!mounted || request != _recommendationRequest || data is! List) {
        return;
      }
      final cards = <DramaInfo>[];
      final seen = {id};
      for (final row in objects(data)) {
        // This route opens ordinary short dramas by their numeric series ID.
        if (row['itemType'] != 2) continue;
        final key = int.tryParse(string(row['itemKey']));
        final title = string(row['title']).trim();
        if (key == null || key <= 0 || title.isEmpty || !seen.add(key)) {
          continue;
        }
        final tags = row['tags'];
        cards.add(
          DramaInfo(
            serverId: key,
            title: title,
            image: _detailImage(row['cover']),
            preview: '',
            genre: tags is List
                ? tags
                      .whereType<String>()
                      .map((s) => s.trim())
                      .where((s) => s.isNotEmpty)
                      .take(2)
                      .join(' · ')
                : '',
          ),
        );
        if (cards.length == 6) break;
      }
      if (cards.isNotEmpty) setState(() => _recommendations = cards);
    } on Exception {
      // An unavailable recommendation list must not block playback.
    }
  }

  void _openRecommendation(DramaInfo drama, [Object? tag]) {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    _discard();
    Navigator.of(context).push(
      reelRoute(
        LiveDetail(drama: drama, posterTag: tag),
        sharedPoster: tag != null,
        detail: true,
        reduced: MediaQuery.disableAnimationsOf(context),
      ),
    );
  }

  void _discard() {
    _revision++;
    _first?.dispose();
    _first = null;
  }

  @override
  void didHaveMemoryPressure() => _discard();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _discard();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _discard();
    super.dispose();
  }

  Future<dynamic> _load(SkitApi api) async {
    _discard();
    final revision = _revision;
    final skitId = widget.drama.serverId;
    final store = AccountScope.of(context);
    final userId = store.user?.id ?? 0;
    final identity = api.catalogIdentity('skit/detail');
    final canWarm =
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android &&
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
        ModalRoute.of(context)?.isCurrent == true &&
        skitId != null &&
        skitId > 0;
    // Overlap the two reads. A cached detail can never grant playback by itself.
    final list = canWarm
        ? api.episodeList(skitId, userId).catchError((_) => <Json>[])
        : null;
    // The live list can load during the pop animation. Read the saved position
    // only once the outgoing player has saved it and released its decoder.
    if (_closingPlayer != null) {
      await _closingPlayer;
      if (!mounted || revision != _revision) return null;
    }
    final saved = canWarm ? await _lastWatched(store, skitId) : null;
    final savedId = saved == null ? null : integer(saved['dramaId']);
    if (!mounted || identity != api.catalogIdentity('skit/detail')) return null;
    final detail = api.cachedGet('skit/detail', {
      'id': skitId,
      'userId': userId,
      if (api.channelId.isNotEmpty) 'channelId': api.channelId,
    });
    final position = _resumePosition(saved);
    var link = revision == 1 ? widget.preview : null;
    final resume = link?.resume;
    if (resume != null &&
        (resume.scope != store.historyScope ||
            savedId != link?.id ||
            !_recentlyFree(saved) ||
            position <= Duration.zero)) {
      link = null;
    }
    final earlyId = savedId ?? link?.id;
    if (canWarm &&
        revision == _revision &&
        earlyId != null &&
        (position > Duration.zero ||
            (link != null && link.matches(api, skitId, earlyId)))) {
      // History identifies the target. FirstEpisode still checks the live list.
      _first = FirstEpisode(
        api,
        skitId,
        earlyId,
        list!,
        preview: link,
        allowEarlyAuthorization: _recentlyFree(saved),
        initialPosition: position,
      );
    }
    final data = await detail;
    if (canWarm &&
        (!_played || position > Duration.zero) &&
        mounted &&
        revision == _revision &&
        ModalRoute.of(context)?.isCurrent == true &&
        identity == api.catalogIdentity('skit/detail')) {
      final episodes = objects(object(data)['dramas']);
      final target = savedId == null
          ? episodes.firstOrNull
          : episodes.where((e) => integer(e['id']) == savedId).firstOrNull;
      if (target != null) {
        final id = integer(target['id']);
        final free = FirstEpisode.free(target, skitId);
        if (_first != null && (_first!.id != id || !free)) _discard();
        if (free) {
          _first ??= FirstEpisode(
            api,
            skitId,
            id,
            list!,
            initialPosition: position,
          );
        }
      }
    }
    return data;
  }

  @override
  Widget build(BuildContext context) => ApiView(
    key: ValueKey(widget.drama.serverId),
    placeholder: _page(context, const {}, () {}),
    load: _load,
    builder: (value, refresh) => _page(context, object(value), refresh),
  );

  Widget _page(BuildContext context, Json data, VoidCallback refresh) {
    final original = widget.drama;
    String field(String key, String fallback) =>
        string(data[key]).isEmpty ? fallback : string(data[key]);
    final genres = objects(
      data['genres'],
    ).map((g) => string(g['genre'])).join(' · ');
    final episodes = objects(data['dramas']);
    final cast = <CastMember>[];
    if (data['itemType'] == null || integer(data['itemType']) == 2) {
      for (final actor in objects(data['actors'])) {
        final name = string(actor['name']).trim();
        if (name.isEmpty) continue;
        cast.add((
          name: name,
          image: _detailImage(actor['avatar']),
          roleName: string(actor['roleName']).trim(),
        ));
      }
    }
    final drama = DramaInfo(
      serverId: original.serverId,
      title: field('name', original.title),
      image: original.image.isNotEmpty ? original.image : field('cover', ''),
      description: field('workIntroduction', original.description),
      genre: genres.isEmpty ? original.genre : genres,
      preview: field('previewVideo', original.preview),
      posterScale: original.posterScale,
    );
    return DetailPage(
      posterTag: widget.posterTag,
      drama: drama,
      cast: cast,
      recommendations: _recommendations,
      onRecommendation: _openRecommendation,
      onRecommendationPoster: _openRecommendation,
      initialLiked: integer(data['isLiked']) == 1,
      likeCount: integer(data['likeCount'] ?? data['likeTimes']),
      score: string(data['score']).isEmpty ? null : string(data['score']),
      onRated: refresh,
      remoteEpisodes: episodes.isEmpty ? null : episodes,
      onLiked: (_) {},
      toggleLike: (value) async {
        if (!await requireAccount(context)) return false;
        if (!context.mounted) return false;
        await AccountScope.of(context).api!.post('skit/like', {
          'skitId': drama.serverId,
          'status': value ? 1 : 0,
        });
        return true;
      },
      playEpisode: (selection) async {
        final saved = selection == null
            ? await _lastWatched(AccountScope.of(context), drama.serverId)
            : null;
        if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) {
          return;
        }
        _played = true;
        final savedId = saved == null ? null : integer(saved['dramaId']);
        final index =
            selection ??
            (savedId == null
                ? 0
                : episodes.indexWhere((e) => integer(e['id']) == savedId));
        final episode = index >= 0 && index < episodes.length
            ? episodes[index]
            : null;
        final id = savedId ?? (episode == null ? null : integer(episode['id']));
        final position = _resumePosition(saved);
        final first =
            (id == null ? index == 0 : _first?.id == id) &&
                _first?.initialPosition == position &&
                _first?.valid == true
            ? _first
            : null;
        if (first != null) _first = null;
        _discard();
        final route = reelRoute(
          LivePlayer(
            skit: drama,
            initialIndex: index < 0 ? 0 : index,
            initialDramaId: id,
            initialPosition: position,
            allowEarlyAuthorization:
                episode != null && FirstEpisode.free(episode, drama.serverId!),
            firstEpisode: first,
          ),
          player: true,
        );
        await Navigator.of(context).push(route);
        if (mounted &&
            context.mounted &&
            ModalRoute.of(context)?.isCurrent == true) {
          _closingPlayer = route.completed;
          refresh();
          await route.completed;
          if (_closingPlayer == route.completed) _closingPlayer = null;
        }
      },
    );
  }
}
