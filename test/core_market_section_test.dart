import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fqapp/services/fxp/plugin_market_store.dart';
import 'package:fqapp/widgets/mine/plugin_market_xp.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 市场页「核心库」一节渲染：索引 cores 段的条目在「全部插件」
/// 下成节出现，卡上主行是核心名称（不是文件名）、带指纹归属。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    PluginMarketStore.resetTestHooks();
    SharedPreferences.setMockInitialValues({
      'fxp_market_cache_v1': jsonEncode(<String, dynamic>{
        'name': '测试市场',
        'plugins': <Map<String, dynamic>>[
          {
            'pluginId': 'com.fanren.plugin.py.teststation',
            'name': '测试站',
            'version': '1.0.0',
            'url': 'packages/teststation.exe',
            'format': 'fxp1',
            'sha256': 'abc',
            'size': 10,
            'stations': 1,
            'category': '影视',
            'updatedAt': '2026-12-03',
          },
        ],
        'cores': <Map<String, dynamic>>[
          {
            'pluginId': 'com.hongmeng.yingshi.core.fqapi',
            'name': '鸿蒙影视',
            'coreVersion': '0.1.0',
            'abi': 'arm64-v8a',
            'fingerprint': 107169241,
            'url': 'cores/fqapi_core-2026.12.19-android-arm64-v8a.so',
            'sha256': 'aabbcc',
            'shellCompat': '>=2026.12.19',
            'size': 10,
            'updatedAt': '2026-12-03',
          },
        ],
      }),
    });
  });

  tearDown(() {
    PluginMarketStore.resetTestHooks();
  });

  testWidgets('核心库一节带核心名称与指纹归属渲染', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: PluginMarketSection()),
        ),
      ),
    );
    // _load 走缓存出结果（静默刷新在假异步下不完成也不阻塞断言）。
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(
      find.byKey(
        const ValueKey('core-market-name-com.hongmeng.yingshi.core.fqapi'),
      ),
      findsOneWidget,
    );
    expect(find.text('鸿蒙影视'), findsWidgets);
    expect(find.textContaining('自研（主）'), findsOneWidget);
    expect(find.textContaining('核心 v0.1.0'), findsOneWidget);
    // 分类条上有「核心库」。
    expect(find.text('核心库'), findsWidgets);
  });
}
