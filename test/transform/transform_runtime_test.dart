import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/transform/core_contract.dart';
import 'package:fqapp/services/transform/core_gateway.dart';
import 'package:fqapp/services/transform/huoyi_pack.dart';
import 'package:fqapp/services/transform/transform_icon_switcher.dart';
import 'package:fqapp/services/transform/transform_manager.dart';
import 'package:fqapp/services/transform/transform_market_binding.dart';
import 'package:fqapp/services/transform/transform_pack.dart';
import 'package:fqapp/services/transform/transform_runtime.dart';
import 'package:fqapp/services/transform/transform_settings_store.dart';

class _FakeGateway implements TransformCoreGateway {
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
  ) async => StagedKernel(
    fileName: spec.libraryFileName,
    stagedPath: '/staging/${spec.libraryFileName}',
    attribution: const CoreAttribution(
      protocol: TransformKernelProtocol.moyiFfi,
      attribution: '火蚁（FFI 芯）',
    ),
  );

  @override
  Future<File?> findManagedKernel(TransformKernelSpec spec) async => null;

  @override
  Future<void> clearStagedKernel() async {}
}

class _FakeIcons implements TransformIconSwitcher {
  String current = 'IconDefaultAlias';

  @override
  Future<void> switchTo(String aliasSuffix) async => current = aliasSuffix;

  @override
  Future<String> currentAlias() async => current;
}

/// 变身运行时（S3 接线层）：按包选面的派生键、读账恢复、
/// manager 与对外设置账同源。
void main() {
  late Directory root;

  TransformRuntime buildRuntime() {
    final store = TransformSettingsStore(supportDirectory: () async => root);
    final manager = TransformManager(
      coreGateway: _FakeGateway(),
      settingsStore: store,
      marketBinding: TransformMarketBinding(),
      iconSwitcher: _FakeIcons(),
      supportDirectory: () async => root,
      knownPacks: [builtinPackManifest, huoyiPackManifest],
    );
    return TransformRuntime.withParts(manager: manager, settingsStore: store);
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('transform_runtime_');
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  test('未变身：布局键/主题键都是 builtin、对外账与 manager 同源', () async {
    final runtime = buildRuntime();
    expect(runtime.isTransformed, isFalse);
    expect(runtime.homeLayoutKey, 'builtin');
    expect(runtime.themeKey, 'builtin');
    expect(runtime.activePack.id, builtinPackId);
    // 同源：经 runtime 对外账切账后 manager 侧读得到同一本。
    await runtime.manager.applyPack(huoyiPackManifest);
    expect(runtime.settingsStore.activeNamespace, 'huoyi');
  });

  test('变身火蚁：界面键切到 huoyi_win7_desktop / huoyi_neon', () async {
    final runtime = buildRuntime();
    await runtime.manager.applyPack(huoyiPackManifest);
    expect(runtime.isTransformed, isTrue);
    expect(runtime.homeLayoutKey, 'huoyi_win7_desktop');
    expect(runtime.themeKey, 'huoyi_neon');
    expect(runtime.activePack.name, '火蚁');
  });

  test('恢复内置：界面键变回 builtin（按包选面回原面）', () async {
    final runtime = buildRuntime();
    await runtime.manager.applyPack(huoyiPackManifest);
    await runtime.manager.restoreBuiltin();
    expect(runtime.isTransformed, isFalse);
    expect(runtime.homeLayoutKey, 'builtin');
    expect(runtime.themeKey, 'builtin');
  });

  test('restore 读账：新运行时按账面恢复变身态与界面键', () async {
    final first = buildRuntime();
    await first.manager.applyPack(huoyiPackManifest);

    final second = buildRuntime();
    expect(second.isTransformed, isFalse);
    await second.restore();
    expect(second.isTransformed, isTrue);
    expect(second.homeLayoutKey, 'huoyi_win7_desktop');
    expect(second.themeKey, 'huoyi_neon');
    // restore 只跑一次：重复调用不重复读账、不改状态。
    await second.restore();
    expect(second.isTransformed, isTrue);
  });

  test('restore 无账/坏账：保持内置原样、不抛', () async {
    final runtime = buildRuntime();
    await runtime.restore();
    expect(runtime.isTransformed, isFalse);

    final dir = Directory('${root.path}/transform');
    await dir.create(recursive: true);
    await File('${dir.path}/transform_state.json').writeAsString('{坏账');
    final broken = buildRuntime();
    await broken.restore();
    expect(broken.isTransformed, isFalse);
    expect(broken.homeLayoutKey, 'builtin');
  });
}
