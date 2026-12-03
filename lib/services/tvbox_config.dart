import 'dart:convert';

import 'jar_bridge.dart';

/// TVBox/CSP 配置解析（步 1：配置生态）。
///
/// 行为参考＝渔老 WebHTV（FongMi 系）源码与开发文档的配置协议：
/// 站点 type 语义（0 XML / 1 JSON / 2 JSON 兼容 / 3 Spider /
/// 4 HTTP+Base64 ext）、相对引用按配置地址解析（其 Decoder.fix
/// 对 ./ 与 ../ 的处理）、多仓 `urls`、lives 与 parses 段形态。
/// 代码为本线自写，不搬其 Java 实现。
///
/// 本文件只负责「解析成规格」，登记与消费在 SourceRegistry
/// （展开进站源登记表）与 LiveSubscriptionStore（直播段接入）。
enum TvboxSiteKind { jar, api, py, xbpq, js }

class TvboxSiteSpec {
  const TvboxSiteSpec({
    required this.key,
    required this.name,
    required this.kind,
    this.className = '',
    this.jarUrl = '',
    this.md5 = '',
    this.ext = '',
    this.apiUrl = '',
    this.type = 0,
    this.hidden = false,
  });

  final String key;
  final String name;
  final TvboxSiteKind kind;
  final String className;
  final String jarUrl;
  final String md5;
  final String ext;
  final String apiUrl;

  /// 配置里的站点 type（0–4，缺省 0）。仅作登记参考：本线按
  /// api 形态分流消费（接口站统一走 MacCMS 首页抓取），type
  /// 原值随登记带下去，方便后续按 type 细分消费时不用重解析。
  final int type;

  /// 配置 hide=1：FongMi 语义是列表不展示。本线登记保留但
  /// 默认停用，用户可在站源管理手动启用（登记不丢弃）。
  final bool hidden;
}

/// 直播段一条（lives 数组元素）。三种形态：
/// - [url] 是播放列表地址（m3u/txt/JSON 文本）→ 接订阅店；
/// - [inlineText] 非空（配置内嵌 groups 分组）→ 已转成 TXT
///   播放列表文本，接订阅店本地导入；
/// - [api] 非空（Spider 直播）→ 本线暂无直播 Spider 运行时，
///   只登记不接入（原因随登记带下去）。
class TvboxLiveSpec {
  const TvboxLiveSpec({
    required this.name,
    this.type = 0,
    this.url = '',
    this.api = '',
    this.epg = '',
    this.logo = '',
    this.ua = '',
    this.inlineText = '',
  });

  final String name;
  final int type;
  final String url;
  final String api;
  final String epg;
  final String logo;
  final String ua;
  final String inlineText;
}

/// 解析段一条（parses 数组元素）。本线暂无解析线消费面，
/// 解析结果只登记在配置父条目上（名称/类型/地址），不丢弃。
class TvboxParseSpec {
  const TvboxParseSpec({required this.name, this.type = 0, this.url = ''});

  final String name;

  /// 0 Web 嗅探 / 1 JSON / 2 JAR Json 扩展 / 3 JAR Mix 扩展 /
  /// 4 聚合（FongMi 口径）。
  final int type;
  final String url;
}

/// 多仓（depot）一条：顶层 `urls` 数组元素，指向子配置。
class TvboxDepotEntry {
  const TvboxDepotEntry({required this.name, required this.url});

  final String name;
  final String url;
}

class TvboxConfigParse {
  const TvboxConfigParse({
    required this.sites,
    required this.skipped,
    this.lives = const [],
    this.parses = const [],
    this.depot = const [],
    this.otherSegments = const {},
  });

  final List<TvboxSiteSpec> sites;
  final List<String> skipped;
  final List<TvboxLiveSpec> lives;
  final List<TvboxParseSpec> parses;

  /// 非空＝这是一份多仓配置（顶层 urls），sites/lives 一般为
  /// 空，子配置逐仓另行导入。
  final List<TvboxDepotEntry> depot;

  /// 其余顶层段的在场计数（rules/ads/flags/doh/hosts/proxy/
  /// headers/wallpaper/home/logo/notice）：本线暂无对应消费
  /// 面，只登记在场不丢弃，键为段名、值为条数（字符串段记 1）。
  final Map<String, int> otherSegments;
}

