import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/core_library_binary.dart';
import 'package:fqapp/services/core_library_manager.dart';
import 'package:fqapp/services/transform/core_contract.dart';
import 'package:fqapp/services/transform/core_gateway.dart';
import 'package:fqapp/services/transform/huoyi_pack.dart';
import 'package:fqapp/services/transform/transform_pack.dart';

/// S2 网关三绑定点实证：变身包网关的对拍/暂存/清暂存全部落在
/// 核心账本（CoreLibraryManager）上——暂存落点是账本受管目录、
/// 选芯结论只在 core_library.json 一本账里。
void main() {
  final moyiFixture = File('test/transform/fixtures/libmoyi_fixture.so');
  final silentFixture = File(
    'test/transform/fixtures/libmoyi_silent_fixture.so',
  );
  final frbFixture = File('test/transform/fixtures/libfrb_fixture.so');

  late Directory support;
  late CoreLibraryManager manager;
  late LocalTransformCoreGateway gateway;

  setUp(() async {
    support = await Directory.systemTemp.createTemp('core-gateway-ledger-');
    manager = CoreLibraryManager(
      supportDirectory: () async => support,
      targetOverride: CoreLibraryTarget.linuxX64,
    );
    gateway = LocalTransformCoreGateway(manager: manager);
  });

  tearDown(() async {
    if (await support.exists()) {
      await support.delete(recursive: true);
    }
  });

  Future<Map<String, dynamic>?> readJournal() async {
    final file = File('${support.path}/backend/core_library.json');
    if (!await file.exists()) return null;
    return jsonDecode(await file.readAsString()) as Map<String, dynamic>;
  }

  test('对拍 FRB：走账本注册表门，归属自研（主）并回填指纹', () async {
    final result = await gateway.verifyKernel(
      frbFixture,
      builtinPackManifest.kernel,
    );
    expect(result.attribution, '自研（主）');
    expect(result.frbContentHash, 107169241);
  });

  test('对拍 FRB：清单声明指纹与芯自报不符被拒（包级一致性）', () async {
    const wrongSpec = TransformKernelSpec(
      protocol: TransformKernelProtocol.frb,
      libraryFileName: 'libfrb_fixture.so',
      frbContentHash: 424242,
    );
    await expectLater(
      gateway.verifyKernel(frbFixture, wrongSpec),
      throwsA(
        isA<TransformCoreException>().having(
          (e) => e.message,
          'message',
          contains('指纹对不上'),
        ),
      ),
    );
  });

  test('对拍 Moyi：走账本第二协议种（符号门＋动态握手）', () async {
    final result = await gateway.verifyKernel(
      moyiFixture,
      huoyiPackManifest.kernel,
    );
    expect(result.protocol, TransformKernelProtocol.moyiFfi);
    expect(result.attribution, '火蚁（FFI 芯）');
  });

  test('对拍 Moyi：哑火芯被拒，中文原因带芯原话', () async {
    await expectLater(
      gateway.verifyKernel(silentFixture, huoyiPackManifest.kernel),
      throwsA(
        isA<TransformCoreException>().having(
          (e) => e.message,
          'message',
          contains('握手失败'),
        ),
      ),
    );
  });

  test('暂存 Moyi：落账本受管目录，账面 interface=moyi；清暂存即账本恢复内置', () async {
    final staged = await gateway.stageKernel(
      moyiFixture,
      huoyiPackManifest.kernel,
    );
    expect(staged.stagedPath, startsWith('${support.path}/backend/'));
    expect(await File(staged.stagedPath).exists(), isTrue);
    final journal = await readJournal();
    expect(journal?['interface'], 'moyi');
    expect(journal?['selected'], isTrue);

    await gateway.clearStagedKernel();
    expect((await readJournal())?['selected'], isFalse);
    expect(await File(staged.stagedPath).exists(), isFalse);
  });

  test('暂存 FRB：同一本账，账面 interface=bundled', () async {
    final staged = await gateway.stageKernel(
      frbFixture,
      builtinPackManifest.kernel,
    );
    expect(await File(staged.stagedPath).exists(), isTrue);
    final journal = await readJournal();
    expect(journal?['interface'], 'bundled');
    expect(staged.attribution.frbContentHash, 107169241);
  });
}
