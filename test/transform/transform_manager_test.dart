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

  /// findManagedKernel 的返回值：测试置一颗「已在账本里」
  /// 的芯文件，验编排层不传 kernelFile 时能自动接上。
  File? managedKernel;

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
  Future<File?> findManagedKernel(TransformKernelSpec spec) async {
    calls.add('find');
    return managedKernel;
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

  test('图标切换失败：降级不回滚（2026-12-04 件三定版），其余段照切、账面如实记原别名', () async {
    icons.fail = true;
    final result = await manager.applyPack(huoyiPackManifest);

    // 变身完成：设置/市场都切了，状态是火蚁。
    expect(manager.currentState.isTransformed, isTrue);
    expect(manager.currentState.activePackId, 'huoyi');
    expect(market.ownerPackId, 'huoyi');
    expect(settings.activeNamespace, 'huoyi');
    // 图标段如实报没切过去＋原因进 notices（页面据此上屏）。
    expect(result.iconSwitched, isFalse);
    expect(
      result.notices.any((n) => n.contains('图标') && n.contains('系统拒绝')),
      isTrue,
    );
    // 账本如实记原别名，不许假装切了。
    final journal =
        jsonDecode(
              await File(
                '${root.path}/transform/transform_state.json',
              ).readAsString(),
            )
            as Map<String, dynamic>;
    expect(journal['activePackId'], 'huoyi');
    expect(journal['iconAlias'], 'IconDefaultAlias');
    expect(icons.current, 'IconDefaultAlias');
  });

  test('没传芯文件：账本里有在位芯就自动接上暂存', () async {
    gateway.managedKernel = File('${root.path}/libmoyi_core.so')
      ..writeAsBytesSync([7, 7]);
    final result = await manager.applyPack(huoyiPackManifest);

    expect(gateway.calls, containsAllInOrder(['find', 'stage']));
    expect(result.kernelPendingRestart, isTrue);
    expect(result.stagedKernel?.fileName, 'libmoyi_core.so');
    expect(result.notices.any((n) => n.contains('已在核心库找到')), isTrue);
  });

  test('芯不在本机：变身照常完成，缺芯原因进 notices、内核段不暂存', () async {
    final result = await manager.applyPack(huoyiPackManifest);

    expect(gateway.calls, ['find']);
    expect(result.stagedKernel, isNull);
    expect(result.kernelPendingRestart, isFalse);
    expect(manager.currentState.isTransformed, isTrue);
    expect(
      result.notices.any(
        (n) => n.contains('libmoyi_core.so') && n.contains('不在本机'),
      ),
      isTrue,
    );
  });

  test('恢复内置时图标切不回：恢复照常完成、账面如实记原别名、原因进 notices', () async {
    await manager.applyPack(huoyiPackManifest);
    expect(icons.current, 'IconHuoyiAlias');
    icons.fail = true;

    final result = await manager.restoreBuiltin();

    expect(manager.currentState.isTransformed, isFalse);
    expect(settings.activeNamespace, 'builtin');
    expect(market.ownerPackId, 'builtin');
    expect(result.notices.any((n) => n.contains('图标')), isTrue);
    // 图标没切回去，账面就记还挂着的火蚁别名，不许写假账。
    expect(manager.currentState.iconAlias, 'IconHuoyiAlias');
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

  test('已下架包的存量账面：恢复时回落内置、不抛错', () async {
    // 火蚁包已撤下（2026-12-04 用户令）：老账面若还记着
    // huoyi 生效，新版只登记内置包——恢复不许卡死启动。
    final dir = Directory('${root.path}/transform');
    await dir.create(recursive: true);
    await File('${dir.path}/transform_state.json').writeAsString(
      jsonEncode({
        'activePackId': 'huoyi',
        'iconAlias': 'IconHuoyiAlias',
        'appliedAtIso': '2026-12-04T00:00:00.000',
      }),
    );
    final settings2 = TransformSettingsStore(
      supportDirectory: () async => root,
    );
    final market2 = TransformMarketBinding();
    final manager2 = TransformManager(
      coreGateway: gateway,
      settingsStore: settings2,
      marketBinding: market2,
      iconSwitcher: icons,
      supportDirectory: () async => root,
      knownPacks: [builtinPackManifest],
    );
    await manager2.restoreFromJournal();
    expect(manager2.currentState.activePackId, builtinPackId);
    expect(manager2.currentState.isTransformed, isFalse);
    expect(market2.ownerPackId, builtinPackId);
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