({String url, String md5}) parseSpiderRef(String raw) {
  var url = '';
  var md5 = '';
  final md5Pattern = RegExp(r'^[0-9a-fA-F]{32}$');
  for (final part in raw.split(';')) {
    final trimmed = part.trim();
    if (trimmed.isEmpty) continue;
    if (md5Pattern.hasMatch(trimmed)) {
      md5 = trimmed.toLowerCase();
    } else if (url.isEmpty) {
      url = trimmed;
    }
  }
  return (url: url, md5: md5);
}

String homepageOfApi(String api) {
  final marker = api.indexOf('api.php');
  if (marker > 0) {
    final base = api.substring(0, marker);
    return base.endsWith('/') ? base : '$base/';
  }
  return api;
}

/// 相对引用按配置地址解析（对 WebHTV Decoder.fix 的行为对齐：
/// 配置文本里的 ./ ../ 引用以配置所在目录为基准转绝对地址）。
/// 只处理「像路径」的引用：带 ./ ../ 前缀、含 / 的相对路径、
/// 或以常见文件后缀结尾的裸文件名；纯令牌类 ext（无路径特征）
/// 原样返回，不许被拼成假地址。已是绝对地址（带 scheme）或
/// csp_ 类名时原样返回。baseUrl 为空（本地文件）时原样返回。
String resolveTvboxRef(String baseUrl, String ref) {
  final value = ref.trim();
  if (value.isEmpty || baseUrl.isEmpty) return value;
  if (value.contains('://') || value.startsWith('csp_')) return value;
  final pathLike =
      value.startsWith('./') ||
      value.startsWith('../') ||
      value.startsWith('/') ||
      value.contains('/') ||
      RegExp(
        r'\.(jar|js|py|json|txt|m3u8?|xml)$',
        caseSensitive: false,
      ).hasMatch(value.split('?').first.split('#').first);
  if (!pathLike) return value;
  try {
    return Uri.parse(baseUrl).resolve(value).toString();
  } catch (_) {
    return value;
  }
}

String _extString(dynamic ext) {
  if (ext is String) return ext;
  if (ext is Map) return jsonEncode(ext);
  return '';
}

String _slug(String key, int index) {
  final slug = key
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  return slug.isEmpty ? 'site_$index' : slug;
}

int _intOf(dynamic value) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim()) ?? 0;
  return 0;
}

