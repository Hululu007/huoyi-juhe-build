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

    test('jar 站点包（影视）红点：与 py 同类别，必须靠形态分开', () {
      final entry = byId('com.fanren.plugin.jar.wuyetv');
      expect(entry.category, '影视');
      expect(entry.marketCompat.universal, isFalse);
      expect(entry.unsupportedReason, contains('jar 蜘蛛包'));
      expect(entry.installable, isFalse);
    });

    test('jar 站点包（听书）红点', () {
      final entry = byId('com.fanren.plugin.jar.zakahysxs');
      expect(entry.category, '听书');
      expect(entry.marketCompat.universal, isFalse);
      expect(entry.unsupportedReason, contains('jar 蜘蛛包'));
    });

    test('直播包红点，原因是现行直播文案', () {
      final entry = byId('com.fanren.plugin.live.userm3u');
      expect(entry.marketCompat.universal, isFalse);
      expect(
        entry.unsupportedReason,
        '直播包需要在「直播源管理」里导入 m3u，市场这里不代装',
      );
    });

    test('模块包（演员库，分类挂 app）红点给模块原因', () {
      final entry = byId('com.fanren.plugin.module.actress');
      expect(entry.marketCompat.universal, isFalse);
      expect(entry.unsupportedReason, contains('模块包'));
    });

    test('模块包（海阔模块）红点给模块原因', () {
      final entry = byId('com.fanren.plugin.module.hiker');
      expect(entry.marketCompat.universal, isFalse);
      expect(entry.unsupportedReason, contains('模块包'));
    });

    test('海阔规则包红点给海阔原因', () {
      final entry = byId('com.fanren.plugin.hiker.huangguo');
      expect(entry.marketCompat.universal, isFalse);
      expect(entry.unsupportedReason, contains('海阔规则包'));
    });

    test('随包 JS（idj 形态 FXPK）红点：格式层拒 idj 载荷', () {
      final entry = byId('com.fanren.plugin.idj.missav');
      expect(entry.marketCompat.universal, isFalse);
      expect(entry.unsupportedReason, contains('JS 载荷'));
    });
  });

  group('鸿蒙（DS）原生条目一律红点', () {
    test('import 运行时组件', () {
      final entry = byDsType('import');
      expect(entry.pluginId, 'mediaProxy');
      expect(entry.marketCompat.universal, isFalse);
      expect(entry.unsupportedReason, contains('鸿蒙'));
      expect(entry.unsupportedReason, contains('运行时'));
    });

    test('apk 插件', () {
      final entry = byDsType('apk');
      expect(entry.marketCompat.universal, isFalse);
      expect(entry.unsupportedReason, contains('APK 插件'));
    });

    test('server 服务插件', () {
      final entry = byDsType('server');
      expect(entry.marketCompat.universal, isFalse);
      expect(entry.unsupportedReason, contains('服务插件'));
    });

    test('source 源包', () {
      final entry = byDsType('source');
      expect(entry.pluginId, 'demo-sources');
      expect(entry.marketCompat.universal, isFalse);
      expect(entry.unsupportedReason, contains('源包'));
    });

    test('live 直播插件', () {
      final entry = byDsType('live');
      expect(entry.pluginId, 'iptv-ccsh');
      expect(entry.marketCompat.universal, isFalse);
      expect(entry.unsupportedReason, contains('鸿蒙'));
    });
  });

  group('全索引聚合口径', () {
    test('绿点恰为全部 py 站点包，其余全红且原因非空', () {
      final universal = entries.where((e) => e.marketCompat.universal);
      final unsupported = entries.where((e) => !e.marketCompat.universal);
      // 索引样本：fxp1 的 py 包 57 个是唯一绿点（裸 idj 条目样本里
      // 没有）；红点 = jar 51 + live 29 + module 2 + hiker 1 +
      // idj 1 + DS 原生 59 = 143。
      expect(universal.length, 57);
      expect(
        universal.every((e) => fxpKindOfPluginId(e.pluginId) == 'py'),
        isTrue,
      );
      expect(unsupported.length, entries.length - 57);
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
