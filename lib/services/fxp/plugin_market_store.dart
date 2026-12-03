import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_update.dart';
import '../core_library_manager.dart';
import '../idj_plugin_store.dart';
import '../live_subscriptions.dart';
import '../public_folder.dart';
import '../source_registry.dart';
import '../transform/transform_market_binding.dart';
import '../transform/transform_pack.dart';
import 'ds_packages.dart';
import 'fxp_package.dart';
import 'market_compat.dart';
import 'market_core.dart';

/// 插件市场（鸿蒙口径的市场界面 + 凡人自己的落地方式）。
///
/// 市场索引只有一个来源：凡人/火蚁共用的 apk 插件仓库
/// `fanren-apk-plugins`，条目是 FXPK（fxp1）包或 `.idjplugin` 文本包。
/// 安装不另起运行时——把包里的载荷翻译成本树已有的东西：
///
/// - py 载荷（`assets/stations/py/*.py`）→ [SourceRegistry.addPyImport]，
///   装完即进站点列表，直接能选源、能播放（Python 桥在本包内已具备）。
/// - `.idjplugin`（JSON 脚本包）→ idj 插件仓库，装完由 idj 运行时接管。
/// - 直播/模块/jar 载荷：本树没有对应消费端，安装时如实报「本机不支持」，
///   绝不装完假活。
///
/// 索引缓存落 SharedPreferences，断网时用上一次的；下载按条目 sha256
/// 校验，哈希不符拒装（损坏包不落盘）。
///
/// 索引顶层另有 `cores` 数组（核心库段，C 件）：旧版解析只读
/// `plugins`、不认这段；核心条目走 [MarketCoreEntry] 严校验模型，
/// 与插件条目分开存放、分开计数（不进插件兼容点口径），点装走
/// [installCore]——预检与导入全部经导入核心批 B 的共用接口
/// （checkCoreContract / importDownloadedCore），不另起校验。
///
/// DS 原生条目（带 `type` 字段）中已支持的三形态走各自的分发
/// （DS 插件支持第一批，校验口径是 DS 登记的 md5，见 ds_packages）：
/// - apk/app 真·独立应用 → 落临时 .apk 后走系统安装器（自更新同
///   通道），台账只记「已调起安装」，不冒充已装好；
/// - live/app 直播配置 JSON → 逐条落 [LiveSubscriptionStore]；
/// - source 游戏资源包（nes-games/j2me-games）→ 解压落共享目录
///   dsplayer/game/（包内 source.json 的 target/desc 定版落点）。

/// 市场索引地址（单一来源，与插件仓库同仓）。
const String kPluginMarketIndexUrl =
    'https://raw.githubusercontent.com/hoyittvggfh45/fanren-apk-plugins/main/index.json';

/// GitHub 加速前缀候选：直连失败按顺序重试（与市场同口径）。
const List<String> kPluginMarketProxies = <String>[
  'https://gh-proxy.com/',
  'https://gh-proxy.playdreamer.cn/',
];

/// 市场里的一个插件条目。
class MarketPluginEntry {
  const MarketPluginEntry({
    required this.pluginId,
    required this.name,
    required this.version,
    required this.url,
    required this.format,
    required this.sha256,
    required this.size,
    required this.stations,
    required this.category,
    required this.updatedAt,
    this.entryType = '',
    this.md5 = '',
    this.platforms = const [],
    this.pkg = '',
  });

  final String pluginId;
  final String name;
  final String version;
  final String url;
  final String format;
  final String sha256;
  final int size;
  final int stations;

  /// 仓库分类（影视 / 直播 / 听书 / 短剧 / 模块 / idj / app / env …）。
  final String category;
  final String updatedAt;

  /// 鸿蒙（DS）原生条目的形态字段（import/apk/server/source/
  /// live）：只有 DS 条目带这个字段，FXPK 与 idj 条目为空——兼容
  /// 判定据此分两家（见 market_compat.dart）。
  final String entryType;

  /// DS 条目的登记校验和（DS 格式只有 md5，没有 sha256）：
  /// DS 分发分支据此校验（口径见 ds_packages.dart）。
  final String md5;

  /// 条目声明的平台（android / win32）：DS 条目带，FXPK/idj 无。
  final List<String> platforms;

  /// DS 独立应用条目声明的安卓包名（部分条目带）：装后核对身份
  /// 的兜底（首选是安装包归档信息实读）。
  final String pkg;

  /// FXPK 二进制包（市场里的 `.exe` 分发名）。
  bool get isFxp => format == 'fxp1' || url.endsWith('.exe');

  /// 文本插件包（`.idjplugin`）。
  bool get isIdj => !isFxp;

  /// 兼容判定（绿点/红点，口径见 market_compat.dart）：鸿蒙影视
  /// 能装能用的是 py 站点包与 idj 文本包；jar/直播/模块/海阔包与
  /// 鸿蒙（DS）原生条目在本应用没有消费端。
  MarketCompatVerdict get marketCompat => classifyMarketCompat(
        format: format,
        url: url,
        pluginId: pluginId,
        entryType: entryType,
        category: category,
        platforms: platforms,
      );

  /// 本树能不能真的用上（= 兼容判定绿点）。
  bool get installable => marketCompat.universal;

