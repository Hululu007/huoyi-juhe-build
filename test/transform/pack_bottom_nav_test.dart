import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/bottom_nav_prefs.dart';
import 'package:fqapp/services/transform/huoyi_pack.dart';
import 'package:fqapp/services/transform/pack_bottom_nav.dart';
import 'package:fqapp/services/transform/transform_pack.dart';
import 'package:fqapp/services/transform/transform_settings_store.dart';

/// 变身包底栏账（S3）：编辑落变身设置账、与内置账隔离、
/// 切回内置账读不到包布局、再切回读回包布局。
void main() {
  late Directory root;
  late TransformSettingsStore store;
  late PackBottomNavController controller;

  Future<Map<String, dynamic>> accountJson(String namespace) async {
    final file = File('${root.path}/transform/settings/$namespace.json');
    if (!await file.exists()) return <String, dynamic>{};
    return jsonDecode(await file.readAsString()) as Map<String, dynamic>;
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('pack_bottom_nav_');
    store = TransformSettingsStore(supportDirectory: () async => root);
    // 变身生效后的状态：设置账已切到火蚁命名空间。
    await store.switchTo(huoyiPackManifest.settings);
    controller = PackBottomNavController(store: store);
  });

  tearDown(() async {
    controller.dispose();
    await root.delete(recursive: true);
  });

  test('初始读账：默认七页签全可见', () async {
    final state = await controller.load();
    expect(state.order, kBottomNavDefaultOrder);
    expect(state.hidden, isEmpty);
    expect(controller.visibleIds, kBottomNavDefaultOrder);
  });

  test('隐藏落火蚁账文件，内置账文件不带底栏键', () async {
    await controller.load();
    expect(await controller.hide('drama'), isTrue);
    expect(controller.visibleIds, isNot(contains('drama')));

    final huoyi = await accountJson('huoyi');
    expect(huoyi[PackBottomNavController.hiddenKey], ['drama']);
    final builtin = await accountJson(builtinPackId);
    expect(builtin.containsKey(PackBottomNavController.orderKey), isFalse);
    expect(builtin.containsKey(PackBottomNavController.hiddenKey), isFalse);
  });

  test('排序落账且新控制器读回同一顺序（隐藏槽位不动）', () async {
    await controller.load();
    await controller.hide('live');
    await controller.move('mine', 0);
    expect(controller.visibleIds.first, 'mine');
    // 隐藏的 live 在全量 order 里仍占原位。
    expect(controller.state.order.indexOf('live'), 4);

    final reread = PackBottomNavController(store: store);
    addTearDown(reread.dispose);
    await reread.load();
    expect(reread.state, controller.state);
  });

  test('隐藏守卫：只剩最后一个可见页签时拦下', () async {
    await controller.load();
    for (final id in ['game', 'home', 'drama', 'actress', 'live', 'library']) {
      expect(await controller.hide(id), isTrue, reason: id);
    }
    expect(controller.visibleIds, ['mine']);
    expect(await controller.hide('mine'), isFalse);
    expect(controller.visibleIds, ['mine']);
  });

  test('恢复与重置：隐藏池放回原位、重置清账回默认', () async {
    await controller.load();
    await controller.hide('drama');
    await controller.restore('drama');
    expect(controller.visibleIds, kBottomNavDefaultOrder);

    await controller.hide('home');
    await controller.move('mine', 0);
    await controller.reset();
    expect(controller.state, BottomNavState.defaults);
    final huoyi = await accountJson('huoyi');
    expect(huoyi.containsKey(PackBottomNavController.orderKey), isFalse);
    expect(huoyi.containsKey(PackBottomNavController.hiddenKey), isFalse);
  });

  test('双账隔离：切到内置账读默认、切回火蚁账读回包布局', () async {
    await controller.load();
    await controller.hide('drama');
    await controller.move('mine', 0);

    // 恢复内置＝设置账切回 builtin 命名空间：同一控制器读到的是
    // 内置 transform 账（从未写过底栏）→ 默认布局，包布局不串账。
    await store.switchTo(builtinPackManifest.settings);
    final builtinState = await controller.load();
    expect(builtinState, BottomNavState.defaults);

    // 再变回火蚁：包布局原样读回。
    await store.switchTo(huoyiPackManifest.settings);
    final huoyiState = await controller.load();
    expect(huoyiState.hidden, {'drama'});
    expect(huoyiState.order.first, 'mine');
  });
}
