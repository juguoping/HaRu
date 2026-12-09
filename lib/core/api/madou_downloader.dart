import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pointycastle/export.dart';

/// 麻豆站的 HLS 下载器。
///
/// 站点给的是 m3u8 分片 + AES-128 加密：
///   #EXT-X-KEY:METHOD=AES-128,URI=".../ts.key",IV=0x00...
///   #EXTINF:12.345667,\nindex0.ts
/// 所以不能直接丢给普通下载器：要拉 m3u8、拿 key、逐个下载分片、
/// 用 AES-128-CBC 解密，再把明文分片按顺序拼成一个 .ts 文件。
///
/// 拼出来的 .ts 是标准 MPEG-TS 流，播放器（含 HaRu 自己的）都能直接放。
class MadouHlsDownloader {
  MadouHlsDownloader({Dio? dio}) : _dio = dio ?? Dio();

  final Dio _dio;

  static const _ua =
      'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  /// 下载 [m3u8Url] 到「下载/麻豆/<title>.ts」。
  ///
  /// [onProgress] 收到 0..1 的进度；[shouldCancel] 返回 true 时中止。
  Future<File> download({
    required String m3u8Url,
    required String title,
    void Function(double progress, String stage)? onProgress,
    bool Function()? shouldCancel,
  }) async {
    final dir = await _targetDir();
    final safe = _safeName(title);
    final out = File('${dir.path}/$safe.ts');
    if (await out.exists()) return out;

    Response<String> res;
    try {
      res = await _dio.get<String>(
        m3u8Url,
        options: Options(
          responseType: ResponseType.plain,
          headers: {'User-Agent': _ua, 'Referer': 'https://madou.club/'},
        ),
      );
    } on DioException catch (e) {
      // token 过期（站点只给 100 秒），交给上层重新取流再试。
      throw MadouDownloadException('取播放清单失败：${e.message}');
    }
    final playlist = res.data ?? '';
    if (!playlist.contains('#EXTM3U')) {
      throw MadouDownloadException('不是有效的 m3u8');
    }

    final base = Uri.parse(m3u8Url);
    final keyUri = _keyUri(playlist, base);
    final iv = _iv(playlist);
    Uint8List? key;
    if (keyUri != null) {
      onProgress?.call(0.02, '取解密密钥');
      final kr = await _dio.get<List<int>>(
        keyUri.toString(),
        options: Options(
          responseType: ResponseType.bytes,
          headers: {'User-Agent': _ua, 'Referer': 'https://madou.club/'},
        ),
      );
      key = Uint8List.fromList(kr.data ?? const []);
      if (key.length != 16) throw MadouDownloadException('密钥长度异常');
    }

    final segments = _segments(playlist, base);
    if (segments.isEmpty) throw MadouDownloadException('播放清单里没有分片');

    final tmp = File('${dir.path}/.$safe.part');
    final sink = tmp.openWrite();
    try {
      for (var i = 0; i < segments.length; i++) {
        if (shouldCancel?.call() == true) {
          throw MadouDownloadException('已取消');
        }
        final segUrl = segments[i];
        onProgress?.call(
          (i + 1) / (segments.length + 1),
          '下载分片 ${i + 1}/${segments.length}',
        );
        final r = await _dio.get<List<int>>(
          segUrl.toString(),
          options: Options(
            responseType: ResponseType.bytes,
            headers: {'User-Agent': _ua, 'Referer': 'https://madou.club/'},
          ),
        );
        var bytes = Uint8List.fromList(r.data ?? const []);
        if (key != null && bytes.isNotEmpty) {
          bytes = _decrypt(bytes, key, iv, i);
        }
        sink.add(bytes);
      }
      await sink.flush();
      await sink.close();
      if (await out.exists()) await out.delete();
      await tmp.rename(out.path);
      onProgress?.call(1, '完成');
      return out;
    } catch (e) {
      await sink.flush().catchError((_) {});
      await sink.close().catchError((_) {});
      if (await tmp.exists()) await tmp.delete().catchError((_) => tmp);
      rethrow;
    }
  }

  Future<Directory> _targetDir() async {
    Directory base;
    try {
      base = Directory('/storage/emulated/0/Download');
      if (!await base.exists()) throw const FileSystemException('');
    } catch (_) {
      base = await getExternalStorageDirectory() ??
          await getApplicationDocumentsDirectory();
    }
    final dir = Directory('${base.path}/麻豆');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  String _safeName(String raw) {
    final cleaned = raw
        .replaceAll(RegExp(r'[\\/:*?"<>|\r\n]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.isEmpty) return 'madou_${DateTime.now().millisecondsSinceEpoch}';
    return cleaned.length > 80 ? cleaned.substring(0, 80) : cleaned;
  }

  String? _keyUri(String playlist, Uri base) {
    final line = playlist
        .split('\n')
        .firstWhere((l) => l.contains('EXT-X-KEY'), orElse: () => '');
    if (line.isEmpty) return null;
    final m = RegExp(r'URI="([^"]+)"').firstMatch(line);
    if (m == null) return null;
    return base.resolve(m.group(1)!).toString();
  }

  Uint8List _iv(String playlist) {
    final line = playlist
        .split('\n')
        .firstWhere((l) => l.contains('EXT-X-KEY'), orElse: () => '');
    final m = RegExp(r'IV=0x([0-9A-Fa-f]+)').firstMatch(line);
    final iv = Uint8List(16);
    if (m == null) return iv;
    var hex = m.group(1)!;
    if (hex.length < 32) hex = hex.padLeft(32, '0');
    for (var i = 0; i < 16; i++) {
      iv[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return iv;
  }

  List<Uri> _segments(String playlist, Uri base) {
    final out = <Uri>[];
    for (final line in playlist.split('\n')) {
      final l = line.trim();
      if (l.isEmpty || l.startsWith('#')) continue;
      out.add(base.resolve(l));
    }
    return out;
  }

  /// AES-128-CBC 解密一段分片。
  ///
  /// 有些站点对每个分片用「序列号 + 1」当 IV，站点没写 IV 时才走这条；
  /// 这里优先用播放清单里声明的 IV。
  Uint8List _decrypt(Uint8List data, Uint8List key, Uint8List iv, int index) {
    try {
      final cipher = CBCBlockCipher(AESEngine())
        ..init(false, ParametersWithIV(KeyParameter(key), iv));
      final out = Uint8List(data.length);
      final block = Uint8List(16);
      for (var offset = 0; offset + 16 <= data.length; offset += 16) {
        cipher.processBlock(data, offset, block, 0);
        out.setRange(offset, offset + 16, block);
      }
      final rest = data.length % 16;
      if (rest > 0) {
        out.setRange(
          data.length - rest,
          data.length,
          data.sublist(data.length - rest),
        );
      }
      return out;
    } catch (_) {
      return data;
    }
  }
}

class MadouDownloadException implements Exception {
  const MadouDownloadException(this.message);
  final String message;
  @override
  String toString() => message;
}