  /// 给人看的不支持原因（可装的条目返回空串）。
  String get unsupportedReason => marketCompat.reason;

  static MarketPluginEntry? fromJson(Map<String, dynamic> raw) {
    final id = '${raw['pluginId'] ?? raw['id'] ?? ''}'.trim();
    final url = '${raw['url'] ?? ''}'.trim();
    if (id.isEmpty || url.isEmpty) return null;
    return MarketPluginEntry(
      pluginId: id,
      name: '${raw['name'] ?? id}'.trim(),
      version: '${raw['version'] ?? ''}'.trim(),
      url: url,
      format: '${raw['format'] ?? ''}'.trim(),
      sha256: '${raw['sha256'] ?? ''}'.trim().toLowerCase(),
      size: raw['size'] is num ? (raw['size'] as num).toInt() : 0,
      stations: raw['stations'] is num ? (raw['stations'] as num).toInt() : 0,
      category: '${raw['category'] ?? ''}'.trim(),
      updatedAt: '${raw['updatedAt'] ?? ''}'.trim(),
      entryType: '${raw['type'] ?? ''}'.trim(),
      md5: '${raw['md5'] ?? ''}'.trim().toLowerCase(),
      platforms: [
        for (final p in raw['platforms'] as List? ?? const [])
          '$p'.trim(),
      ].where((p) => p.isNotEmpty).toList(),
      pkg: '${raw['pkg'] ?? ''}'.trim(),
    );
  }
}

/// 安装结果（界面据此给中文文案，不露技术原文）。
class MarketInstallOutcome {
  const MarketInstallOutcome({
    required this.ok,
    required this.message,
    this.addedSites = 0,
  });

  final bool ok;
  final String message;
  final int addedSites;
}

/// 安装进度回调：0..1 + 阶段文案。
typedef MarketProgress = void Function(double value, String label);

/// 市场数据层。
class PluginMarketStore {
  PluginMarketStore._();

  static final PluginMarketStore instance = PluginMarketStore._();

  static const String _cacheKey = 'fxp_market_cache_v1';
  static const String _installedKey = 'fxp_market_installed_v1';

  /// DS 条目的安装台账（与 FXPK 的版本表分开存：DS 三形态各自要
  /// 记的东西不同——apk 记包名、live 记订阅 id、资源包记落盘
  /// 目录）。[installedVersions] 对外合并两表，界面口径不变。
  static const String _dsLedgerKey = 'ds_market_ledger_v1';

  /// 测试注入：非空时下载走它代替真实 HTTP（与
  /// LiveSubscriptionStore.fetchTextForTest 同风格）。
  @visibleForTesting
  static Future<List<int>?> Function(MarketPluginEntry entry)?
      downloadBytesForTest;

  /// 测试注入：DS 资源包的共享根 / 全部文件访问三件套。
  @visibleForTesting
  static Future<String> Function()? dsPublicRootForTest;
  @visibleForTesting
  static Future<bool> Function()? dsAllFilesAccessForTest;
  @visibleForTesting
  static Future<bool> Function()? dsRequestAccessForTest;

  /// 测试注入：DS apk 分发用的更新桥（通道 mock）。
  @visibleForTesting
  static AppUpdateBridge? appUpdateBridgeForTest;

  /// 测试注入：核心条目下载走它代替真实 HTTP。
  @visibleForTesting
  static Future<List<int>?> Function(MarketCoreEntry entry)?
      coreDownloadBytesForTest;

  /// 测试注入：核心点装预检的本机 ABI（缺省走 Abi.current()）。
  @visibleForTesting
  static String? coreAbiForTest;

  /// 测试注入：核心点装预检的当前壳版本（缺省走更新桥 appInfo）。
  @visibleForTesting
  static AppVersion? coreShellVersionForTest;

  /// 变身包市场绑定（S4 接线）：生产装配（TransformRuntime）把
  /// 变身管理器的市场绑定注入这里，市场据此定三件事——已装分账
  /// 读哪本账、货架列哪个归属段、索引拉哪个地址。未注入（测试/
  /// 未装配）时一律按内置包处理：分账走历史键、归属段全量、
  /// 索引走历史常量，与变身机制落地前逐字一致。
  static TransformMarketBinding? boundMarketBinding;

  @visibleForTesting
  static void resetTestHooks() {
    downloadBytesForTest = null;
    dsPublicRootForTest = null;
    dsAllFilesAccessForTest = null;
    dsRequestAccessForTest = null;
    appUpdateBridgeForTest = null;
    coreDownloadBytesForTest = null;
    coreAbiForTest = null;
    coreShellVersionForTest = null;
    boundMarketBinding = null;
  }

  List<MarketPluginEntry> _entries = const <MarketPluginEntry>[];
  List<MarketCoreEntry> _coreEntries = const <MarketCoreEntry>[];
  String _indexName = '';
  bool _loading = false;

  List<MarketPluginEntry> get entries => _entries;

  /// 核心库段条目（与插件条目分开：不进兼容点计数）。
  List<MarketCoreEntry> get coreEntries => _coreEntries;
  String get indexName => _indexName;
  bool get loading => _loading;

