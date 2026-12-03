import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:isolate';

import 'package:ffi/ffi.dart';

/// 火蚁芯（Moyi FFI 芯）的第二传输：与 FRB 传输并列的壳内传输层。
///
/// 火蚁芯是 Go 编的 c-shared 库（libmoyi_core.so），只有一对 C 入口：
/// `MoyiRequest(char*) -> char*`（JSON 协议）与 `MoyiFree(char*)`。
/// 请求体是一个 JSON 对象，必须带 `action` 字段；响应是信封
/// `{"ok":true,"data":...}` 或 `{"ok":false,"error":"中文原因",
/// "code":"..."}`。本文件是全壳唯一摸这对 FFI 符号的地方：变身包
/// 网关、核心账本的 Moyi 契约检都只经这里发请求，业务代码不许
/// 直摸 FFI（协议参考：火蚁宿主 lib/core_bridge.dart 的 _nativeRequest
/// 与 Go 芯 native/bridge/main.go，代码自写）。
///
/// 调用形态与火蚁宿主同口径：同步一发在本进程直调（供契约检这类
/// 低频路径），异步一发走 [Isolate.run]（长调用不卡 UI 线程）。
/// Go c-shared 库的运行时不支持卸载，故本传输从不 close 库句柄
/// （与火蚁宿主同口径）；DynamicLibrary.open 对同路径有系统级缓存。

typedef _MoyiRequestNative = ffi.Pointer<Utf8> Function(ffi.Pointer<Utf8>);
typedef _MoyiFreeNative = ffi.Void Function(ffi.Pointer<Utf8>);

/// 火蚁芯调用失败。[message] 是给用户看的中文原因：芯自己回的
/// 错误原样带出（芯的错误文案本就是中文），传输层故障用本层文案。
class MoyiCoreException implements Exception {
  const MoyiCoreException(this.message, {this.code = ''});

  final String message;

  /// 芯回的错误码（如 source_blocked / local_media），可空。
  final String code;

  @override
  String toString() => message;
}

/// `coreInfo` 动作的动态信息：芯的构建号与站源形态。无需引擎
/// 初始化即可问到，是导入/变身契约检的动态握手探针（对应 Go 芯
/// app_build.go 的 coreInfoData——S1 清单里记的 app_build 动态验）。
class MoyiCoreInfo {
  const MoyiCoreInfo({required this.build, required this.allSources});

  /// 芯构建号（Go 侧 coreBuild 注入值，如火蚁现行树为 64）。
  final int build;

  /// 是否全站源形态（false＝仅内置站源的精简形态）。
  final bool allSources;

  factory MoyiCoreInfo.fromData(Map<String, dynamic> data) => MoyiCoreInfo(
    build: (data['build'] as num?)?.toInt() ?? 0,
    allSources: data['allSources'] == true,
  );
}

/// `initialize` 握手的结果：引擎建好后芯自报的版本与构建信息。
class MoyiCoreSessionInfo {
  const MoyiCoreSessionInfo({
    required this.version,
    required this.coreBuild,
    required this.allSources,
    required this.standalone,
  });

  final String version;
  final int coreBuild;
  final bool allSources;
  final bool standalone;

  factory MoyiCoreSessionInfo.fromData(Map<String, dynamic> data) =>
      MoyiCoreSessionInfo(
        version: data['version'] as String? ?? '',
        coreBuild: (data['coreBuild'] as num?)?.toInt() ?? 0,
        allSources: data['allSources'] == true,
        standalone: data['standalone'] == true,
      );
}

/// 一发原始请求：开库→调 MoyiRequest→MoyiFree 释放返回值。
/// 顶层函数，同步/隔离区两路共用。返回芯的原始响应文本。
String moyiRequestRaw(String libraryPath, String body) {
  final ffi.DynamicLibrary library;
  try {
    library = ffi.DynamicLibrary.open(libraryPath);
  } catch (_) {
    throw const MoyiCoreException('系统无法加载该核心库');
  }
  final request = library.lookupFunction<_MoyiRequestNative, _MoyiRequestDart>(
    'MoyiRequest',
  );
  final free = library.lookupFunction<_MoyiFreeNative, _MoyiFreeDart>(
    'MoyiFree',
  );
  final input = body.toNativeUtf8();
  ffi.Pointer<Utf8> output = ffi.nullptr;
  try {
    output = request(input);
    if (output == ffi.nullptr) {
      throw const MoyiCoreException('火蚁核心没有返回结果');
    }
    return output.toDartString();
  } finally {
    malloc.free(input);
    if (output != ffi.nullptr) {
      free(output);
    }
  }
}

