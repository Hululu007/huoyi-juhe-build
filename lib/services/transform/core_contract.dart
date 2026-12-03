import 'dart:ffi' as ffi;

import 'transform_pack.dart';

/// 内核对拍结论：这颗芯是什么、靠什么认的。
class CoreAttribution {
  const CoreAttribution({
    required this.protocol,
    required this.attribution,
    this.frbContentHash,
  });

  final TransformKernelProtocol protocol;

  /// 归属标注（如「自研（主）」「上游（兼容）」「火蚁（FFI 芯）」）。
  final String attribution;

  final int? frbContentHash;
}

/// 内核契约不合（中文原因，与导入核心批的失败文案同口径）。
class TransformCoreException implements Exception {
  const TransformCoreException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 本批在案的 FRB 指纹登记（与导入核心批 B 的注册表同源同值）：
/// 107169241＝本树自研芯。**S2 起网关的对拍门已全量改走 B 的
/// knownCoreInterfaces（经 CoreLibraryManager.checkCoreContract /
/// checkMoyiCoreContract），本表与 [CoreContractInspector] 只保留
/// 给夹具级探针测试做独立对拍，不再是任何生产路径的判定依据**，
/// 不另立账本。
const Map<int, String> knownFrbCoreAttributions = {107169241: '自研（主）'};

/// 动态库探针接缝：生产实现走 dart:ffi 真开库查符号，单测可注入
/// 假探针；另有真夹具 .so 走生产探针的实证测试（core_contract_test）。
abstract class LibraryProbe {
  /// 库能否打开（打不开抛 [TransformCoreException] 中文原因）。
  ProbedLibrary open(String path);
}

abstract class ProbedLibrary {
  bool providesSymbol(String symbol);

  /// 读 FRB 内容指纹（frb_get_rust_content_hash）。
  int frbContentHash();

  void close();
}

class FfiLibraryProbe implements LibraryProbe {
  const FfiLibraryProbe();

  @override
  ProbedLibrary open(String path) {
    try {
      return _FfiProbedLibrary(ffi.DynamicLibrary.open(path));
    } catch (_) {
      throw const TransformCoreException('系统无法加载该核心库');
    }
  }
}

class _FfiProbedLibrary implements ProbedLibrary {
  _FfiProbedLibrary(this._library);

  final ffi.DynamicLibrary _library;

  @override
  bool providesSymbol(String symbol) => _library.providesSymbol(symbol);

  @override
  int frbContentHash() {
    final getHash = _library
        .lookupFunction<ffi.Int32 Function(), int Function()>(
          'frb_get_rust_content_hash',
        );
    return getHash();
  }

  @override
  void close() => _library.close();
}

/// 内核对拍器：按包清单的内核段规格核一颗芯文件合不合格。
///
/// - FRB 芯：必须导出 FRB 双符号，指纹必须与清单声明一致且在
///   已知登记内——三样缺一即拒（与 B 的四关口径一致）。
/// - 火蚁 FFI 芯：没有 FRB 指纹可对，靠清单声明的必需符号齐全
///   对号；符号齐只是「协议种对上」——动态握手在账本的
///   checkMoyiCoreContract 里做（S2 已落，本机夹具与宿主架构
///   真芯都实拉过；arm64 真芯动态仍列未验待真机）。生产对拍走
///   网关→账本，本类只供夹具级探针测试。
class CoreContractInspector {
  CoreContractInspector({LibraryProbe? probe}) : _probe = probe ?? const FfiLibraryProbe();

  final LibraryProbe _probe;

  CoreAttribution verify(String path, TransformKernelSpec spec) {
    final library = _probe.open(path);
    try {
      switch (spec.protocol) {
        case TransformKernelProtocol.frb:
          const required = ['frb_get_rust_content_hash', 'frb_dart_fn_deliver_output'];
          if (required.any((symbol) => !library.providesSymbol(symbol))) {
            throw const TransformCoreException('核心接口与当前 App 不兼容');
          }
          final actual = library.frbContentHash();
          if (spec.frbContentHash != null && actual != spec.frbContentHash) {
            throw TransformCoreException(
              '核心指纹对不上：清单声明 ${spec.frbContentHash}，芯自报 $actual',
            );
          }
          final attribution = knownFrbCoreAttributions[actual];
          if (attribution == null) {
            throw TransformCoreException('核心指纹未登记（$actual），拒绝变身');
          }
          return CoreAttribution(
            protocol: spec.protocol,
            attribution: attribution,
            frbContentHash: actual,
          );
        case TransformKernelProtocol.moyiFfi:
          final missing = spec.requiredSymbols
              .where((symbol) => !library.providesSymbol(symbol))
              .toList();
          if (missing.isNotEmpty) {
            throw TransformCoreException(
              '火蚁芯缺必需符号：${missing.join('、')}',
            );
          }
          return CoreAttribution(
            protocol: spec.protocol,
            attribution: '火蚁（FFI 芯）',
          );
      }
    } on TransformCoreException {
      rethrow;
    } catch (_) {
      throw const TransformCoreException('核心接口与当前 App 不兼容');
    } finally {
      library.close();
    }
  }
}