  /// 当前生效的市场段（索引＋归属段＋市场名）：绑定未注入时为
  /// 内置包市场段。市场页与本类的账/段/址都只认这一处，不许
  /// 各处另记「现在是哪个包的市场」。
  TransformMarketSpec get activeMarketSpec =>
      boundMarketBinding?.current ?? builtinPackManifest.market;

  /// 当前归属段可见的插件条目（呈现口径见 market_compat 的
  /// marketEntryInSection）：内置段全量、火蚁段只列 .exe 仓
  /// 口径条目。未变身时与 [entries] 逐条一致。核心条目不按
  /// 归属段分（核心是壳级单槽，见已装核心账的注释）。
  List<MarketPluginEntry> get entriesInActiveSection {
    final section = activeMarketSpec.section;
    return _entries
        .where(
          (entry) => marketEntryInSection(
            format: entry.format,
            url: entry.url,
            entryType: entry.entryType,
            section: section,
          ),
        )
        .toList(growable: false);
  }

  /// 当前生效包 id（已装分账的归属）：绑定未注入时为内置包。
  String get _activePackId =>
      boundMarketBinding?.ownerPackId ?? builtinPackId;

  /// 已装账的物理键：内置包沿用历史键（存量数据与既有口径
  /// 一字不动）；其它包在历史键后加 S1 钉死的分账键
  /// （installed@<包id>）作后缀——一包一本账，切换只换读哪本，
  /// 不删不改别包的账（用户定版：只隔离不删除）。
  String _ledgerKeyForPack(String base) {
    final packId = _activePackId;
    if (packId == builtinPackId) return base;
    return '${base}__${TransformMarketBinding.installedLedgerKey(packId)}';
  }

  String get _activeInstalledKey => _ledgerKeyForPack(_installedKey);
  String get _activeDsLedgerKey => _ledgerKeyForPack(_dsLedgerKey);

