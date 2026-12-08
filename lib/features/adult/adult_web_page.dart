import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// 真人内容页：内嵌浏览，不做逐站解析。
///
/// 为什么不做原生解析：真人站（MissAV / Supjav / JavDB）几乎全部挂在 Cloudflare
/// 后面，服务端直接请求只会拿到挑战页；能拿到 HTML 的站（如 JavBus）又只有磁力、
/// 没有在线播放。所以这里直接用 WebView 打开站点本身——验证由网页自己走完，
/// 播放交给站点自带的播放器，站点改版也不会让这里的代码失效。
class AdultWebPage extends StatefulWidget {
  const AdultWebPage({super.key});

  @override
  State<AdultWebPage> createState() => _AdultWebPageState();
}

class _AdultSite {
  const _AdultSite(this.label, this.url);
  final String label;
  final String url;
}

class _AdultWebPageState extends State<AdultWebPage> {
  static const _sites = <_AdultSite>[
    _AdultSite('麻豆', 'https://madou.club/'),
    _AdultSite('MissAV', 'https://missav.ws/'),
    _AdultSite('JavDB', 'https://javdb.com/'),
  ];

  static const _userAgent =
      'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  late final WebViewController _controller;
  final _address = TextEditingController();
  var _siteIndex = 0;
  var _progress = 0;
  var _loading = true;

  @override
  void initState() {
    super.initState();
    _address.text = _sites.first.url;
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF101014))
      ..setUserAgent(_userAgent)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (value) {
            if (!mounted) return;
            setState(() {
              _progress = value;
              _loading = value < 100;
            });
          },
          onPageStarted: (url) {
            if (!mounted) return;
            setState(() => _address.text = url);
          },
          onPageFinished: (url) {
            if (!mounted) return;
            setState(() {
              _address.text = url;
              _loading = false;
            });
          },
          onWebResourceError: (error) {
            if (!mounted) return;
            setState(() => _loading = false);
          },
        ),
      )
      ..loadRequest(Uri.parse(_sites.first.url));
  }

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  void _openSite(int index) {
    setState(() {
      _siteIndex = index;
      _loading = true;
    });
    _controller.loadRequest(Uri.parse(_sites[index].url));
  }

  void _submitAddress(String value) {
    final text = value.trim();
    if (text.isEmpty) return;
    final uri = Uri.tryParse(text.contains('://') ? text : 'https://$text');
    if (uri == null) return;
    _controller.loadRequest(uri);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: const Color(0xFF101014),
      appBar: AppBar(
        automaticallyImplyLeading: false,
        titleSpacing: 8,
        title: Row(
          children: [
            PopupMenuButton<int>(
              initialValue: _siteIndex,
              tooltip: '切换站点',
              onSelected: _openSite,
              itemBuilder: (context) => [
                for (var i = 0; i < _sites.length; i++)
                  PopupMenuItem(value: i, child: Text(_sites[i].label)),
              ],
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _sites[_siteIndex].label,
                      style: theme.textTheme.labelLarge,
                    ),
                    const Icon(Icons.arrow_drop_down, size: 18),
                  ],
                ),
              ),
            ),
            Expanded(
              child: Container(
                height: 34,
                margin: const EdgeInsets.symmetric(horizontal: 6),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(17),
                ),
                alignment: Alignment.centerLeft,
                child: TextField(
                  controller: _address,
                  textInputAction: TextInputAction.go,
                  style: theme.textTheme.bodySmall,
                  decoration: const InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    hintText: '输入网址',
                  ),
                  onSubmitted: _submitAddress,
                ),
              ),
            ),
            IconButton(
              tooltip: '刷新',
              icon: const Icon(Icons.refresh),
              onPressed: () => _controller.reload(),
            ),
          ],
        ),
        bottom: _loading
            ? PreferredSize(
                preferredSize: const Size.fromHeight(2),
                child: LinearProgressIndicator(
                  value: _progress <= 0 ? null : _progress / 100,
                  minHeight: 2,
                ),
              )
            : null,
      ),
      body: WebViewWidget(controller: _controller),
    );
  }
}
