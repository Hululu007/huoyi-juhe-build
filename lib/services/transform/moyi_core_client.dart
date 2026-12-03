import '../moyi_transport.dart';

/// 变身包网关层的火蚁芯客户端：全壳与一颗已选定的火蚁芯打交道的
/// 唯一入口（业务调用面收敛在此，页面与业务代码不许直摸
/// [MoyiTransport] 的 FFI，更不许直摸 MoyiRequest 符号）。
///
/// 生命周期：核心账本在启动时按 core_library.json 选芯；若选中的
/// 是 Moyi 芯，backend_transport 在内置 FRB 绑定就绪后用账本里的
/// 受管路径建本客户端、跑 initialize 握手并登记到 [live]；握手
/// 失败由账本回滚、本槽位保持 null——调用方据此知道火蚁芯没顶班，
/// 不许拿一个没握手过的客户端硬调业务动作。
class MoyiCoreClient {
  MoyiCoreClient({required String path}) : _transport = MoyiTransport(path);

  final MoyiTransport _transport;

  /// 本进程已握手就绪的火蚁芯客户端；未变身/未选 Moyi 芯/握手
  /// 失败时为 null。由 backend_transport 的 Moyi 启动支路独占写入。
  static MoyiCoreClient? live;

  MoyiCoreSessionInfo? _sessionInfo;

  /// initialize 握手的结果（芯自报版本/构建号）；未握手为 null。
  MoyiCoreSessionInfo? get sessionInfo => _sessionInfo;

  bool get isReady => _sessionInfo != null;

  /// 激活握手：在应用数据目录 [directory] 让芯建引擎，并做
  /// app_build 动态校验——芯自报的 coreBuild 记入 [sessionInfo]；
  /// 若调用方声明了期望站源形态 [expectAllSources] 且与芯自报
  /// 不符，按火蚁宿主同口径拒（「应用与原生核心的站源版本不
  /// 一致」）。握手不过抛 [MoyiCoreException]（中文原因）。
  Future<MoyiCoreSessionInfo> initialize({
    required String directory,
    String? hostModel,
    bool? expectAllSources,
  }) async {
    final info = await _transport.initialize(
      directory: directory,
      hostModel: hostModel,
    );
    if (expectAllSources != null && info.allSources != expectAllSources) {
      throw const MoyiCoreException('应用与原生核心的站源版本不一致，请使用完整安装包重新安装');
    }
    return _sessionInfo = info;
  }

  /// 动态探针：不经引擎问芯的构建信息（导入/变身契约检用，
  /// 账本的 checkMoyiCoreContract 是权威实现，本方法供网关侧
  /// 展示与诊断）。
  Future<MoyiCoreInfo> coreInfo() => _transport.coreInfo();

  /// 一记业务动作。未握手先抛中文原因，不许裸调——多数业务动作
  /// 在芯侧也会因引擎未建被拒，但网关层先拦一道，原因更准。
  Future<Map<String, dynamic>> call(
    String action, [
    Map<String, dynamic> params = const {},
  ]) {
    if (!isReady) {
      throw const MoyiCoreException('火蚁核心尚未就绪，请重新打开应用');
    }
    return _transport.request(action, params);
  }
}