  /// 索引地址：以当前包市场段为准（内置与火蚁两包现行同址，
  /// 未变身时即历史常量）。索引缓存键不按地址分——两包同址
  /// 时共用一份缓存正是期望行为；将来某包改指别址，须先给
  /// 缓存键加地址维度（登记在 S4 报告）。
  String get _effectiveIndexUrl {
    final url = activeMarketSpec.indexUrl.trim();
    return url.isEmpty ? kPluginMarketIndexUrl : url;
  }

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  /// 已装记录：pluginId → 装上的版本（FXPK/idj 的版本表 + DS
  /// 台账合并；DS 的 apk 只表示「已调起安装」，见台账口径）。
  Future<Map<String, String>> installedVersions() async {
    final prefs = await _prefs;
    final result = <String, String>{};
    final raw = prefs.getString(_activeInstalledKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          result.addAll(decoded.map((k, v) => MapEntry('$k', '$v')));
        }
      } catch (_) {
        // 记录损坏当没装过：界面会重新给「安装」，不会卡在假已装。
      }
    }
    final ledger = await _dsLedger();
    for (final entry in ledger.entries) {
      final version = entry.value['version'];
      if (version is String && version.isNotEmpty) {
        result[entry.key] = version;
      }
    }
    return result;
  }

  /// DS 安装台账全表：pluginId → 记录（kind/version + 各形态
  /// 自带字段）。记录损坏当空表，不掀市场页。
  Future<Map<String, Map<String, dynamic>>> _dsLedger() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_activeDsLedgerKey);
    if (raw == null || raw.isEmpty) return <String, Map<String, dynamic>>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return decoded.map(
          (k, v) => MapEntry(
            '$k',
            v is Map
                ? Map<String, dynamic>.from(v)
                : <String, dynamic>{},
          ),
        );
      }
    } catch (_) {
      // 同上：损坏当没装过。
    }
    return <String, Map<String, dynamic>>{};
  }

  Future<void> _writeDsLedger(Map<String, Map<String, dynamic>> value) async {
    final prefs = await _prefs;
    await prefs.setString(_activeDsLedgerKey, jsonEncode(value));
  }

  Future<void> _recordDsInstall(
    MarketPluginEntry entry,
    Map<String, dynamic> record,
  ) async {
    final ledger = await _dsLedger();
    ledger[entry.pluginId] = {'version': entry.version, ...record};
    await _writeDsLedger(ledger);
  }

  Future<void> _writeInstalled(Map<String, String> value) async {
    final prefs = await _prefs;
    await prefs.setString(_activeInstalledKey, jsonEncode(value));
  }

  /// 市场装过的核心记录：pluginId → coreVersion。与插件的已装表
  /// 分开存（核心的真账本是核心日记，这里只记市场卡要显的
  /// 「已导入哪一版」）；记录损坏当没装过。
  /// 核心账不按包分账（与插件分账口径不同，是有意的）：核心在
  /// 壳里是单槽，导入/回滚/顶班全走核心日记那一本账，变身切的
  /// 是包清单钉的芯、不是市场装的芯——这里若按包记两份，会与
  /// 日记的实况对不上（卡上写着已装、日记里不是那颗）。插件
  /// 分账分的是「装了哪些插件」的市场账，落地的站点/订阅是
  /// 数据、跟随不隔离，两者口径不要混。
  static const String _coreInstalledKey = 'fxp_market_cores_installed_v1';

  Future<Map<String, String>> installedCoreVersions() async {
    final prefs = await _prefs;
    final raw = prefs.getString(_coreInstalledKey);
    if (raw == null || raw.isEmpty) return <String, String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return decoded.map((k, v) => MapEntry('$k', '$v'));
      }
    } catch (_) {
      // 同插件表口径：损坏当没装过。
    }
    return <String, String>{};
  }

  Future<void> _recordCoreInstall(MarketCoreEntry entry) async {
    final installed = await installedCoreVersions();
    installed[entry.pluginId] = entry.coreVersion;
    final prefs = await _prefs;
    await prefs.setString(_coreInstalledKey, jsonEncode(installed));
  }

  /// 读索引：优先缓存，[refresh] 时走网络；网络失败回退缓存。
  Future<List<MarketPluginEntry>> load({bool refresh = false}) async {
    if (_loading) return _entries;
    _loading = true;
    try {
      final prefs = await _prefs;
      if (!refresh) {
        final cached = prefs.getString(_cacheKey);
        if (cached != null && cached.isNotEmpty) {
          final parsed = _parseIndexText(cached);
          if (parsed != null) {
            _entries = parsed.plugins;
            _coreEntries = parsed.cores;
            _indexName = parsed.name;
            return _entries;
          }
        }
      }
      final text = await _fetchIndexText();
      if (text != null) {
        final parsed = _parseIndexText(text);
        if (parsed != null) {
          _entries = parsed.plugins;
          _coreEntries = parsed.cores;
          _indexName = parsed.name;
          await prefs.setString(_cacheKey, text);
          return _entries;
        }
      }
      final cached = prefs.getString(_cacheKey);
      if (cached != null && cached.isNotEmpty) {
        final parsed = _parseIndexText(cached);
        if (parsed != null) {
          _entries = parsed.plugins;
          _coreEntries = parsed.cores;
          _indexName = parsed.name;
          return _entries;
        }
      }
      return _entries;
    } finally {
      _loading = false;
    }
  }

  ({
    String name,
    List<MarketPluginEntry> plugins,
    List<MarketCoreEntry> cores,
  })? _parseIndexText(String text) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is! Map) return null;
      final rows = decoded['plugins'];
      if (rows is! List) return null;
      final plugins = <MarketPluginEntry>[];
      for (final row in rows) {
        if (row is! Map) continue;
        final entry = MarketPluginEntry.fromJson(Map<String, dynamic>.from(row));
        if (entry != null) plugins.add(entry);
      }
      // cores 段：没有这段的旧索引按空段处理；段内条目走严校验，
      // 缺核心名称等必填字段的条目整条丢弃（判无效，不顶替）。
      final cores = <MarketCoreEntry>[];
      final coreRows = decoded['cores'];
      if (coreRows is List) {
        for (final row in coreRows) {
          if (row is! Map) continue;
          final entry =
              MarketCoreEntry.fromJson(Map<String, dynamic>.from(row));
          if (entry != null) cores.add(entry);
        }
      }
      return (
        name: '${decoded['name'] ?? '插件市场'}',
        plugins: plugins,
        cores: cores,
      );
    } catch (_) {
      return null;
    }
  }

  Future<String?> _fetchIndexText() async {
    for (final url in <String>[
      _effectiveIndexUrl,
      for (final proxy in kPluginMarketProxies) '$proxy$_effectiveIndexUrl',
    ]) {
      try {
        final res = await http
            .get(Uri.parse(url))
            .timeout(const Duration(seconds: 20));
        if (res.statusCode == 200 && res.body.length > 64) return res.body;
      } catch (_) {
        // 换下一个前缀，直连失败才用加速。
      }
    }
    return null;
  }

  /// 安装一个条目：下载 → 校验 → 解包 → 按载荷类型落进本树。
  Future<MarketInstallOutcome> install(
    MarketPluginEntry entry, {
    MarketProgress? onProgress,
  }) async {
    final reason = entry.unsupportedReason;
    if (reason.isNotEmpty) {
      return MarketInstallOutcome(ok: false, message: reason);
    }
    onProgress?.call(0.02, '正在连接插件源…');
    final bytes = await _download(entry, onProgress: onProgress);
    if (bytes == null) {
      return const MarketInstallOutcome(
        ok: false,
        message: '下载失败，检查网络后重试',
      );
    }
    // DS 原生条目走自己的分发（md5 校验 + 按形态落地），不进
    // sha256/FXPK 路。
    if (entry.entryType.isNotEmpty) {
      return _installDsEntry(bytes, entry, onProgress: onProgress);
    }
    if (entry.sha256.isNotEmpty) {
      onProgress?.call(0.55, '正在校验文件…');
      final digest = sha256.convert(bytes).toString();
      if (digest != entry.sha256) {
        return const MarketInstallOutcome(
          ok: false,
          message: '文件校验没通过，已放弃安装',
        );
      }
    }

    if (entry.isIdj) {
      onProgress?.call(0.65, '正在安装插件…');
      return _installIdjBytes(bytes, entry);
    }

    onProgress?.call(0.6, '正在解包…');
    final parsed = () {
      try {
        return parseFxpPackage(bytes);
      } catch (_) {
        return null;
      }
    }();
    if (parsed == null) {
      return const MarketInstallOutcome(
        ok: false,
        message: '这个包不是本机能识别的插件格式',
      );
    }
    onProgress?.call(0.75, '正在释放文件…');
    return _installFxpPackage(parsed.manifest, parsed.files, entry,
        onProgress: onProgress);
  }

  /// 安装一个核心条目（核心库段）：顺序钉死——
  /// 1. 元数据预检（下载前），三道门与凡人侧同口径同序：
  ///    归属门 → 指纹门 → 版本门（本线另有 ABI 门，夹在指纹门与
  ///    版本门之间）。归属门最先：两家自家芯指纹同值，指纹门
  ///    分不出归属，外来芯必须在归属门就拒，零下载零导入；
  ///    协议形态（protocol 非 frb）在归属门之前先拦——解析层
  ///    已整条跳过，这里防直接构造的条目；
  /// 2. 下载 → sha256 验校验值；
  /// 3. 落临时文件后走 B 的共用预检 [CoreLibraryManager.checkCoreContract]
  ///    对真文件验契约（条目自报指纹与芯自报不一致在这里现形）；
  /// 4. 走 B 的 [CoreLibraryManager.importDownloadedCore] 同链导入
  ///    （与选文件导入同一套校验/日记/回滚），核心名称同源写进
  ///    日记；生效要重启，由界面在成功后给二选一。
  Future<MarketInstallOutcome> installCore(
    MarketCoreEntry entry, {
    MarketProgress? onProgress,
  }) async {
    onProgress?.call(0.02, '正在核对核心…');
    if (entry.protocol != 'frb') {
      return const MarketInstallOutcome(
        ok: false,
        message: '核心接口与当前 App 不兼容：这颗核心不是 FRB 形态，本机装不了，已拦下',
      );
    }
    if (entry.isForeignShell) {
      return MarketInstallOutcome(
        ok: false,
        message: '核心接口与当前 App 不兼容：这颗核心归属「${entry.shellDisplayName}」，'
            '不是鸿蒙影视的核心，装上会缺功能，已拦下',
      );
    }
    if (entry.interfaceKind == null) {
      return MarketInstallOutcome(
        ok: false,
        message: '核心接口与当前 App 不兼容：这颗核心的指纹不在本机登记内，已拦下',
      );
    }
    final abi = coreAbiForTest ?? currentCoreAbi();
    if (abi.isEmpty || abi != entry.abi) {
      return const MarketInstallOutcome(
        ok: false,
        message: '核心库架构与本机不匹配，已拦下',
      );
    }
    if (entry.shellCompat.isNotEmpty) {
      final shell = coreShellVersionForTest ??
          await (appUpdateBridgeForTest ?? AppUpdateBridge.instance)
              .currentVersion();
      if (!coreShellCompatAllows(entry.shellCompat, shell)) {
        return MarketInstallOutcome(
          ok: false,
          message: '这颗核心不适用于当前 App 版本（需要 ${entry.shellCompat}），已拦下',
        );
      }
    }
    final bytes = await _downloadCoreBytes(entry, onProgress: onProgress);
    if (bytes == null) {
      return const MarketInstallOutcome(
        ok: false,
        message: '下载失败，检查网络后重试',
      );
    }
    onProgress?.call(0.55, '正在校验文件…');
    if (sha256.convert(bytes).toString() != entry.sha256) {
      return const MarketInstallOutcome(
        ok: false,
        message: '文件校验没通过，已放弃安装',
      );
    }
    File? staged;
    try {
      final support = await getApplicationSupportDirectory();
      final dir = Directory('${support.path}/market_core_staging');
      await dir.create(recursive: true);
      final extension = Platform.isWindows
          ? 'dll'
          : Platform.isMacOS
              ? 'dylib'
              : 'so';
      staged = File('${dir.path}/${entry.pluginId}.$extension');
      await staged.writeAsBytes(bytes, flush: true);
      onProgress?.call(0.7, '正在验核心契约…');
      final manager = CoreLibraryManager.instance;
      // 预检对真文件开库读指纹：与导入链里第四关同口径、同文案。
      manager.checkCoreContract(staged.path);
      onProgress?.call(0.85, '正在导入核心…');
      final result = await manager.importDownloadedCore(
        staged,
        displayName: entry.name,
      );
      await _recordCoreInstall(entry);
      return MarketInstallOutcome(
        ok: true,
        message: result.pendingRestart
            ? '「${entry.name}」已导入，重启 App 后生效'
            : '「${entry.name}」已导入',
      );
    } on CoreLibraryImportException catch (error) {
      return MarketInstallOutcome(ok: false, message: error.message);
    } catch (_) {
      return const MarketInstallOutcome(
        ok: false,
        message: '导入核心失败，请稍后重试',
      );
    } finally {
      try {
        if (staged != null && await staged.exists()) await staged.delete();
      } catch (_) {
        // 临时文件删不掉不影响导入结果（导入链已把芯拷进私有目录）。
      }
    }
  }

  Future<List<int>?> _downloadCoreBytes(
    MarketCoreEntry entry, {
    MarketProgress? onProgress,
  }) async {
    final injected = coreDownloadBytesForTest;
    if (injected != null) return injected(entry);
    final base = Uri.parse(_effectiveIndexUrl);
    final target = base.resolve(entry.url).toString();
    for (final url in <String>[
      target,
      for (final proxy in kPluginMarketProxies) '$proxy$target',
    ]) {
      try {
        onProgress?.call(0.1, '正在下载…');
        final res = await http
            .get(Uri.parse(url))
            .timeout(const Duration(seconds: 45));
        if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
          onProgress?.call(0.5, '下载完成');
          return res.bodyBytes;
        }
      } catch (_) {
        // 换下一个前缀。
      }
    }
    return null;
  }

  Future<List<int>?> _download(
    MarketPluginEntry entry, {
    MarketProgress? onProgress,
  }) async {
    final injected = downloadBytesForTest;
    if (injected != null) return injected(entry);
    final base = Uri.parse(_effectiveIndexUrl);
    final target = base.resolve(entry.url).toString();
    for (final url in <String>[
      target,
      for (final proxy in kPluginMarketProxies) '$proxy$target',
    ]) {
      try {
        onProgress?.call(0.1, '正在下载…');
        final res = await http
            .get(Uri.parse(url))
            .timeout(const Duration(seconds: 45));
        if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
          onProgress?.call(0.5, '下载完成');
          return res.bodyBytes;
        }
      } catch (_) {
        // 换下一个前缀。
      }
    }
    return null;
  }

  /// 文本插件包（.idjplugin）：交 idj 仓库装，装完进插件区。
  Future<MarketInstallOutcome> _installIdjBytes(
    List<int> bytes,
    MarketPluginEntry entry,
  ) async {
    try {
      final text = utf8.decode(bytes, allowMalformed: true);
      final registry = SourceRegistry.instance;
      await registry.load();
      final plugin = await registry.idjStore.installBundleText(text);
      final installed = await installedVersions();
      installed[entry.pluginId] = entry.version;
      await _writeInstalled(installed);
      return MarketInstallOutcome(
        ok: true,
        message: '${plugin.entry.name} 已安装',
        addedSites: 1,
      );
    } catch (error) {
      return MarketInstallOutcome(
        ok: false,
        message: '安装失败：${idjPluginUserErrorText(error, '插件包不完整')}',
      );
    }
  }

  /// FXPK 包：py 载荷 → py 站点；其余载荷如实报不支持。
  Future<MarketInstallOutcome> _installFxpPackage(
    FxpManifest manifest,
    Map<String, List<int>> files,
    MarketPluginEntry entry, {
    MarketProgress? onProgress,
  }) async {
    final registry = SourceRegistry.instance;
    await registry.load();
    var added = 0;
    final skipped = <String>[];
    for (final row in manifest.stations) {
      // 格式层里 py 站点行的 kind 值就是 pyImport（不是 py）；
      // jar/直播行本版没有消费端，按不支持跳过并如实计数。
      if (row.kind != 'pyImport' || row.file.isEmpty) {
        skipped.add(row.name);
        continue;
      }
      final payload = files['$fxpPyDir/${row.file}'];
      if (payload == null) {
        skipped.add(row.name);
        continue;
      }
      final source = utf8.decode(payload, allowMalformed: true);
      try {
        await registry.addPyImport(
          row.name,
          source,
          contentType: _contentTypeOf(row.zone),
          fileBaseName: '${manifest.pluginId}_${row.id}',
        );
        added++;
      } catch (_) {
        skipped.add(row.name);
      }
    }
    if (added == 0) {
      return MarketInstallOutcome(
        ok: false,
        message: skipped.isEmpty
            ? '包里没有能用的站点'
            : '包里的站点格式本机不支持（${skipped.length} 个未导入）',
      );
    }
    onProgress?.call(0.95, '正在登记站点…');
    final installed = await installedVersions();
    installed[entry.pluginId] = entry.version;
    await _writeInstalled(installed);
    return MarketInstallOutcome(
      ok: true,
      message: skipped.isEmpty
          ? '已装好 $added 个站点'
          : '已装好 $added 个站点，${skipped.length} 个跳过',
      addedSites: added,
    );
  }

  /// DS 原生条目分发：先按 DS 登记口径验完整性（md5 硬关），再
  /// 按形态落地。能走到这里的都是兼容判定绿点的形态；其余形态
  /// 在 install() 入口已被拒装，不会进来。
  Future<MarketInstallOutcome> _installDsEntry(
    List<int> bytes,
    MarketPluginEntry entry, {
    MarketProgress? onProgress,
  }) async {
    onProgress?.call(0.55, '正在校验文件…');
    final integrityError = verifyDsPackageIntegrity(
      bytes,
      md5Hex: entry.md5,
      size: entry.size,
    );
    if (integrityError != null) {
      return MarketInstallOutcome(ok: false, message: integrityError);
    }
    onProgress?.call(0.65, '正在安装…');
    return switch (entry.entryType) {
      'apk' => _installDsApk(bytes, entry, onProgress: onProgress),
      'live' => _installDsLive(bytes, entry),
      'source' => _installDsResource(bytes, entry, onProgress: onProgress),
      _ => MarketInstallOutcome(ok: false, message: entry.unsupportedReason),
    };
  }

  /// DS-1 真·独立 APK：落应用支持目录的临时 .apk → 读归档信息
  /// 核对包名 → 走自更新同一条系统安装器通道。用户在系统界面里
  /// 取消安装无法回知，所以台账与文案只记「已调起安装」。
  Future<MarketInstallOutcome> _installDsApk(
    List<int> bytes,
    MarketPluginEntry entry, {
    MarketProgress? onProgress,
  }) async {
    try {
      final support = await getApplicationSupportDirectory();
      final dir = Directory('${support.path}/market_ds_apk');
      await dir.create(recursive: true);
      final file = File('${dir.path}/${entry.pluginId}.apk');
      await file.writeAsBytes(bytes, flush: true);
      final bridge = appUpdateBridgeForTest ?? AppUpdateBridge.instance;
      final info = await bridge.apkInfo(file.path);
      final pkgName = info?.packageName ?? entry.pkg;
      onProgress?.call(0.85, '正在打开系统安装…');
      final error = await bridge.installApk(file.path);
      if (error != null) {
        // install_permission 等失败口径由桥给中文文案，原样转达，
        // 不登记台账（还没装成）。
        return MarketInstallOutcome(ok: false, message: error.message);
      }
      await _recordDsInstall(entry, {
        'kind': 'apk',
        if (pkgName.isNotEmpty) 'pkg': pkgName,
        'path': file.path,
      });
      return MarketInstallOutcome(
        ok: true,
        message: '已调起系统安装「${entry.name}」，请在安装界面完成安装',
      );
    } catch (error) {
      return MarketInstallOutcome(ok: false, message: '安装失败：$error');
    }
  }

  /// DS-2 直播配置：解析 JSON → 逐条落直播订阅（装时顺手拉一次
  /// 内容快照，拉不到订阅照样建、靠刷新补）。ua 字段本树订阅
  /// 模型没有对应位，丢弃（登记在 DS_PLUGINS_L1 报告）。
  Future<MarketInstallOutcome> _installDsLive(
    List<int> bytes,
    MarketPluginEntry entry,
  ) async {
    final List<DsLiveEntry> lives;
    try {
      lives = parseDsLiveConfig(utf8.decode(bytes));
    } on FormatException catch (error) {
      return MarketInstallOutcome(ok: false, message: error.message);
    } catch (_) {
      return const MarketInstallOutcome(
        ok: false,
        message: '直播配置读不出来，已放弃安装',
      );
    }
    final store = LiveSubscriptionStore.instance;
    final subIds = <String>[];
    var fetched = 0;
    for (final live in lives) {
      var content = '';
      try {
        content = await LiveSubscriptionStore.fetchSubscriptionText(live.url);
        if (content.trim().isNotEmpty) fetched++;
      } catch (_) {
        // 拉不到不整单失败：订阅先建上，直播页刷新会重拉。
      }
      final sub = await store.addUrlSubscription(
        name: live.name.isEmpty ? entry.name : live.name,
        url: live.url,
        epg: live.epg,
        content: content,
      );
      subIds.add(sub.id);
    }
    await _recordDsInstall(entry, {'kind': 'live', 'subIds': subIds});
    return MarketInstallOutcome(
      ok: true,
      message: fetched == lives.length
          ? '已添加 ${lives.length} 条直播订阅，去直播页就能看'
          : '已添加 ${lives.length} 条直播订阅（个别内容稍后刷新拉取）',
      addedSites: lives.length,
    );
  }

  /// DS-3 游戏资源包：解压落共享目录 dsplayer/（落点是包内
  /// source.json 的 target/desc 定版，见 ds_packages.dart）。
  /// 写共享目录要全部文件访问权限，没有先跳设置页请用户开。
  Future<MarketInstallOutcome> _installDsResource(
    List<int> bytes,
    MarketPluginEntry entry, {
    MarketProgress? onProgress,
  }) async {
    final hasAccess = await (dsAllFilesAccessForTest?.call() ??
        PublicFolder.hasAllFilesAccess());
    if (!hasAccess) {
      await (dsRequestAccessForTest?.call() ??
          PublicFolder.requestAllFilesAccess());
      return const MarketInstallOutcome(
        ok: false,
        message: '游戏文件要放进共享目录，需要先开「全部文件访问」权限；'
            '已打开设置页，开好后回来再点安装',
      );
    }
    final root = await (dsPublicRootForTest?.call() ??
        PublicFolder.publicRoot());
    final dsRoot = Directory('$root/dsplayer');
    onProgress?.call(0.8, '正在释放游戏文件…');
    try {
      final result = await extractDsResourcePack(
        bytes,
        dsRoot,
        pluginId: entry.pluginId,
      );
      await _recordDsInstall(entry, {
        'kind': 'resource',
        'topDirs': result.topDirs,
        'manifest': result.manifestName,
        'fileCount': result.fileCount,
      });
      return MarketInstallOutcome(
        ok: true,
        message: '已把 ${result.fileCount} 个游戏文件放到共享目录 '
            'dsplayer/game/，用模拟器打开就能玩',
        addedSites: result.fileCount,
      );
    } on FormatException catch (error) {
      return MarketInstallOutcome(ok: false, message: error.message);
    } catch (error) {
      return MarketInstallOutcome(ok: false, message: '安装失败：$error');
    }
  }

  /// DS 条目卸载：按台账 kind 分——apk 只删记录（应用本体归系统
  /// 卸载）、live 删加进来的订阅、资源包删落盘目录。
  Future<MarketInstallOutcome?> _uninstallDsEntry(
    MarketPluginEntry entry,
  ) async {
    final ledger = await _dsLedger();
    final record = ledger[entry.pluginId];
    if (record == null) return null;
    final kind = '${record['kind'] ?? ''}';
    ledger.remove(entry.pluginId);
    if (kind == 'live') {
      final store = LiveSubscriptionStore.instance;
      await store.load();
      for (final raw in record['subIds'] as List? ?? const []) {
        await store.remove('$raw');
      }
      await _writeDsLedger(ledger);
      return MarketInstallOutcome(
        ok: true,
        message: '已卸载「${entry.name}」，加进来的直播订阅已移除',
      );
    }
    if (kind == 'resource') {
      final root = await (dsPublicRootForTest?.call() ??
          PublicFolder.publicRoot());
      for (final raw in record['topDirs'] as List? ?? const []) {
        final rel = '$raw';
        // 台账里的目录来自自家解压记录，仍逐段验一遍才删，
        // 防台账损坏时误删共享目录其它东西。
        if (safeZipSegments(rel) == null || rel.isEmpty) continue;
        final dir = Directory('$root/dsplayer/$rel');
        if (await dir.exists()) await dir.delete(recursive: true);
      }
      final manifest = '${record['manifest'] ?? ''}';
      if (manifest.isNotEmpty && !manifest.contains('/')) {
        final file = File('$root/dsplayer/$manifest');
        if (await file.exists()) await file.delete();
      }
      await _writeDsLedger(ledger);
      return MarketInstallOutcome(
        ok: true,
        message: '已卸载「${entry.name}」，落盘的游戏文件已清掉',
      );
    }
    // apk（及其它未知 kind）：只删台账记录。
    await _writeDsLedger(ledger);
    return MarketInstallOutcome(
      ok: true,
      message: '已移除「${entry.name}」的安装记录（应用本身请在系统设置里卸载）',
    );
  }

  ContentType _contentTypeOf(String zone) => switch (zone) {
    'novel' => ContentType.novel,
    'comic' => ContentType.comic,
    'audio' => ContentType.audio,
    'drama' => ContentType.video,
    _ => ContentType.video,
  };

  /// 从链接/文本装插件（市场右上角「+」）：
  /// - http(s) 链接先当插件源（订阅列表）加；不是源再按远程插件包下载安装
  /// - 其它文本按 `.idjplugin` 包直接装
  Future<MarketInstallOutcome> installFromText(String raw) async {
    final text = raw.trim();
    if (text.isEmpty) {
      return const MarketInstallOutcome(ok: false, message: '内容为空');
    }
    final registry = SourceRegistry.instance;
    await registry.load();
    final store = registry.idjStore;
    if (text.startsWith('http://') || text.startsWith('https://')) {
      try {
        final subscription = await store.addSubscription(text);
        return MarketInstallOutcome(
          ok: true,
          message: '已添加插件源「${subscription.displayName}」',
        );
      } catch (_) {
        // 不是订阅列表：按远程插件包再试一次。
      }
      try {
        final body = await store.downloadText(
          Uri.parse(text),
          maxBytes: 8 * 1024 * 1024,
        );
        final plugin = await store.installBundleText(body);
        return MarketInstallOutcome(
          ok: true,
          message: '已安装插件「${plugin.entry.name}」',
          addedSites: 1,
        );
      } catch (error) {
        return MarketInstallOutcome(
          ok: false,
          message: idjPluginUserErrorText(error, '这个链接装不上，检查后再试'),
        );
      }
    }
    try {
      final plugin = await store.installBundleText(text);
      return MarketInstallOutcome(
        ok: true,
        message: '已安装插件「${plugin.entry.name}」',
        addedSites: 1,
      );
    } catch (error) {
      return MarketInstallOutcome(
        ok: false,
        message: idjPluginUserErrorText(error, '这段内容不是插件包'),
      );
    }
  }

  /// 卸载：把装进来的站点从站点表里摘掉（站点按插件前缀登记）。
  /// DS 条目先走台账卸载（见 [_uninstallDsEntry]）。
  Future<MarketInstallOutcome> uninstall(MarketPluginEntry entry) async {
    if (entry.entryType.isNotEmpty) {
      final dsOutcome = await _uninstallDsEntry(entry);
      if (dsOutcome != null) return dsOutcome;
    }
    final registry = SourceRegistry.instance;
    await registry.load();
    final removed = <String>[];
    for (final source in registry.custom.toList()) {
      final address = source.address;
      if (!address.contains(entry.pluginId)) continue;
      try {
        await registry.removeCustom(source.id);
        removed.add(source.name);
      } catch (_) {
        // 单个删失败不影响其它站点。
      }
    }
    final installed = await installedVersions();
    installed.remove(entry.pluginId);
    await _writeInstalled(installed);
    if (removed.isEmpty) {
      return const MarketInstallOutcome(
        ok: true,
        message: '已从已装列表移除',
      );
    }
    return MarketInstallOutcome(
      ok: true,
      message: '已卸载 ${removed.length} 个站点',
    );
  }
}
