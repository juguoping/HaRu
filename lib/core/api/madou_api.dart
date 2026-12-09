import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html_parser;

/// 麻豆社（madou.club）的原生数据源。
///
/// 站点结构：
///   首页/分页  https://madou.club/           https://madou.club/page/N
///   搜索      https://madou.club/?s=关键词
///   详情      https://madou.club/<slug>.html
/// 详情页正文里嵌播放器 iframe：
///   <iframe src=https://dash.madou.club/share/<videoId>>
/// 那个 share 页里用内联脚本拼播放地址：
///   var token = "<JWT>";  var m3u8 = '/videos/<videoId>/index.m3u8';
///   m3u8 = m3u8 + '?token=' + token
/// 反盗链只校验 parenturl 是否以 https://madou.club 开头，所以请求 dash 页时
/// 带上 Referer 即可。token 有效期只有 100 秒，播放地址必须在点播时现取。
class MadouApi {
  MadouApi({Dio? dio})
      : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 20),
              headers: const {
                'User-Agent':
                    'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 '
                    '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
                'Accept':
                    'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
              },
            ));

  final Dio _dio;

  static const _base = 'https://madou.club';
  static const _dash = 'https://dash.madou.club';

  /// 首页或第 [page] 页。页码从 1 开始。
  Future<List<MadouVideo>> loadHome({int page = 1}) {
    final url = page <= 1 ? '$_base/' : '$_base/page/$page';
    return _loadList(url);
  }

  Future<List<MadouVideo>> search(String keyword, {int page = 1}) {
    final q = Uri.encodeQueryComponent(keyword.trim());
    final url = page <= 1 ? '$_base/?s=$q' : '$_base/page/$page/?s=$q';
    return _loadList(url);
  }

  Future<List<MadouVideo>> _loadList(String url) async {
    final res = await _dio.get<String>(
      url,
      options: Options(responseType: ResponseType.plain),
    );
    final doc = html_parser.parse(res.data ?? '');
    final out = <MadouVideo>[];
    for (final node in doc.querySelectorAll('article.excerpt')) {
      final link = node.querySelector('a.thumbnail');
      final href = link?.attributes['href']?.trim();
      final title = node.querySelector('h2 a')?.text.trim() ??
          node.querySelector('h2')?.text.trim() ??
          '';
      if (href == null || href.isEmpty || title.isEmpty) continue;

      final img = node.querySelector('img.thumb') ?? node.querySelector('img');
      final cover = img?.attributes['data-src']?.trim() ??
          img?.attributes['src']?.trim() ??
          '';

      final like = node.querySelector('a.post-like span')?.text.trim() ?? '';
      final view = node.querySelector('span.post-view')?.text.trim() ?? '';
      final tag = node.querySelector('time.hot')?.text.trim() ?? '';

      out.add(MadouVideo(
        url: href,
        title: title,
        cover: _bigCover(cover),
        likeText: like,
        viewText: view.replaceAll('观看(', '').replaceAll(')', ''),
        tagText: tag,
      ));
    }
    return out;
  }

  /// 列表给的是 240x180 缩略图，站点没有更大尺寸（-720x540 是 404），
  /// 但去掉尺寸后缀就是原图，实测 200 / 135KB，比缩略图清晰得多。
  String _bigCover(String url) {
    if (url.isEmpty) return '';
    final m = RegExp(r'-\d+x\d+(\.[A-Za-z]+)$').firstMatch(url);
    if (m == null) return url;
    return url.replaceRange(m.start, m.end, m.group(1)!);
  }

  /// 详情：标题、封面、标签，以及播放用的 share id。
  Future<MadouDetail> loadDetail(String url) async {
    final res = await _dio.get<String>(
      url,
      options: Options(responseType: ResponseType.plain),
    );
    final body = res.data ?? '';
    final doc = html_parser.parse(body);

    final title = doc.querySelector('h1')?.text.trim() ??
        doc.querySelector('title')?.text.split('-').first.trim() ??
        '';
    final poster = doc.querySelector('video')?.attributes['poster']?.trim() ??
        (doc.querySelector('meta[property="og:image"]')?.attributes['content']?.trim() ?? '');

    final tags = <String>[];
    for (final a in doc.querySelectorAll('a')) {
      final t = a.text.trim();
      if (t.isEmpty || t.length > 12) continue;
      final href = a.attributes['href'] ?? '';
      if (href.contains('/tag/')) tags.add(t);
    }

    // iframe 的 src 在站点上是无引号写法，用正则兜底。
    final share = RegExp(r'share/([0-9a-f]{16,})').firstMatch(body)?.group(1);

    return MadouDetail(
      pageUrl: url,
      title: title,
      poster: poster,
      tags: tags.take(8).toList(),
      shareId: share,
    );
  }

  /// 取可直接播放的 m3u8（token 100 秒过期，必须现取）。
  Future<String?> resolveStream(String shareId) async {
    final res = await _dio.get<String>(
      '$_dash/share/$shareId',
      options: Options(
        responseType: ResponseType.plain,
        headers: const {'Referer': '$_base/'},
      ),
    );
    final body = res.data ?? '';
    final token = RegExp(r'var token\s*=\s*"([^"]+)"').firstMatch(body)?.group(1);
    final vid = RegExp(r'/videos/([0-9a-z]+)/index\.m3u8')
        .firstMatch(body)
        ?.group(1);
    if (vid == null) return null;
    final base = '$_dash/videos/$vid/index.m3u8';
    return token == null || token.isEmpty ? base : '$base?token=$token';
  }
}

class MadouVideo {
  const MadouVideo({
    required this.url,
    required this.title,
    required this.cover,
    this.likeText = '',
    this.viewText = '',
    this.tagText = '',
  });

  final String url;
  final String title;
  final String cover;
  final String likeText;
  final String viewText;
  final String tagText;
}

class MadouDetail {
  const MadouDetail({
    required this.pageUrl,
    required this.title,
    required this.poster,
    required this.tags,
    required this.shareId,
  });

  final String pageUrl;
  final String title;
  final String poster;
  final List<String> tags;
  final String? shareId;
}