typedef _MoyiRequestDart = ffi.Pointer<Utf8> Function(ffi.Pointer<Utf8>);
typedef _MoyiFreeDart = void Function(ffi.Pointer<Utf8>);

/// 指向一颗已落盘的火蚁芯文件的传输会话。
class MoyiTransport {
  const MoyiTransport(this.libraryPath);

  /// 芯文件路径（暂存/受管目录里的 libmoyi_core.so）。
  final String libraryPath;

  /// 解一层信封：ok 为真返回 data 原样；ok 为假抛 [MoyiCoreException]
  /// （芯的中文错误原样带出）；信封本身坏了按本层文案抛。
  static dynamic unwrapEnvelope(String encoded) {
    final Object? decoded;
    try {
      decoded = jsonDecode(encoded);
    } on FormatException {
      throw const MoyiCoreException('火蚁核心返回无法解析');
    }
    if (decoded is! Map) {
      throw const MoyiCoreException('火蚁核心返回无法解析');
    }
    if (decoded['ok'] != true) {
      throw MoyiCoreException(
        decoded['error'] as String? ?? '火蚁核心处理失败，请重试',
        code: decoded['code'] as String? ?? '',
      );
    }
    return decoded['data'];
  }

  static Map<String, dynamic> _asMap(dynamic data) =>
      data is Map ? Map<String, dynamic>.from(data) : <String, dynamic>{};

  /// 同步一发，返回信封 data（任意 JSON 形态）。
  dynamic requestDataSync(
    String action, [
    Map<String, dynamic> params = const {},
  ]) {
    final body = jsonEncode({'action': action, ...params});
    return unwrapEnvelope(moyiRequestRaw(libraryPath, body));
  }

  /// 同步一发，data 按对象取（非对象 data 回空表，与火蚁宿主
  /// _call 的收口同口径）。
  Map<String, dynamic> requestSync(
    String action, [
    Map<String, dynamic> params = const {},
  ]) => _asMap(requestDataSync(action, params));

  /// 异步一发（隔离区执行），返回信封 data。
  Future<dynamic> requestData(
    String action, [
    Map<String, dynamic> params = const {},
    Duration timeout = const Duration(seconds: 70),
  ]) async {
    final body = jsonEncode({'action': action, ...params});
    final encoded = await Isolate.run(
      () => moyiRequestRaw(libraryPath, body),
    ).timeout(timeout, onTimeout: () => throw const MoyiCoreException('站源响应超时，请重试'));
    return unwrapEnvelope(encoded);
  }

  /// 异步一发，data 按对象取。
  Future<Map<String, dynamic>> request(
    String action, [
    Map<String, dynamic> params = const {},
    Duration timeout = const Duration(seconds: 70),
  ]) async => _asMap(await requestData(action, params, timeout));

  /// 动态握手探针（同步）：问芯的构建信息，不触发引擎初始化。
  MoyiCoreInfo coreInfoSync() =>
      MoyiCoreInfo.fromData(requestSync('coreInfo'));

  /// 动态握手探针（异步）。
  Future<MoyiCoreInfo> coreInfo() async =>
      MoyiCoreInfo.fromData(await request('coreInfo'));

  /// 激活握手：让芯在 [directory]（应用数据目录，必须是绝对路径）
  /// 建引擎。引擎是芯进程级单例，重复 initialize 幂等。
  /// [hostModel] 为真机型号提示（红果身份轮换用），可空。
  Future<MoyiCoreSessionInfo> initialize({
    required String directory,
    String? hostModel,
    Duration timeout = const Duration(seconds: 120),
  }) async {
    final data = await request('initialize', {
      'directory': directory,
      if (hostModel != null && hostModel.isNotEmpty) 'hostModel': hostModel,
    }, timeout);
    return MoyiCoreSessionInfo.fromData(data);
  }
}
