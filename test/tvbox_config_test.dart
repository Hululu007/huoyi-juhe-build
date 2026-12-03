import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/tvbox_config.dart';

void main() {
  test('TVBox 配置解析：jar 站、接口站、py 站与跳过项', () {
    final parsed = parseTvboxConfig({
      'spider': 'https://example.com/spider.jar;0123456789abcdef0123456789abcdef',
      'sites': [
        {
          'key': 'siteA',
          'name': 'A站',
          'api': 'csp_AppYs',
          'ext': {'token': 'x'},
        },
        {'key': 'siteB', 'name': 'B站', 'api': 'csp_XBPQ'},
        {
          'key': 'siteC',
          'name': 'C站',
          'api': 'https://c.example.com/api.php/provide/vod/?ac=list',
        },
        {
          'key': 'siteD',
          'name': 'D站',
          'api': 'https://d.example.com/spider.py',
        },
        {'key': 'siteE', 'name': 'E站', 'api': 'csp_NoJar'},
        {'key': 'siteF', 'name': 'F站', 'api': ''},
      ],
    });
    expect(parsed.sites.length, 5);
    final jar = parsed.sites[0];
    expect(jar.kind, TvboxSiteKind.jar);
    expect(jar.className, 'com.github.catvod.spider.AppYs');
    expect(jar.jarUrl, 'https://example.com/spider.jar');
    expect(jar.md5, '0123456789abcdef0123456789abcdef');
    expect(parsed.sites[1].kind, TvboxSiteKind.xbpq);
    final api = parsed.sites[2];
    expect(api.kind, TvboxSiteKind.api);
    expect(api.apiUrl, 'https://c.example.com/');
    expect(parsed.sites[3].kind, TvboxSiteKind.py);
    expect(parsed.sites[4].kind, TvboxSiteKind.jar);
    expect(parsed.skipped.length, 1);
    expect(parsed.skipped.any((s) => s.contains('XBPQ')), isFalse);
    expect(parsed.skipped.any((s) => s.contains('F站')), isTrue);
    final noSpider = parseTvboxConfig({
      'sites': [
        {'key': 'only', 'name': '无 jar 站', 'api': 'csp_Orphan'},
      ],
    });
    expect(noSpider.sites, isEmpty);
    expect(noSpider.skipped.length, 1);
  });

  test('TVBox 配置解析：JS 站、type 与 hide 标记', () {
    final parsed = parseTvboxConfig({
      'sites': [
        {
          'key': 'drpy',
          'name': 'JS站',
          'type': 3,
          'api': 'https://example.com/lib/drpy2.min.js',
          'ext': 'https://example.com/js/site.js',
        },
        {
          'key': 'hidden1',
          'name': '隐藏站',
          'type': 1,
          'api': 'https://h.example.com/api.php/provide/vod/',
          'hide': 1,
        },
        {
          'key': 'plain',
          'name': '普通站',
          'api': 'https://p.example.com/api.php/provide/vod/',
        },
      ],
    });
    expect(parsed.sites.length, 3);
    final js = parsed.sites[0];
    expect(js.kind, TvboxSiteKind.js);
    expect(js.type, 3);
    expect(js.apiUrl, 'https://example.com/lib/drpy2.min.js');
    expect(js.ext, 'https://example.com/js/site.js');
    expect(js.hidden, isFalse);
    final hidden = parsed.sites[1];
    expect(hidden.kind, TvboxSiteKind.api);
    expect(hidden.type, 1);
    expect(hidden.hidden, isTrue);
    expect(parsed.sites[2].hidden, isFalse);
    expect(parsed.sites[2].type, 0);
  });

  test('TVBox 配置解析：相对引用按配置地址解析', () {
    const base = 'https://cfg.example.com/box/config.json';
    final parsed = parseTvboxConfig({
      'spider': './spider.jar;0123456789abcdef0123456789abcdef',
      'sites': [
        {'key': 'j1', 'name': '相对 jar 站', 'api': 'csp_AppYs'},
        {
          'key': 'j2',
          'name': '相对 JS 站',
          'type': 3,
          'api': './lib/drpy2.min.js',
          'ext': './js/site.js',
        },
        {
          'key': 'j3',
          'name': '令牌 ext 站',
          'api': 'csp_AppYsV2',
          'jar': 'https://cdn.example.com/a.jar',
          'ext': 'plain-token',
        },
      ],
    }, baseUrl: base);
    expect(parsed.sites[0].jarUrl, 'https://cfg.example.com/box/spider.jar');
    expect(parsed.sites[0].md5, '0123456789abcdef0123456789abcdef');
    expect(parsed.sites[1].kind, TvboxSiteKind.js);
    expect(
      parsed.sites[1].apiUrl,
      'https://cfg.example.com/box/lib/drpy2.min.js',
    );
    expect(parsed.sites[1].ext, 'https://cfg.example.com/box/js/site.js');
    // 纯令牌 ext 没有路径特征，不许被拼成假地址。
    expect(parsed.sites[2].ext, 'plain-token');
    expect(parsed.sites[2].jarUrl, 'https://cdn.example.com/a.jar');
    // 无 base（本地文件）时相对引用保持原样。
    final local = parseTvboxConfig({
      'sites': [
        {'key': 'x', 'name': '本地相对站', 'api': './lib/drpy2.min.js'},
      ],
    });
    expect(local.sites.single.apiUrl, './lib/drpy2.min.js');
    expect(local.sites.single.kind, TvboxSiteKind.js);
  });

  test('TVBox 配置解析：lives 与 parses 段', () {
    final parsed = parseTvboxConfig({
      'sites': const [],
      'lives': [
        {
          'name': '远程直播',
          'type': 0,
          'url': 'https://example.com/live.m3u',
          'epg': 'https://example.com/epg.xml',
        },
        {
          'name': '内嵌直播',
          'groups': [
            {
              'name': '央视',
              'channel': [
                {
                  'name': 'CCTV-1',
                  'urls': ['https://example.com/cctv1.m3u8'],
                },
                {
                  'name': 'CCTV-2',
                  'urls': [
                    'https://example.com/cctv2a.m3u8',
                    'https://example.com/cctv2b.m3u8',
                  ],
                },
              ],
            },
          ],
        },
        {'name': '蜘蛛直播', 'api': 'csp_Live', 'url': ''},
      ],
      'parses': [
        {'name': '解析一', 'type': 1, 'url': 'https://parse.example.com/?url='},
        {'name': '嗅探二', 'type': 0, 'url': 'https://parse2.example.com/'},
        {'type': 1, 'url': 'https://noname.example.com/'},
      ],
      'rules': [
        {'host': 'example.com'},
      ],
      'ads': ['ads.example.com'],
      'wallpaper': 'https://example.com/wall.jpg',
    });
    expect(parsed.lives.length, 3);
    expect(parsed.lives[0].url, 'https://example.com/live.m3u');
    expect(parsed.lives[0].epg, 'https://example.com/epg.xml');
    expect(parsed.lives[0].inlineText, isEmpty);
    final inline = parsed.lives[1].inlineText;
    expect(inline, contains('央视,#genre#'));
    expect(inline, contains('CCTV-1,https://example.com/cctv1.m3u8'));
    expect(
      inline,
      contains(
        'CCTV-2,https://example.com/cctv2a.m3u8#https://example.com/cctv2b.m3u8',
      ),
    );
    expect(parsed.lives[2].api, 'csp_Live');
    // 无名解析条目丢弃，其余两条保留。
    expect(parsed.parses.length, 2);
    expect(parsed.parses[0].name, '解析一');
    expect(parsed.parses[0].type, 1);
    expect(parsed.parses[1].type, 0);
    expect(parsed.otherSegments['rules'], 1);
    expect(parsed.otherSegments['ads'], 1);
    expect(parsed.otherSegments['wallpaper'], 1);
  });

  test('TVBox 配置解析：多仓 urls', () {
    final parsed = parseTvboxConfig({
      'urls': [
        {'name': '仓一', 'url': 'https://a.example.com/1.json'},
        {'name': '仓二', 'url': 'https://b.example.com/2.json'},
        {'name': '空仓', 'url': ''},
      ],
      'sites': [
        {'key': 's', 'name': '不该被看的站', 'api': 'https://x.example.com/'},
      ],
    });
    expect(parsed.depot.length, 2);
    expect(parsed.depot[0].name, '仓一');
    expect(parsed.depot[1].url, 'https://b.example.com/2.json');
    expect(parsed.sites, isEmpty);
  });

  test('TVBox 配置文本解码：严格 JSON 与宽松路（注释/尾逗号）', () {
    final strict = decodeTvboxConfigText('{"sites": []}');
    expect(strict, isA<Map<String, dynamic>>());
    final lenient = decodeTvboxConfigText('''
{
  // 这是行注释
  "spider": "https://example.com/a.jar", /* 块注释 */
  "sites": [
    {"key": "a", "name": "含//斜杠的站名", "api": "https://example.com/api.php", },
  ],
  "parses": [],
}
''');
    final parsed = parseTvboxConfig(lenient);
    expect(parsed.sites.length, 1);
    expect(parsed.sites.single.name, '含//斜杠的站名');
    expect(() => decodeTvboxConfigText('{"sites": [}'), throwsFormatException);
    expect(() => decodeTvboxConfigText(''), throwsFormatException);
  });

  test('spider 引用解析与接口首页推导', () {
    expect(parseSpiderRef('https://x.com/a.jar;ABCDEF0123456789ABCDEF0123456789').url, 'https://x.com/a.jar');
    expect(parseSpiderRef('https://x.com/a.jar;ABCDEF0123456789ABCDEF0123456789').md5, 'abcdef0123456789abcdef0123456789');
    expect(homepageOfApi('https://x.com/'), 'https://x.com/');
    expect(homepageOfApi('https://x.com/api.php'), 'https://x.com/');
  });
}
