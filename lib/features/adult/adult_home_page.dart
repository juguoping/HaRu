import 'package:better_player_plus/better_player_plus.dart';
import 'package:flutter/material.dart';

import '../../core/api/madou_api.dart';
import '../../core/api/madou_downloader.dart';
import 'adult_web_page.dart';

/// 真人内容页（原生）。
///
/// 列表、搜索、详情都是原生渲染；只有站点防不住的时候才退回 [AdultWebPage]
/// 那种内嵌浏览。播放走 m3u8（AES-128 HLS），地址在点播时现取——站点给的
/// token 只有 100 秒有效期。
class AdultHomePage extends StatefulWidget {
  const AdultHomePage({super.key});

  @override
  State<AdultHomePage> createState() => _AdultHomePageState();
}

class _AdultHomePageState extends State<AdultHomePage> {
  final _api = MadouApi();
  final _scroll = ScrollController();
  final _search = TextEditingController();

  final _videos = <MadouVideo>[];
  var _page = 0;
  var _loading = false;
  var _hasMore = true;
  String? _error;
  String _keyword = '';

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _loadMore();
  }

  @override
  void dispose() {
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    if (pos.pixels > pos.maxScrollExtent - 600) _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loading || !_hasMore) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final next = _page + 1;
      final items = _keyword.isEmpty
          ? await _api.loadHome(page: next)
          : await _api.search(_keyword, page: next);
      if (!mounted) return;
      setState(() {
        _page = next;
        _videos.addAll(items);
        _hasMore = items.length >= 8;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _loading = false;
        _hasMore = false;
      });
    }
  }

  Future<void> _reload([String? keyword]) async {
    setState(() {
      _videos.clear();
      _page = 0;
      _hasMore = true;
      _error = null;
      _keyword = (keyword ?? _keyword).trim();
    });
    await _loadMore();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 12,
        title: TextField(
          controller: _search,
          textInputAction: TextInputAction.search,
          decoration: const InputDecoration(
            isDense: true,
            border: InputBorder.none,
            hintText: '搜索片名、演员、番号',
          ),
          onSubmitted: (v) => _reload(v),
        ),
        actions: [
          IconButton(
            tooltip: '内嵌浏览',
            icon: const Icon(Icons.public),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const AdultWebPage()),
            ),
          ),
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh),
            onPressed: () => _reload(),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => _reload(),
        child: _buildBody(theme),
      ),
    );
  }

  Widget _buildBody(ThemeData theme) {
    if (_videos.isEmpty) {
      if (_loading) {
        return const Center(child: CircularProgressIndicator());
      }
      return ListView(
        children: [
          const SizedBox(height: 120),
          Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Text(
                _error ?? '没有内容，下拉刷新或换个关键词',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
            ),
          ),
        ],
      );
    }
    return GridView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 24),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 12,
        crossAxisSpacing: 10,
        childAspectRatio: 0.72,
      ),
      itemCount: _videos.length + (_loading ? 1 : 0),
      itemBuilder: (context, index) {
        if (index >= _videos.length) {
          return const Center(child: CircularProgressIndicator());
        }
        final video = _videos[index];
        return _VideoCard(
          video: video,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => MadouDetailPage(api: _api, video: video),
            ),
          ),
        );
      },
    );
  }
}

class _VideoCard extends StatelessWidget {
  const _VideoCard({required this.video, required this.onTap});

