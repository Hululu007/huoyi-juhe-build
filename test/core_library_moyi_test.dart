import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/core_library_binary.dart';
import 'package:fqapp/services/core_library_manager.dart';
import 'package:fqapp/src/rust/core_interface.dart';

/// 核心账本的 Moyi 第二协议种：符号门＋coreInfo 动态握手契约检、
/// 与 FRB 共用一条导入链入账（interface=moyi）、启动选芯与回滚。
/// 夹具为 gcc 编的宿主架构真 .so（tool/transform_fixtures）。
void main() {
  final moyiFixture = File('test/transform/fixtures/libmoyi_fixture.so');
  final silentFixture = File(
    'test/transform/fixtures/libmoyi_silent_fixture.so',
  );
  final frbFixture = File('test/transform/fixtures/libfrb_fixture.so');

  late Directory support;

  setUp(() async {
    support = await Directory.systemTemp.createTemp('core-library-moyi-');
  });

  tearDown(() async {
    if (await support.exists()) {
      await support.delete(recursive: true);
    }
  });

  CoreLibraryManager managerFor() => CoreLibraryManager(
    supportDirectory: () async => support,
    targetOverride: CoreLibraryTarget.linuxX64,
  );

  Future<Map<String, dynamic>> readJournal() async =>
      jsonDecode(
            await File(
              '${support.path}/backend/core_library.json',
            ).readAsString(),
          )
          as Map<String, dynamic>;

  test('契约检：符号齐＋握手活 → 归属 moyi 种', () {
    final kind = managerFor().checkMoyiCoreContract(
      moyiFixture.path,
      requiredSymbols: const ['MoyiRequest', 'MoyiFree'],
      handshakeAction: 'coreInfo',
    );
    expect(kind, CoreInterfaceKind.moyi);
    expect(kind.label, '火蚁（FFI 芯）');
    expect(kind.protocol, CoreProtocolKind.moyiFfi);
  });

  test('契约检：FRB 芯冒充 Moyi → 缺符号被拒且点名', () {
    expect(
      () => managerFor().checkMoyiCoreContract(
        frbFixture.path,
        requiredSymbols: const ['MoyiRequest', 'MoyiFree'],
        handshakeAction: 'coreInfo',
      ),
      throwsA(
        isA<CoreLibraryImportException>()
            .having(
              (e) => e.failure,
              'failure',
              CoreLibraryImportFailure.incompatible,
            )
            .having((e) => e.detail, 'detail', contains('MoyiRequest')),
      ),
    );
  });

  test('契约检：符号齐但握手哑火 → 被拒且带芯原话', () {
    expect(
      () => managerFor().checkMoyiCoreContract(
        silentFixture.path,
        requiredSymbols: const ['MoyiRequest', 'MoyiFree'],
        handshakeAction: 'coreInfo',
      ),
      throwsA(
        isA<CoreLibraryImportException>()
            .having(
              (e) => e.failure,
              'failure',
              CoreLibraryImportFailure.incompatible,
            )
            .having((e) => e.detail, 'detail', contains('握手失败')),
      ),
    );
  });

  test('导入链：Moyi 芯入账，interface=moyi，下个进程选芯认它', () async {
    final manager = managerFor();
    final result = await manager.importDownloadedMoyiCore(
      moyiFixture,
      displayName: '火蚁',
      requiredSymbols: const ['MoyiRequest', 'MoyiFree'],
      handshakeAction: 'coreInfo',
    );
    expect(result.interfaceKind, CoreInterfaceKind.moyi);
    expect(result.pendingRestart, isTrue);

    final journal = await readJournal();
    expect(journal['interface'], 'moyi');
    expect(journal['importedName'], '火蚁');
    expect(journal['selected'], isTrue);

    final managed = await manager.managedCoreFile(result.fileName);
    expect(await managed.exists(), isTrue);

    // 新进程视角：另一个账本实例读同一账，选芯结论一致。
    final nextProcess = managerFor();
    await nextProcess.prepareForStartup();
    expect(nextProcess.startupUsesImportedCore, isTrue);
    expect(
      nextProcess.startupInterfaceKind,
      CoreInterfaceKind.moyi,
    );
    expect(
      nextProcess.currentState.importedInterface,
      CoreInterfaceKind.moyi,
    );
    // Moyi 选芯时桌面 FRB/媒体路径不许被它的路径顶掉。
    expect(
      nextProcess.resolveDesktopLibraryPath('/bundled/libfqapi_core.so'),
      '/bundled/libfqapi_core.so',
    );

    // 恢复内置：账清、受管文件删。
    await nextProcess.restoreBundledCore();
    expect((await readJournal())['selected'], isFalse);
    expect(await managed.exists(), isFalse);
  });

  test('导入链：哑火芯在入账前被拦，账本不落字', () async {
    final manager = managerFor();
    await expectLater(
      manager.importDownloadedMoyiCore(
        silentFixture,
        requiredSymbols: const ['MoyiRequest', 'MoyiFree'],
        handshakeAction: 'coreInfo',
      ),
      throwsA(isA<CoreLibraryImportException>()),
    );
    expect(
      await File('${support.path}/backend/core_library.json').exists(),
      isFalse,
    );
  });
}
