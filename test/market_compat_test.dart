import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/fxp/market_compat.dart';
import 'package:fqapp/services/fxp/plugin_market_store.dart';

/// 兼容点判定（2026-12-03 20:47 定版）单测：用仓库真实索引逐类取
/// 真条目断言绿点/红点与原因——判定只看格式/归属字段，类别相同也
/// 必须能分开（如同为「影视」的 py 包绿、jar 包红）。
void main() {
  late List<MarketPluginEntry> entries;

  setUpAll(() {
    final text = File('test/fixtures/market_index.json').readAsStringSync();
    final decoded = jsonDecode(text) as Map<String, dynamic>;
    entries = <MarketPluginEntry>[];
    for (final row in decoded['plugins'] as List) {
      if (row is! Map) continue;
      final entry =
          MarketPluginEntry.fromJson(Map<String, dynamic>.from(row));
      if (entry != null) entries.add(entry);
    }
  });

  MarketPluginEntry byId(String pluginId) =>
      entries.firstWhere((e) => e.pluginId == pluginId);

  MarketPluginEntry byDsType(String type) =>
      entries.firstWhere((e) => e.entryType == type);

  group('FXPK 条目按载荷形态分', () {
    test('py 站点包（影视）绿点', () {
      final entry = byId('com.fanren.plugin.py.changzhangzy');
      expect(entry.marketCompat.universal, isTrue);
      expect(entry.unsupportedReason, isEmpty);
      expect(entry.installable, isTrue);
    });

    test('py 站点包（听书）绿点', () {
      final entry = byId('com.fanren.plugin.py.ximalaya');
      expect(entry.marketCompat.universal, isTrue);
    });

    test('jar 站点包（影视）绿点（段二 R-9 类建路：jar 行分发已落）', () {
      final entry = byId('com.fanren.plugin.jar.wuyetv');
      expect(entry.category, '影视');
      expect(entry.marketCompat.universal, isTrue);
      expect(entry.unsupportedReason, isEmpty);
      expect(entry.installable, isTrue);
    });

    test('jar 站点包（听书）绿点（段二）', () {
      final entry = byId('com.fanren.plugin.jar.zakahysxs');
      expect(entry.category, '听书');
      expect(entry.marketCompat.universal, isTrue);
    });

    test('直播包绿点（段二：直播行分发落订阅）', () {
      final entry = byId('com.fanren.plugin.live.userm3u');
      expect(entry.marketCompat.universal, isTrue);
      expect(entry.unsupportedReason, isEmpty);
    });

    test('模块包（演员库）绿点（段二模块消费端已落）', () {
      final entry = byId('com.fanren.plugin.module.actress');
      expect(entry.marketCompat.universal, isTrue);
      expect(entry.unsupportedReason, isEmpty);
    });

    test('模块包（海阔模块）红点：原因指明海阔宿主在飞（变身 S6）', () {
      final entry = byId('com.fanren.plugin.module.hiker');
      expect(entry.marketCompat.universal, isFalse);
      expect(entry.unsupportedReason, contains('海阔'));
      expect(entry.unsupportedReason, contains('S6'));
    });

    test('海阔规则包红点给海阔原因', () {
      final entry = byId('com.fanren.plugin.hiker.huangguo');
      expect(entry.marketCompat.universal, isFalse);
      expect(entry.unsupportedReason, contains('海阔规则包'));
    });

    test('随包 JS（idj 形态 FXPK）绿点（段二：idj 载荷分发进 idj 仓库）', () {
      final entry = byId('com.fanren.plugin.idj.missav');
      expect(entry.marketCompat.universal, isTrue);
      expect(entry.unsupportedReason, isEmpty);
    });

    test('数据包两条绿点（段二：模块数据通道＋K-5 落点）', () {
      // 夹具索引是 200 条旧快照（无 data 条目），用线上真 id
      // 合成条目直测判定（形态段决定绿点，与夹具无关）。
      for (final id in [
        'com.fanren.plugin.data.actress_db',
        'com.fanren.plugin.data.actress_index',
      ]) {
        final entry = MarketPluginEntry.fromJson({
          'pluginId': id,
          'name': '数据包',
          'version': '1',
          'url': 'https://example.com/$id.exe',
          'format': 'fxp1',
          'sha256': '0' * 64,
          'size': 1,
          'stations': <dynamic>[],
          'category': '数据',
        });
        expect(entry, isNotNull, reason: id);
        expect(entry!.marketCompat.universal, isTrue, reason: id);
      }
    });
  });

  group('鸿蒙（DS）原生条目按形态分（DS-1/2/3 落地后）', () {
    test('import 运行时组件红点', () {
      final entry = byDsType('import');
      expect(entry.pluginId, 'mediaProxy');
      expect(entry.marketCompat.universal, isFalse);
      expect(entry.unsupportedReason, contains('鸿蒙'));
      expect(entry.unsupportedReason, contains('运行时'));
    });

    test('apk 引擎插件包（env）红点', () {
      final entry = byDsType('apk');
      expect(entry.pluginId, 'py');
      expect(entry.category, 'env');
      expect(entry.marketCompat.universal, isFalse);
      // py 爬虫引擎是身份锁（绑定只认鸿蒙本体），原因指明实情
      // 与替代路（市场 import 的「Python 运行时」），见 DS
      // Python 运行时专项（DS_PY_RUNTIME）。
      expect(entry.unsupportedReason, contains('只认鸿蒙本体'));
      expect(entry.unsupportedReason, contains('Python 运行时'));
    });

    test('apk 独立应用（app）12 条全绿点（DS-1）', () {
      final apps = entries.where(
        (e) => e.entryType == 'apk' && e.category == 'app',
      );
      expect(apps.length, 12);
      expect(apps.every((e) => e.marketCompat.universal), isTrue);
      expect(apps.every((e) => e.unsupportedReason.isEmpty), isTrue);
      expect(byId('aigw').marketCompat.universal, isTrue);
      expect(byId('lemuroid').marketCompat.universal, isTrue);
    });

    test('py-legacy 回滚备用包红点，原因写明用不上', () {
      final entry = byId('py-legacy');
      expect(entry.marketCompat.universal, isFalse);
      expect(entry.unsupportedReason, contains('回滚备用'));
    });

    test('server 服务插件红点', () {
      final entry = byDsType('server');
      expect(entry.marketCompat.universal, isFalse);
      expect(entry.unsupportedReason, contains('服务插件'));
    });

    test('source 演示源包红点，原因指路包内 Python 源（DS-4a）', () {
      final entry = byDsType('source');
      expect(entry.pluginId, 'demo-sources');
      expect(entry.marketCompat.universal, isFalse);
      expect(entry.unsupportedReason, contains('阿B听书'));
      expect(entry.unsupportedReason, contains('导入 Python'));
    });

    test('source 游戏资源包两条绿点（DS-3），同形态不误放', () {
      expect(byId('nes-games').marketCompat.universal, isTrue);
      expect(byId('j2me-games').marketCompat.universal, isTrue);
      expect(byId('web-rules').marketCompat.universal, isFalse);
      expect(byId('web-rules').unsupportedReason, contains('Web 源桥'));
      expect(byId('catlib').marketCompat.universal, isFalse);
      expect(byId('catlib').unsupportedReason, contains('库包'));
    });

    test('live 直播配置绿点（DS-2）', () {
      final entry = byDsType('live');
      expect(entry.pluginId, 'iptv-ccsh');
      expect(entry.marketCompat.universal, isTrue);
      expect(entry.unsupportedReason, isEmpty);
    });

    test('win32 独占条目红点给平台原因（先于形态）', () {
      final entry = byId('mediaProxy-win');
      expect(entry.platforms, ['win32']);
      expect(entry.marketCompat.universal, isFalse);
      expect(entry.unsupportedReason, '这是 Windows 专用的插件，安卓上装不了');
    });

    test('DS 条目 md5/platforms/pkg 字段已读入', () {
      final aigw = byId('aigw');
      expect(aigw.md5, 'c114127a9c0798fcf313e739f238a5e4');
      expect(aigw.pkg, 'dev.aigw.app');
      expect(aigw.platforms, ['android']);
      final iptv = byId('iptv-ccsh');
      expect(iptv.md5, '3d94c518d4797b07bfcb362d17dfe072');
      expect(iptv.platforms, ['android', 'win32']);
    });
  });

  group('全索引聚合口径', () {
    test('绿点 = 155（段二建路＋Python 运行时翻绿后，夹具 200 条口径），其余全红且原因非空', () {
      final universal = entries.where((e) => e.marketCompat.universal);
      final unsupported = entries.where((e) => !e.marketCompat.universal);
      // 段二前 72 = py 站点包 57 + DS 已支持 15（apk/app 12＋
      // live/app 1＋source 游戏包 2）；段二建路 +82 = jar 51＋
      // 直播 29＋模块 actress 1＋idj 1 → 夹具口径绿 154、
      // 红 46（DS 未建路 44＋海阔在飞 2）。线上 203 条口径
      // 另多 data 2 绿与 1 条 DS 红：绿 156、红 47（见段二报告）。
      // DS Python 运行时专项再 +1：import 的 python 运行时翻绿
      // （解压消费＋独立进程＋pip 依赖管理）→ 夹具绿 155、红 45
      // （DS 未建路 43＋海阔在飞 2）。
      expect(universal.length, 155);
      expect(
        universal.where((e) => fxpKindOfPluginId(e.pluginId) == 'py').length,
        57,
      );
      expect(
        universal.where((e) => e.entryType.isNotEmpty).map((e) => e.pluginId),
        containsAll(<String>{
          'bundle', 'idmplus', 'mtmanager', 'aigw', 'raccoon', 'zhipu-gw',
          'docker-vm', 'j2me-loader', 'nostalgia-nes', 'nesemu-cn', 'jl-mod',
          'lemuroid', 'iptv-ccsh', 'nes-games', 'j2me-games', 'python',
        }),
      );
      expect(unsupported.length, entries.length - 155);
      expect(unsupported.every((e) => e.unsupportedReason.isNotEmpty), isTrue);
      expect(universal.every((e) => e.unsupportedReason.isEmpty), isTrue);
    });
  });

  group('分类函数本体', () {
    test('裸 .idjplugin 文本包绿点（idj 运行时在本应用内）', () {
      final verdict = classifyMarketCompat(
        format: '',
        url: 'https://example.com/x.idjplugin',
        pluginId: 'some.idj.plugin',
        entryType: '',
      );
      expect(verdict.universal, isTrue);
      expect(verdict.reason, isEmpty);
    });

    test('pluginId 结构段提取', () {
      expect(fxpKindOfPluginId('com.fanren.plugin.py.chaoliu'), 'py');
      expect(fxpKindOfPluginId('com.fanren.plugin.jar.wuyetv'), 'jar');
      expect(fxpKindOfPluginId('mediaProxy'), isEmpty);
      expect(fxpKindOfPluginId('com.fanren.plugin.'), isEmpty);
    });

    test('DS apk/app 直调绿点、apk/env 直调红点', () {
      final app = classifyMarketCompat(
        format: '',
        url: 'packages/x.apk',
        pluginId: 'some-app',
        entryType: 'apk',
        category: 'app',
        platforms: const ['android'],
      );
      expect(app.universal, isTrue);
      final env = classifyMarketCompat(
        format: '',
        url: 'packages/x.apk',
        pluginId: 'some-engine',
        entryType: 'apk',
        category: 'env',
        platforms: const ['android'],
      );
      expect(env.universal, isFalse);
    });

    test('DS 平台先行：apk/app 但只有 win32 也红', () {
      final verdict = classifyMarketCompat(
        format: '',
        url: 'packages/x.apk',
        pluginId: 'win-app',
        entryType: 'apk',
        category: 'app',
        platforms: const ['win32'],
      );
      expect(verdict.universal, isFalse);
      expect(verdict.reason, contains('Windows'));
    });

    test('形态段对不上的 FXPK 走兜底红点，不猜', () {
      final verdict = classifyMarketCompat(
        format: 'fxp1',
        url: 'packages/x.exe',
        pluginId: 'unknown-id',
        entryType: '',
      );
      expect(verdict.universal, isFalse);
      expect(verdict.reason, isNotEmpty);
    });
  });
}
