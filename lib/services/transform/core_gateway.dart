import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'core_contract.dart';
import 'transform_pack.dart';

/// 一颗已验妥、已暂存待生效的内核。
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
/// 一本（core_library.json）。本网关只做「对拍＋暂存」，绝不自己记
/// 选芯账；变身包账本（transform_state.json）记的内核段状态永远是
/// 「已暂存待账本生效」，不是选芯结论。叠栈绑定点（B 落地后逐一换）：
/// - [verifyKernel] → B 的 CoreLibraryManager.checkCoreContract
/// - [stageKernel] 的暂存落点 → B 的 CoreLibraryManager.importDownloadedCore
///   （同一条 复制→静态检→只读→契约检→入账 链，不许第二条校验链）
/// - [clearStagedKernel] → B 的 restoreBundledCore / rollBackImportedCore
abstract class TransformCoreGateway {
  /// 只对拍不落盘：核一颗芯文件与包清单内核段合不合。
  Future<CoreAttribution> verifyKernel(File file, TransformKernelSpec spec);

  /// 对拍＋暂存：验妥后把芯文件收进变身暂存区，等核心账本生效。
  Future<StagedKernel> stageKernel(File file, TransformKernelSpec spec);

  /// 清暂存（恢复内置时调用）：删暂存芯，选芯回滚归核心账本。
  Future<void> clearStagedKernel();
}

/// 本批的网关实现：真对拍（[CoreContractInspector]）＋应用支持目录
/// 下 transform/kernel_staging 暂存。生效（下个进程选这颗芯）由
/// 核心账本在叠栈时接管，见上方绑定点。
class LocalTransformCoreGateway implements TransformCoreGateway {
  LocalTransformCoreGateway({
    CoreContractInspector? inspector,
    Future<Directory> Function()? supportDirectory,
  }) : _inspector = inspector ?? CoreContractInspector(),
       _supportDirectory = supportDirectory ?? getApplicationSupportDirectory;

  final CoreContractInspector _inspector;
  final Future<Directory> Function() _supportDirectory;

  Future<Directory> _stagingDir() async {
    final support = await _supportDirectory();
    final dir = Directory('${support.path}/transform/kernel_staging');
    await dir.create(recursive: true);
    return dir;
  }

  @override
  Future<CoreAttribution> verifyKernel(File file, TransformKernelSpec spec) async {
    if (!await file.exists()) {
      throw const TransformCoreException('核心库文件不存在');
    }
    return _inspector.verify(file.path, spec);
  }

  @override
  Future<StagedKernel> stageKernel(File file, TransformKernelSpec spec) async {
    final attribution = await verifyKernel(file, spec);
    final dir = await _stagingDir();
    final target = File('${dir.path}/${spec.libraryFileName}');
    await file.copy(target.path);
    return StagedKernel(
      fileName: spec.libraryFileName,
      stagedPath: target.path,
      attribution: attribution,
    );
  }

  @override
  Future<void> clearStagedKernel() async {
    final dir = await _stagingDir();
    await for (final entity in dir.list()) {
      if (entity is File) {
        try {
          await entity.delete();
        } on FileSystemException {
          // 已被系统映射的库删不掉时留待进程退出后处理，不阻塞恢复。
        }
      }
    }
  }
}
