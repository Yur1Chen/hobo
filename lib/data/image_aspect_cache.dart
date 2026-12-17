/// 图片自然宽高比缓存。
///
/// 部分接口下发的图片不带 width/height，而看图页的 Hero 目标矩形从第一帧就需要
/// 真实比例；缩略图解码完成时把比例记下来，打开看图页时就不必退化成全屏矩形。
abstract final class ImageAspectCache {
  static const _maxEntries = 512;
  static final Map<String, double> _aspects = <String, double>{};

  /// 微博图同一张图的缩略图、卡片单图、原图使用不同尺寸目录和域名，按文件名
  /// 归一化（保留 query，避免带参数的图片链接互相串）；其它站点按完整 URL 区分。
  static String keyOf(String url) {
    final raw = url.trim();
    if (raw.isEmpty) return '';
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.host.isEmpty) return raw;
    final host = uri.host.toLowerCase();
    final isWeiboImage = host == 'sinaimg.cn' || host.endsWith('.sinaimg.cn');
    if (!isWeiboImage) {
      return uri.replace(fragment: '').toString();
    }
    final name = uri.pathSegments.isEmpty ? '' : uri.pathSegments.last;
    if (name.isEmpty) return uri.replace(fragment: '').toString();
    final dot = name.lastIndexOf('.');
    final base = dot > 0 ? name.substring(0, dot) : name;
    return uri.hasQuery ? '$base?${uri.query}' : base;
  }

  static double? aspectOf(String url) {
    final key = keyOf(url);
    if (key.isEmpty) return null;
    final aspect = _aspects[key];
    if (aspect == null || !aspect.isFinite || aspect <= 0) return null;
    return aspect;
  }

  static void remember(String url, int width, int height) {
    if (width <= 0 || height <= 0 || !width.isFinite || !height.isFinite) {
      return;
    }
    final key = keyOf(url);
    if (key.isEmpty) return;
    _aspects.remove(key);
    _aspects[key] = width / height;
    if (_aspects.length > _maxEntries) {
      _aspects.remove(_aspects.keys.first);
    }
  }

  static void clear() => _aspects.clear();
}
