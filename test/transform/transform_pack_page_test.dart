// 变身包页上屏口径（2026-12-04 真机四报件三）：变身的降级
// （图标切不过去、芯不在本机）与失败（芯对拍不过）都必须
// 弹中文对话框把原因摆出来、须手动关，不许只剩一闪而过的
// SnackBar——真机实报里用户连失败原因都没截到。
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fqapp/pages/transform_pack_page.dart';
import 'package:fqapp/services/transform/core_contract.dart';
import 'package:fqapp/services/transform/core_gateway.dart';
import 'package:fqapp/services/transform/huoyi_pack.dart';
import 'package:fqapp/services/transform/transform_icon_switcher.dart';
import 'package:fqapp/services/transform/transform_manager.dart';
import 'package:fqapp/services/transform/transform_market_binding.dart';
import 'package:fqapp/services/transform/transform_pack.dart';
import 'package:fqapp/services/transform/transform_settings_store.dart';

class _FakeGateway implements TransformCoreGateway {
  bool failStage = false;
  File? managedKernel;

  @override
  Future<CoreAttribution> verifyKernel(
    File file,
    TransformKernelSpec spec,
  ) async => const CoreAttribution(
    protocol: TransformKernelProtocol.moyiFfi,
    attribution: '火蚁（FFI 芯）',
  );

  @override
  Future<StagedKernel> stageKernel(
    File file,
    TransformKernelSpec spec,
  ) async {
    if (failStage) throw const TransformCoreException('核心指纹未登记，拒绝变身');
    return StagedKernel(
      fileName: spec.libraryFileName,
      stagedPath: file.path,
      attribution: const CoreAttribution(
        protocol: TransformKernelProtocol.moyiFfi,
        attribution: '火蚁（FFI 芯）',
      ),
    );
  }

  @override
  Future<File?> findManagedKernel(TransformKernelSpec spec) async =>
      managedKernel;

  @override
  Future<void> clearStagedKernel() async {}
}

class _FakeIcons implements TransformIconSwitcher {
  bool fail = false;
  String current = 'IconDefaultAlias';

  @override
  Future<void> switchTo(String aliasSuffix) async {
    if (fail) throw const TransformIconException('系统拒绝切换桌面图标');
    current = aliasSuffix;
  }

  @override
  Future<String> currentAlias() async => current;
}

void main() {
  late Directory root;
  late _FakeGateway gateway;
  late _FakeIcons icons;
  late TransformManager manager;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('transform_page_');
    gateway = _FakeGateway();
    icons = _FakeIcons();
    manager = TransformManager(
      coreGateway: gateway,
      settingsStore: TransformSettingsStore(
        supportDirectory: () async => root,
      ),
      marketBinding: TransformMarketBinding(),
      iconSwitcher: icons,
      supportDirectory: () async => root,
      knownPacks: [builtinPackManifest, huoyiPackManifest],
    );
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  /// 真实 IO（写账本）要 runAsync 与 pump 交替冲刷。
  Future<void> pumpUntil(
    WidgetTester tester,
    bool Function() condition, {
    int rounds = 60,
  }) async {
    for (var i = 0; i < rounds; i++) {
      if (condition()) return;
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump();
    }
    if (!condition()) throw TestFailure('pumpUntil 超时');
  }

  Future<void> openPage(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(home: TransformPackPage(manager: manager)),
    );
    await tester.pump();
    expect(find.text('变身'), findsOneWidget);
  }

  testWidgets('图标被拒＋缺芯：变身完成，对话框把两条降级原因都摆出来', (
    tester,
  ) async {
    icons.fail = true; // 模拟容器拒绝组件状态变更（真机断点）。
    await openPage(tester);

    await tester.tap(find.text('变身'));
    await pumpUntil(tester, () => find.text('变身结果').evaluate().isNotEmpty);

    expect(find.text('变身结果'), findsOneWidget);
    expect(find.textContaining('桌面图标没能切换'), findsOneWidget);
    expect(find.textContaining('还不在本机'), findsOneWidget);
    // 变身本身是成了的：账面已是火蚁。
    expect(manager.currentState.activePackId, 'huoyi');

    // 须手动关：点「知道了」才关。
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    expect(find.text('变身结果'), findsNothing);
  });

  testWidgets('芯在位但对拍失败：弹「变身失败」对话框带中文原因，状态不变', (
    tester,
  ) async {
    gateway.managedKernel = File('${root.path}/libmoyi_core.so')
      ..writeAsBytesSync([1]);
    gateway.failStage = true;
    await openPage(tester);

    await tester.tap(find.text('变身'));
    await pumpUntil(tester, () => find.text('变身失败').evaluate().isNotEmpty);

    expect(find.text('变身失败'), findsOneWidget);
    expect(find.textContaining('核心指纹未登记，拒绝变身'), findsOneWidget);
    expect(manager.currentState.isTransformed, isFalse);
  });
}
