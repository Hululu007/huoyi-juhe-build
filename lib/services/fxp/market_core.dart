import 'dart:ffi' as ffi;

import '../../src/rust/core_interface.dart';
import '../app_update.dart';
import '../core_library_manager.dart';

/// 市场「核心库」段（cores）的条目模型与点装前判定（核心上市场
/// C 件，用户 2026-12-03 20:11 令；核心名称规矩为同日 21:25 令）。
///
/// 仓库索引在 `plugins` 数组之外另设顶层 `cores` 数组：旧版 App 的
/// 索引解析只读 `plugins`，不认这个段、也不会被它影响（核实结论见
/// C 件报告）。cores 条目与插件条目是两套模型：核心不进插件兼容点
/// 口径（market_compat 的绿/红计数只算插件），卡面显核心名称、核心
/// 版本与指纹归属。
///
/// 名称同源（变身包 S1 定版）：条目 [name] 就是核心名称，与变身包
/// 清单 `TransformPackManifest.name` 同一个名字来源——内置包的芯
/// 用内置包清单名（「鸿蒙影视」）、火蚁包的芯用「火蚁」，不许市场
/// 另起一套名。导入落盘时这个名字写进核心日记，设置-核心库页与
/// 市场卡显示同一个名字。
///
/// 严校验（与插件侧 `?? pluginId` 的宽容口径区别开，这是 21:25
/// 规矩的硬点）：name / coreVersion / abi / fingerprint / sha256
/// 缺一即整条判无效（[fromJson] 返回 null），**不许拿文件名或
/// pluginId 顶替核心名称**。
///
/// 归属（统一 cores 格式，2026-12-04 定版）：条目可带 `shell`
/// 归属字段。两家自家芯的 FRB 指纹恰好同为 107169241、桥面同构，
/// 只靠指纹注册表分不出归属——凡人芯会被误归「自研（主）」、装上
/// 还会静默丢对方线独有的芯内路由。所以归属判定以 `shell` 字段
/// 为准：非空且不等于本壳标识的条目照常显示（名称牌照常），但
/// 归属标「外来芯」，且点装在下载前被归属门拒（见
/// [PluginMarketStore.installCore] 的三道门）。`shell` 缺省（旧
/// 条目）= 不挑归属，归属判定维持原指纹口径。
///
/// 协议种（同一定版）：`protocol` 缺省/`frb` 为 FRB 芯；`ffi`
/// 是火蚁形态的 FFI 芯——FRB 壳整条跳过（[fromJson] 返回 null），
/// 不许误读（ffi 条目的 frbHash/fingerprint 本就可缺省）。
class MarketCoreEntry {
  const MarketCoreEntry({
    required this.pluginId,
    required this.name,
    required this.coreVersion,
    required this.abi,
    required this.fingerprint,
    required this.url,
    required this.sha256,
    this.shellCompat = '',
    this.shell = '',
    this.protocol = 'frb',
    this.size = 0,
    this.updatedAt = '',
  });

  /// 条目 id（仓库内唯一，与插件条目同命名空间登记，互不复用）。
  final String pluginId;

  /// 核心名称（必填，给人看的；与变身包清单 name 同源）。
  final String name;

  /// 核心自身版本（必填，与壳版本分开：接口面不变时核心可独立
  /// 小步更新，正是导入机制的卖点）。
  final String coreVersion;

  /// 本条目 .so 的 ABI（必填，如 arm64-v8a；一条目一个 ABI，
  /// 多 ABI 就多条目），点装前先与本机比对。
  final String abi;

  /// 接口指纹（必填）：壳内 FRB 内容哈希，下载前先查指纹注册表，
  /// 不在表内在市场层就拦，不等导进去被契约关拒。
  final int fingerprint;

  /// 适用壳版本范围（建议填）：形如 `>=2026.12.19`，多条以逗号
  /// 分隔（如 `>=2026.12.19,<2027.1.0`）；空 = 不限。
  final String shellCompat;

  /// 归属壳标识（统一格式 `shell` 字段）：`hongmeng-yingshi` 是
  /// 本壳自家芯；`fanren` 等其它非空值是外来芯；空 = 条目未声明
  /// 归属（旧形态，不挑归属）。
  final String shell;

  /// 协议种（统一格式 `protocol` 字段，缺省 `frb`）。非 frb 的
  /// 条目在 [fromJson] 就整条跳过、进不了本模型；此字段留给
  /// 直接构造条目的调用方在点装门再验一道。
  final String protocol;

  /// 核心文件下载地址（相对仓库根，与插件条目同口径）。
  final String url;

  /// 文件 sha256（必填）：下载后、导入前验，缺了没法验完整性。
  final String sha256;

  final int size;
  final String updatedAt;

  /// 指纹归属：注册表查到的接口面（自研（主）/上游（兼容））；
  /// 不在注册表内返回 null——这类条目点装时在下载前就被拦下。
  /// 注意这只是「接口面」归属：两家自家芯指纹同值时，光靠它
  /// 分不出壳归属，壳归属看 [isForeignShell]。
  CoreInterfaceKind? get interfaceKind => knownCoreInterfaces[fingerprint];

  /// 是否外来芯：条目声明了归属且不是本壳。外来芯照常上架
  /// 显示，但不许被归作「自研（主）」，点装走归属门拒装。
  bool get isForeignShell =>
      shell.isNotEmpty && shell != kOwnCoreShellId;