  final MadouVideo video;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (video.cover.isNotEmpty)
                    Image.network(
                      video.cover,
                      fit: BoxFit.cover,
                      errorBuilder: (context, error, stack) => Container(
                        color: theme.colorScheme.surfaceContainerHighest,
                        child: const Icon(Icons.movie_outlined, size: 28),
                      ),
                    )
                  else
                    Container(color: theme.colorScheme.surfaceContainerHighest),
                  if (video.tagText.isNotEmpty)
                    Positioned(
                      left: 6,
                      top: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          video.tagText,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            video.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              if (video.viewText.isNotEmpty)
                Text(
                  video.viewText,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              const Spacer(),
              if (video.likeText.isNotEmpty)
                Text(
                  '♥ ${video.likeText}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 详情 + 播放。
class MadouDetailPage extends StatefulWidget {
  const MadouDetailPage({super.key, required this.api, required this.video});

  final MadouApi api;
  final MadouVideo video;

  @override
  State<MadouDetailPage> createState() => _MadouDetailPageState();
}

class _MadouDetailPageState extends State<MadouDetailPage> {
  MadouDetail? _detail;
  String? _error;
  BetterPlayerController? _player;
  final _downloader = MadouHlsDownloader();
  double? _dlProgress;
  String _dlStage = '';
  bool _dlBusy = false;
  String? _dlSavedPath;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _player?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final detail = await widget.api.loadDetail(widget.video.url);
      if (!mounted) return;
      setState(() => _detail = detail);
      if (detail.shareId != null) await _play(detail.shareId!);
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _play(String shareId) async {
    try {
      final url = await widget.api.resolveStream(shareId);
      if (url == null || !mounted) return;
      final controller = BetterPlayerController(
        const BetterPlayerConfiguration(
          autoPlay: true,
          aspectRatio: 16 / 9,
          controlsConfiguration: BetterPlayerControlsConfiguration(
            enablePlaybackSpeed: false,
            enableSubtitles: false,
          ),
        ),
        betterPlayerDataSource: BetterPlayerDataSource(
          BetterPlayerDataSourceType.network,
          url,
          videoFormat: BetterPlayerVideoFormat.hls,
          headers: const {'Referer': 'https://madou.club/'},
        ),
      );
      setState(() {
        _player?.dispose();
        _player = controller;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _download() async {
    final detail = _detail;
    if (detail == null || detail.shareId == null || _dlBusy) return;
    setState(() {
      _dlBusy = true;
      _dlProgress = 0;
      _dlStage = '准备中';
      _error = null;
      _dlSavedPath = null;
    });
    try {
      final url = await widget.api.resolveStream(detail.shareId!);
      if (url == null) throw const MadouDownloadException('取不到播放地址');
      final file = await _downloader.download(
        m3u8Url: url,
        title: detail.title,
        onProgress: (p, stage) {
          if (!mounted) return;
          setState(() {
            _dlProgress = p;
            _dlStage = stage;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _dlBusy = false;
        _dlProgress = 1;
        _dlStage = '已保存';
        _dlSavedPath = file.path;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _dlBusy = false;
        _dlProgress = null;
        _dlStage = '';
        _error = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final detail = _detail;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          detail?.title ?? widget.video.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          IconButton(
            tooltip: _dlBusy ? '下载中' : '下载',
            icon: _dlBusy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.download_outlined),
            onPressed: _dlBusy ? null : _download,
          ),
          if (detail?.shareId != null)
            IconButton(
              tooltip: '重新取流',
              icon: const Icon(Icons.refresh),
              onPressed: () => _play(detail!.shareId!),
            ),
          IconButton(
            tooltip: '网页打开',
            icon: const Icon(Icons.public),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const AdultWebPage()),
            ),
          ),
        ],
      ),
      body: ListView(
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: _player == null
                ? Container(
                    color: Colors.black,
                    alignment: Alignment.center,
                    child: const CircularProgressIndicator(),
                  )
                : BetterPlayer(controller: _player!),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  detail?.title ?? widget.video.title,
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                if (detail != null && detail.tags.isNotEmpty)
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final tag in detail.tags)
                        Chip(
                          label: Text(tag),
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                    ],
                  ),
                if (_dlProgress != null) ...[
                  const SizedBox(height: 12),
                  LinearProgressIndicator(
                    value: _dlProgress == 1 ? 1 : _dlProgress,
                    minHeight: 4,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _dlSavedPath != null
                        ? '已保存：$_dlSavedPath'
                        : '$_dlStage  ${(_dlProgress! * 100).toStringAsFixed(0)}%',
                    style: theme.textTheme.labelSmall,
                  ),
                ],
                const SizedBox(height: 12),
                if (_error != null)
                  Text(
                    _error!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