/// JSON 直播 groups 分组转 TXT 播放列表文本（本线订阅店的
/// parseTxtList 形态：`分组,#genre#` 行 + `频道名,地址` 行，
/// 同频道多地址用 # 连接——与 FongMi 文档的 TXT 约定一致）。
/// 转不动（无任何频道）返回空串。
String tvboxLiveGroupsToTxt(List<dynamic> groups) {
  final buffer = StringBuffer();
  for (final group in groups) {
    if (group is! Map) continue;
    final groupName = (group['name'] as String? ?? '').trim();
    final channels = group['channel'];
    if (channels is! List) continue;
    final lines = <String>[];
    for (final channel in channels) {
      if (channel is! Map) continue;
      final name = (channel['name'] as String? ?? '').trim();
      final urls = <String>[
        for (final url in channel['urls'] as List? ?? const [])
          if (url is String && url.trim().isNotEmpty) url.trim(),
      ];
      if (name.isEmpty || urls.isEmpty) continue;
      lines.add('$name,${urls.join('#')}');
    }
    if (lines.isEmpty) continue;
    buffer.writeln('${groupName.isEmpty ? '未分组' : groupName},#genre#');
    for (final line in lines) {
      buffer.writeln(line);
    }
  }
  return buffer.toString();
}

/// 配置文本解码：先严格 JSON；失败再走宽松路（剥 // 与
/// /* */ 注释、剥对象/数组尾逗号，均按字符串内外状态扫，
/// 不误伤字符串内容）。公开配置里带注释的形态真实存在，
/// FongMi 的 Gson 路对注释同样不容忍——宽松路是本线增强，
/// 不是它的行为。两路都失败抛 FormatException（原始原因）。
dynamic decodeTvboxConfigText(String text) {
  var source = text.trim();
  if (source.startsWith('\uFEFF')) source = source.substring(1).trim();
  if (source.isEmpty) {
    throw const FormatException('内容为空');
  }
  try {
    return jsonDecode(source);
  } on FormatException {
    return jsonDecode(_lenientJson(source));
  }
}

/// 宽松化处理：字符串外剥注释与尾逗号，字符串内原样保留。
String _lenientJson(String source) {
  final out = StringBuffer();
  var inString = false;
  var escaped = false;
  var i = 0;
  while (i < source.length) {
    final char = source[i];
    if (inString) {
      out.write(char);
      if (escaped) {
        escaped = false;
      } else if (char == '\\') {
        escaped = true;
      } else if (char == '"') {
        inString = false;
      }
      i++;
      continue;
    }
    if (char == '"') {
      inString = true;
      out.write(char);
      i++;
      continue;
    }
    if (char == '/' && i + 1 < source.length) {
      final next = source[i + 1];
      if (next == '/') {
        while (i < source.length && source[i] != '\n') {
          i++;
        }
        continue;
      }
      if (next == '*') {
        i += 2;
        while (i + 1 < source.length &&
            !(source[i] == '*' && source[i + 1] == '/')) {
          i++;
        }
        i += 2;
        continue;
      }
    }
    if (char == ',') {
      // 尾逗号：逗号后（跳过空白）紧跟 } 或 ] 时丢弃逗号。
      var j = i + 1;
      while (j < source.length && ' \t\r\n'.contains(source[j])) {
        j++;
      }
      if (j < source.length && (source[j] == '}' || source[j] == ']')) {
        i++;
        continue;
      }
    }
    out.write(char);
    i++;
  }
  return out.toString();
}

TvboxConfigParse parseTvboxConfig(dynamic decoded, {String baseUrl = ''}) {
  final sites = <TvboxSiteSpec>[];
  final skipped = <String>[];
  final lives = <TvboxLiveSpec>[];
  final parses = <TvboxParseSpec>[];
  final depot = <TvboxDepotEntry>[];
  final otherSegments = <String, int>{};
  if (decoded is Map<String, dynamic>) {
    // 多仓：顶层 urls 指向子配置（FongMi checkJson 同口径：
    // 见 urls 即按仓处理，不再看本层 sites）。
    final urls = decoded['urls'];
    if (urls is List) {
      for (final item in urls) {
        if (item is! Map) continue;
        final url = resolveTvboxRef(
          baseUrl,
          (item['url'] as String? ?? '').trim(),
        );
        if (url.isEmpty) continue;
        depot.add(
          TvboxDepotEntry(
            name: (item['name'] as String? ?? '').trim(),
            url: url,
          ),
        );
      }
      if (depot.isNotEmpty) {
        return TvboxConfigParse(sites: const [], skipped: const [], depot: depot);
      }
    }
    for (final segment in const [
      'rules',
      'ads',
      'flags',
      'doh',
      'hosts',
      'proxy',
      'headers',
    ]) {
      final value = decoded[segment];
      if (value is List && value.isNotEmpty) {
        otherSegments[segment] = value.length;
      }
    }
    for (final segment in const ['wallpaper', 'home', 'logo', 'notice']) {
      final value = decoded[segment];
      if (value is String && value.trim().isNotEmpty) {
        otherSegments[segment] = 1;
      }
    }
    final rawParses = decoded['parses'];
    if (rawParses is List) {
      for (final item in rawParses) {
        if (item is! Map) continue;
        final name = (item['name'] as String? ?? '').trim();
        if (name.isEmpty) continue;
        parses.add(
          TvboxParseSpec(
            name: name,
            type: _intOf(item['type']),
            url: resolveTvboxRef(
              baseUrl,
              (item['url'] as String? ?? '').trim(),
            ),
          ),
        );
      }
    }
    final rawLives = decoded['lives'];
    if (rawLives is List) {
      for (final item in rawLives) {
        if (item is! Map) continue;
        final groups = item['groups'];
        final rawName = (item['name'] as String? ?? '').trim();
        lives.add(
          TvboxLiveSpec(
            name: rawName.isEmpty ? '未命名直播' : rawName,
            type: _intOf(item['type']),
            url: resolveTvboxRef(
              baseUrl,
              (item['url'] as String? ?? '').trim(),
            ),
            api: (item['api'] as String? ?? '').trim(),
            epg: (item['epg'] as String? ?? '').trim(),
            logo: (item['logo'] as String? ?? '').trim(),
            ua: (item['ua'] as String? ?? '').trim(),
            inlineText: groups is List ? tvboxLiveGroupsToTxt(groups) : '',
          ),
        );
      }
    }
  }
  List<dynamic>? rows;
  var configSpider = (url: '', md5: '');
  if (decoded is Map<String, dynamic>) {
    final spider = decoded['spider'];
    if (spider is String && spider.trim().isNotEmpty) {
      final ref = parseSpiderRef(spider);
      configSpider = (url: resolveTvboxRef(baseUrl, ref.url), md5: ref.md5);
    }
    final raw = decoded['sites'];
    if (raw is List) rows = raw;
  } else if (decoded is List) {
    rows = decoded;
  }
  if (rows == null) {
    return TvboxConfigParse(
      sites: sites,
      skipped: skipped,
      lives: lives,
      parses: parses,
      otherSegments: otherSegments,
    );
  }
  for (var i = 0; i < rows.length; i++) {
    final entry = rows[i];
    if (entry is! Map<String, dynamic>) continue;
    final key = (entry['key'] as String? ?? '').trim();
    final name = (entry['name'] as String? ?? '').trim();
    final rawApi = (entry['api'] as String? ?? '').trim();
    final type = _intOf(entry['type']);
    final hidden = _intOf(entry['hide']) == 1;
    final display = name.isEmpty ? key : name;
    if (rawApi.isEmpty) {
      skipped.add('$display：缺少 api，已跳过');
      continue;
    }
    final api = rawApi.startsWith('csp_')
        ? rawApi
        : resolveTvboxRef(baseUrl, rawApi);
    var ext = _extString(entry['ext']);
    if (ext.isNotEmpty && !ext.startsWith('{') && !ext.startsWith('[')) {
      ext = resolveTvboxRef(baseUrl, ext);
    }
    if (api == 'csp_XBPQ') {
      sites.add(
        TvboxSiteSpec(
          key: _slug(key.isEmpty ? name : key, i),
          name: display,
          kind: TvboxSiteKind.xbpq,
          ext: ext,
          type: type,
          hidden: hidden,
        ),
      );
      continue;
    }
    if (api.startsWith('csp_')) {
      final jarRaw = entry['jar'];
      final ref = jarRaw != null
          ? parseSpiderRef(jarRaw.toString())
          : configSpider;
      final jarUrl = jarRaw != null
          ? resolveTvboxRef(baseUrl, ref.url)
          : ref.url;
      if (jarUrl.isEmpty) {
        skipped.add('$display：jar 站但配置未提供 spider jar 地址，已跳过');
        continue;
      }
      sites.add(
        TvboxSiteSpec(
          key: _slug(key.isEmpty ? name : key, i),
          name: display,
          kind: TvboxSiteKind.jar,
          className: JarSiteSpec.classNameForApi(api),
          jarUrl: jarUrl,
          md5: ref.md5,
          ext: ext,
          apiUrl: api,
          type: type,
          hidden: hidden,
        ),
      );
      continue;
    }
    final apiPath = api.split('?').first.split('#').first;
    if (apiPath.toLowerCase().endsWith('.py')) {
      sites.add(
        TvboxSiteSpec(
          key: _slug(key.isEmpty ? name : key, i),
          name: display,
          kind: TvboxSiteKind.py,
          ext: ext,
          apiUrl: api,
          type: type,
          hidden: hidden,
        ),
      );
      continue;
    }
    if (apiPath.toLowerCase().endsWith('.js')) {
      // drpy 型 JS 站点：api 是 JS 运行时文件（引擎或站点脚本
      // 本身），ext 是站点脚本地址/源码。运行时属步 2，本步
      // 只解析登记，消费面接不上时登记不丢弃。
      sites.add(
        TvboxSiteSpec(
          key: _slug(key.isEmpty ? name : key, i),
          name: display,
          kind: TvboxSiteKind.js,
          ext: ext,
          apiUrl: api,
          type: type,
          hidden: hidden,
        ),
      );
      continue;
    }
    if (api.startsWith('http://') || api.startsWith('https://')) {
      sites.add(
        TvboxSiteSpec(
          key: _slug(key.isEmpty ? name : key, i),
          name: display,
          kind: TvboxSiteKind.api,
          ext: ext,
          apiUrl: homepageOfApi(api),
          type: type,
          hidden: hidden,
        ),
      );
      continue;
    }
    skipped.add('$display：api 格式无法识别，已跳过');
  }
  return TvboxConfigParse(
    sites: sites,
    skipped: skipped,
    lives: lives,
    parses: parses,
    otherSegments: otherSegments,
  );
}