  /// 归属的给人看的名字（卡面与报错共用）。
  String get shellDisplayName => coreShellDisplayName(shell);

  /// 卡面归属文案：外来芯优先标外来（盖过指纹归属——指纹同值
  /// 时指纹归属会把凡人芯误标成自研）；其余维持指纹口径。
  String get attributionLabel {
    if (isForeignShell) return '外来芯（$shellDisplayName）';
    return interfaceKind?.label ?? '接口未登记';
  }

  static MarketCoreEntry? fromJson(Map<String, dynamic> raw) {
    // 协议种先判：ffi 等非 FRB 条目整条跳过（这类条目连指纹
    // 字段都可缺省，必须在指纹校验之前拦）。
    final protocol = '${raw['protocol'] ?? ''}'.trim().toLowerCase();
    if (protocol.isNotEmpty && protocol != 'frb') return null;
    final id = '${raw['pluginId'] ?? raw['id'] ?? ''}'.trim();
    final url = '${raw['url'] ?? ''}'.trim();
    final name = '${raw['name'] ?? ''}'.trim();
    final coreVersion = '${raw['coreVersion'] ?? ''}'.trim();
    final abi = '${raw['abi'] ?? ''}'.trim();
    final sha256 = '${raw['sha256'] ?? ''}'.trim().toLowerCase();
    final fingerprintRaw = raw['fingerprint'];
    final fingerprint = fingerprintRaw is num ? fingerprintRaw.toInt() : null;
    if (id.isEmpty || url.isEmpty) return null;
    // 核心名称必填是硬规矩：缺名/空名整条无效，不许顶替。
    if (name.isEmpty) return null;
    if (coreVersion.isEmpty || abi.isEmpty) return null;
    if (fingerprint == null) return null;
    if (sha256.isEmpty) return null;
    return MarketCoreEntry(
      pluginId: id,
      name: name,
      coreVersion: coreVersion,
      abi: abi,
      fingerprint: fingerprint,
      url: url,
      sha256: sha256,
      shellCompat: '${raw['shellCompat'] ?? ''}'.trim(),
      shell: '${raw['shell'] ?? ''}'.trim(),
      size: raw['size'] is num ? (raw['size'] as num).toInt() : 0,
      updatedAt: '${raw['updatedAt'] ?? ''}'.trim(),
    );
  }
}

/// 本壳的归属标识（统一 cores 格式 `shell` 字段的本壳值，与
/// 本 App 的核心条目 pluginId 前缀同源：com.hongmeng.yingshi）。
const String kOwnCoreShellId = 'hongmeng-yingshi';

/// 归属壳标识 → 给人看的归属名（卡面归属标注与点装报错共用）。
/// 认不出的标识原样返回——报错里至少要能看出对方登记的是谁。
String coreShellDisplayName(String shell) => switch (shell.trim()) {
  'fanren' => '凡人',
  'hongmeng-yingshi' => '鸿蒙影视',
  _ => shell.trim(),
};

/// 本机 ABI 的仓库登记名（与条目 [MarketCoreEntry.abi] 同口径）。
/// 认不出的平台返回空串——点装预检必然对不上任何条目，按架构
/// 不匹配拦下（这类平台本来也不支持导入核心）。
String currentCoreAbi() => coreAbiName(ffi.Abi.current());

String coreAbiName(ffi.Abi abi) => switch (abi) {
  ffi.Abi.androidArm64 => 'arm64-v8a',
  ffi.Abi.androidArm => 'armeabi-v7a',
  ffi.Abi.androidX64 => 'x86_64',
  ffi.Abi.androidIA32 => 'x86',
  ffi.Abi.linuxX64 => 'x86_64',
  ffi.Abi.linuxArm64 => 'arm64',
  ffi.Abi.windowsX64 => 'x86_64',
  ffi.Abi.macosArm64 => 'arm64',
  ffi.Abi.macosX64 => 'x86_64',
  _ => '',
};

/// 壳版本范围判定（纯函数）：[shellCompat] 逗号分隔、每段是
/// `>=X.Y.Z` / `<=X.Y.Z` / `>X.Y.Z` / `<X.Y.Z` / `==X.Y.Z`（裸
/// 版本号按 == 算）；全部段都满足才放行。空串 = 不限。写了范围
/// 却解析不了的段按不放行算——声明了约束又读不懂，不能当没写。
bool coreShellCompatAllows(String shellCompat, AppVersion shell) {
  final text = shellCompat.trim();
  if (text.isEmpty) return true;
  for (final rawClause in text.split(',')) {
    final clause = rawClause.trim();
    if (clause.isEmpty) continue;
    var op = '==';
    var rest = clause;
    for (final prefix in const ['>=', '<=', '==', '>', '<']) {
      if (clause.startsWith(prefix)) {
        op = prefix;
        rest = clause.substring(prefix.length).trim();
        break;
      }
    }
    final target = AppVersion.tryParse(rest);
    if (target == null) return false;
    final cmp = shell.compareTo(target);
    final ok = switch (op) {
      '>=' => cmp >= 0,
      '<=' => cmp <= 0,
      '>' => cmp > 0,
      '<' => cmp < 0,
      _ => cmp == 0,
    };
    if (!ok) return false;
  }
  return true;
}
