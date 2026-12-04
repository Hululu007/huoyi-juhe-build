import 'dart:io';

import '../../src/rust/core_interface.dart';
import '../core_library_manager.dart';
import 'core_contract.dart';
import 'transform_pack.dart';

/// 一颗已验妥、已入核心账本待生效的内核。
class StagedKernel {
  const StagedKernel({
    required this.fileName,
    required this.stagedPath,
    required this.attribution,
  });

  final String fileName;
  final String stagedPath;
  final CoreAttribution attribution;

  Map<String, dynamic> toJson() => {
    'fileName': fileName,
    'stagedPath': stagedPath,
    'attribution': attribution.attribution,
    'protocol': attribution.protocol.wireName,
    if (attribution.frbContentHash != null)
      'frbContentHash': attribution.frbContentHash,
  };

  factory StagedKernel.fromJson(Map<String, dynamic> json) => StagedKernel(
    fileName: json['fileName'] as String? ?? '',
    stagedPath: json['stagedPath'] as String? ?? '',
    attribution: CoreAttribution(
      protocol: TransformKernelProtocolWire.fromWire(
        json['protocol'] as String? ?? 'frb',
      ),
      attribution: json['attribution'] as String? ?? '',
      frbContentHash: (json['frbContentHash'] as num?)?.toInt(),
    ),
  );
}

/// 变身包内核段与核心账本之间的网关接缝。
///
/// **账本唯一性纪律**：选芯账本只有导入核心批 B 的 CoreLibraryManager
/// 一本（core_library.json）。本网关不自己记选芯账、也不自建校验链，
/// 三个绑定点已在 S2 全部换成账本实现（不许第二本账）：
/// - [verifyKernel] → FRB 走 CoreLibraryManager.checkCoreContract
///   （指纹注册表门）；Moyi 走 CoreLibraryManager.checkMoyiCoreContract
///   （注册表第二协议种：符号门＋coreInfo 动态握手）。
/// - [stageKernel] → FRB 走 CoreLibraryManager.importDownloadedCore、
///   Moyi 走 CoreLibraryManager.importDownloadedMoyiCore——同一条
///   复制→静态检→只读→契约检→入账链，暂存落点就是账本的受管目录。
/// - [clearStagedKernel] → CoreLibraryManager.restoreBundledCore
///   （恢复内置时选芯回滚归账本；变身账本只记包级状态）。
/// 变身账本（transform_state.json）记的内核段状态永远是「已入账本
/// 待下个进程生效」，不是选芯结论。
abstract class TransformCoreGateway {
  /// 只对拍不落盘：核一颗芯文件与包清单内核段合不合。
  Future<CoreAttribution> verifyKernel(File file, TransformKernelSpec spec);

  /// 对拍＋入账：验妥后把芯文件交给核心账本受管，等下个进程生效。
  Future<StagedKernel> stageKernel(File file, TransformKernelSpec spec);

  /// 查这颗芯在不在核心账本的受管目录里（市场装芯、核心库
  /// 导入落的都是账本受管文件）：在位回文件，不在位回 null。
  /// 查询本身出错也回 null——「查不到」不许演成变身失败，
  /// 缺芯提示由编排层统一出。
  Future<File?> findManagedKernel(TransformKernelSpec spec);

  /// 清暂存（恢复内置时调用）：选芯回滚归核心账本。
  Future<void> clearStagedKernel();
}

/// 网关实现：全部对拍与入账都委托核心账本（构造可注入账本实例
/// 供单测，生产用 [CoreLibraryManager.instance]）。
class LocalTransformCoreGateway implements TransformCoreGateway {
  LocalTransformCoreGateway({
    CoreLibraryManager? manager,
    LibraryProbe? probe,
  }) : _manager = manager ?? CoreLibraryManager.instance,
       _probe = probe ?? const FfiLibraryProbe();

  final CoreLibraryManager _manager;
  final LibraryProbe _probe;

  TransformCoreException _mapImportFailure(CoreLibraryImportException error) =>
      TransformCoreException(error.detail ?? error.message);

  @override
  Future<CoreAttribution> verifyKernel(
    File file,
    TransformKernelSpec spec,
  ) async {
    if (!await file.exists()) {
      throw const TransformCoreException('核心库文件不存在');
    }
    try {
      switch (spec.protocol) {
        case TransformKernelProtocol.frb:
          final kind = _manager.checkCoreContract(file.path);
          // 账本的门只认「指纹在册」；包清单还声明了期望指纹时，
          // 网关再核一遍芯自报与清单声明是否一致（包级一致性，
          // 不是第二道注册表门）。自报值用探针读回填归属记录。
          final library = _probe.open(file.path);
          final int actual;
          try {
            actual = library.frbContentHash();
          } finally {
            library.close();
          }
          if (spec.frbContentHash != null && actual != spec.frbContentHash) {
            throw TransformCoreException(
              '核心指纹对不上：清单声明 ${spec.frbContentHash}，芯自报 $actual',
            );
          }
          return CoreAttribution(
            protocol: spec.protocol,
            attribution: kind.label,
            frbContentHash: actual,
          );
        case TransformKernelProtocol.moyiFfi:
          final kind = _manager.checkMoyiCoreContract(
            file.path,
            requiredSymbols: spec.requiredSymbols,
            handshakeAction: spec.handshakeAction,
          );
          return CoreAttribution(
            protocol: spec.protocol,
            attribution: kind.label,
          );
      }
    } on CoreLibraryImportException catch (error) {
      throw _mapImportFailure(error);
    }
  }

  @override
  Future<StagedKernel> stageKernel(
    File file,
    TransformKernelSpec spec,
  ) async {
    final attribution = await verifyKernel(file, spec);
    try {
      final result = switch (spec.protocol) {
        TransformKernelProtocol.frb => await _manager.importDownloadedCore(
          file,
        ),
        TransformKernelProtocol.moyiFfi =>
          await _manager.importDownloadedMoyiCore(
            file,
            requiredSymbols: spec.requiredSymbols,
            handshakeAction: spec.handshakeAction,
          ),
      };
      final managed = await _manager.managedCoreFile(result.fileName);
      return StagedKernel(
        fileName: result.fileName,
        stagedPath: managed.path,
        attribution: attribution,
      );
    } on CoreLibraryImportException catch (error) {
      throw _mapImportFailure(error);
    }
  }

  @override
  Future<File?> findManagedKernel(TransformKernelSpec spec) async {
    try {
      final file = await _manager.managedCoreFile(spec.libraryFileName);
      return await file.exists() ? file : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> clearStagedKernel() => _manager.restoreBundledCore();
}
