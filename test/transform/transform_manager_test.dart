import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/core_library_manager.dart';
import 'package:fqapp/services/transform/core_contract.dart';
import 'package:fqapp/services/transform/core_gateway.dart';
import 'package:fqapp/services/transform/huoyi_pack.dart';
import 'package:fqapp/services/transform/transform_icon_switcher.dart';
import 'package:fqapp/services/transform/transform_manager.dart';
import 'package:fqapp/services/transform/transform_market_binding.dart';
import 'package:fqapp/services/transform/transform_pack.dart';
import 'package:fqapp/services/transform/transform_settings_store.dart';

class FakeGateway implements TransformCoreGateway {
  final List<String> calls = [];
  bool failStage = false;
  StagedKernel? lastStaged;

  @override
  Future<CoreAttribution> verifyKernel(
    File file,
    TransformKernelSpec spec,
  ) async {
    calls.add('verify');
    return const CoreAttribution(
      protocol: TransformKernelProtocol.moyiFfi,
      attribution: '火蚁（FFI 芯）',
    );
  }

  @override
  Future<StagedKernel> stageKernel(
    File file,
    TransformKernelSpec spec,
  ) async {
    calls.add('stage');
    if (failStage) throw const TransformCoreException('核心指纹未登记，拒绝变身');
    return lastStaged = StagedKernel(
      fileName: spec.libraryFileName,
      stagedPath: '/staging/${spec.libraryFileName}',
      attribution: const CoreAttribution(
        protocol: TransformKernelProtocol.moyiFfi,
        attribution: '火蚁（FFI 芯）',
      ),
    );
  }

  @override
  Future<void> clearStagedKernel() async {
    calls.add('clear');
    lastStaged = null;
  }
}

class FakeIconSwitcher implements TransformIconSwitcher {
  final List<String> calls = [];
  bool fail = false;
  String current = 'IconDefaultAlias';

  @override
  Future<void> switchTo(String aliasSuffix) async {
    calls.add(aliasSuffix);
    if (fail) throw const TransformIconException('系统拒绝切换桌面图标');
    current = aliasSuffix;
  }

  @override
  Future<String> currentAlias() async => current;
}

/// 变身/恢复全链：六段同切、失败整单回滚、恢复各自还原。
void main() {
  late Directory root;
  late FakeGateway gateway;
  late FakeIconSwitcher icons;
  late TransformSettingsStore settings;
  late TransformMarketBinding market;
  late TransformManager manager;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('transform_manager_');
    gateway = FakeGateway();
    icons = FakeIconSwitcher();
    settings = TransformSettingsStore(supportDirectory: () async => root);
    market = TransformMarketBinding();
    manager = TransformManager(
      coreGateway: gateway,
      settingsStore: settings,
      marketBinding: market,
      iconSwitcher: icons,
      supportDirectory: () async => root,
      knownPacks: [builtinPackManifest, huoyiPackManifest],
    );
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  test('变身全链：芯暂存、设置切账、市场绑定、图标切换、账本落字', () async {
    final kernelFile = File('${root.path}/libmoyi_core.so')
      ..writeAsBytesSync([1, 2, 3]);
    final result = await manager.applyPack(
      huoyiPackManifest,
      kernelFile: kernelFile,
    );

    expect(result.kernelPendingRestart, isTrue);
    expect(result.stagedKernel?.attribution.attribution, '火蚁（FFI 芯）');
    expect(gateway.calls, ['stage']);
    expect(settings.activeNamespace, 'huoyi');
    expect(market.ownerPackId, 'huoyi');
    expect(market.current.section, 'huoyi');
    expect(icons.current, 'IconHuoyiAlias');
    expect(manager.currentState.activePackId, 'huoyi');

    final journal =
        jsonDecode(
              await File(
                '${root.path}/transform/transform_state.json',
              ).readAsString(),
            )
            as Map<String, dynamic>;
    expect(journal['activePackId'], 'huoyi');
    expect(
      (journal['stagedKernel'] as Map)['fileName'],
      'libmoyi_core.so',
    );
  });

  test('变身后写设置进火蚁账，恢复内置切回内置账且火蚁账不丢', () async {
    await manager.applyPack(huoyiPackManifest);
    await settings.write('themeKey', 'huoyi_custom');
    await manager.restoreBuiltin();

    expect(manager.currentState.isTransformed, isFalse);
    expect(settings.activeNamespace, 'builtin');
    expect(await settings.read<String>('themeKey'), isNull);
    expect(market.ownerPackId, 'builtin');
    expect(icons.current, 'IconDefaultAlias');
    expect(gateway.calls, contains('clear'));
    // 火蚁账原样保留：再变回去读得到。
    final huoyiSnapshot = await settings.snapshotOf('huoyi');
    expect(huoyiSnapshot['themeKey'], 'huoyi_custom');
  });

  test('图标切换失败：整单回滚，账面仍是内置、市场与设置不切', () async {
    icons.fail = true;
    await expectLater(
      manager.applyPack(huoyiPackManifest),
      throwsA(isA<TransformIconException>()),
    );
    expect(manager.currentState.isTransformed, isFalse);
    expect(market.ownerPackId, 'builtin');
    expect(settings.activeNamespace, 'builtin');
    final journalFile = File('${root.path}/transform/transform_state.json');
    expect(await journalFile.exists(), isFalse);
  });

  test('内核对拍失败：不切任何面', () async {
    gateway.failStage = true;
    final kernelFile = File('${root.path}/libmoyi_core.so')
      ..writeAsBytesSync([9]);
    await expectLater(
      manager.applyPack(huoyiPackManifest, kernelFile: kernelFile),
      throwsA(isA<TransformCoreException>()),
    );
    expect(manager.currentState.isTransformed, isFalse);
    expect(market.ownerPackId, 'builtin');
    expect(icons.calls, isEmpty);
  });

  test('读账恢复：新进程按账面把设置账与市场绑定对齐', () async {
    await manager.applyPack(huoyiPackManifest);
    await settings.write('themeKey', 'huoyi_custom');

    // 模拟新进程：全新组件，只读账。
    final settings2 = TransformSettingsStore(
      supportDirectory: () async => root,
    );
    final market2 = TransformMarketBinding();
    final manager2 = TransformManager(
      coreGateway: FakeGateway(),
      settingsStore: settings2,
      marketBinding: market2,
      iconSwitcher: FakeIconSwitcher(),
      supportDirectory: () async => root,
      knownPacks: [builtinPackManifest, huoyiPackManifest],
    );
    await manager2.restoreFromJournal();
    expect(manager2.currentState.activePackId, 'huoyi');
    expect(settings2.activeNamespace, 'huoyi');
    expect(await settings2.read<String>('themeKey'), 'huoyi_custom');
    expect(market2.ownerPackId, 'huoyi');
  });

  test('本地网关：真暂存一颗夹具芯并能清', () async {
    // S2 起网关不再自建暂存区：暂存＝入核心账本受管目录，构造改
    // 注入账本实例（账本的支持目录指到本测试的临时根）。
    final local = LocalTransformCoreGateway(
      manager: CoreLibraryManager(supportDirectory: () async => root),
    );
    final staged = await local.stageKernel(
      File('test/transform/fixtures/libmoyi_fixture.so'),
      huoyiPackManifest.kernel,
    );
    expect(staged.attribution.attribution, '火蚁（FFI 芯）');
    expect(await File(staged.stagedPath).exists(), isTrue);
    await local.clearStagedKernel();
    expect(await File(staged.stagedPath).exists(), isFalse);
  });
}
