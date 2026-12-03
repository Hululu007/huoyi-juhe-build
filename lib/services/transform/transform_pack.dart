import 'dart:convert';

/// 变身包（transform pack）格式定义。
///
/// 用户定版口径（2026-12-03）：变身包＝内核＋界面＋自带市场＋设置＋图标
/// ＋子生态整套，换上全变、恢复内置变回原样；外壳只剩包名不变。
/// 一份变身包由一份清单（manifest）描述六段构成，本文件是这份清单
/// 的唯一格式权威：解析、校验、序列化都在这里，市场侧显示的「核心
/// 名称」取清单的 [TransformPackManifest.name]，不许另起名字来源。
///
/// 内核段有两种协议形态：
/// - [TransformKernelProtocol.frb]：flutter_rust_bridge 芯（本壳自研芯
///   与上游什锦芯），靠 FRB 内容指纹进导入核心批的指纹注册表对号；
/// - [TransformKernelProtocol.moyiFfi]：火蚁系 Go 芯
///   （libmoyi_core.so），无 FRB 指纹，靠 C 符号 MoyiRequest/MoyiFree
///   ＋握手动作对号——它进不了 FRB 注册表，注册表要为它加第三类
///   「协议种」登记，见 core_contract.dart 的对拍结论。
enum TransformKernelProtocol { frb, moyiFfi }

extension TransformKernelProtocolWire on TransformKernelProtocol {
  String get wireName => switch (this) {
    TransformKernelProtocol.frb => 'frb',
    TransformKernelProtocol.moyiFfi => 'moyi_ffi',
  };

  static TransformKernelProtocol fromWire(String value) => switch (value) {
    'frb' => TransformKernelProtocol.frb,
    'moyi_ffi' => TransformKernelProtocol.moyiFfi,
    _ => throw FormatException('未知内核协议种：$value'),
  };
}

/// 内核段：变身包带的芯怎么接进宿主。
class TransformKernelSpec {
  const TransformKernelSpec({
    required this.protocol,
    required this.libraryFileName,
    this.frbContentHash,
    this.requiredSymbols = const [],
    this.handshakeAction,
  });

  final TransformKernelProtocol protocol;

  /// 动态库文件名（如 libfqapi_core.so / libmoyi_core.so）。
  final String libraryFileName;

  /// FRB 芯的内容指纹；仅 [TransformKernelProtocol.frb] 有。
  final int? frbContentHash;

  /// FFI 芯必须导出的 C 符号（火蚁芯：MoyiRequest / MoyiFree）。
  final List<String> requiredSymbols;

  /// FFI 芯的握手动作名（可选）：加载后先发一记该动作验证协议活着。
  final String? handshakeAction;

  Map<String, dynamic> toJson() => {
    'protocol': protocol.wireName,
    'library': libraryFileName,
    if (frbContentHash != null) 'frbContentHash': frbContentHash,
    if (requiredSymbols.isNotEmpty) 'requiredSymbols': requiredSymbols,
    if (handshakeAction != null) 'handshakeAction': handshakeAction,
  };

  factory TransformKernelSpec.fromJson(Map<String, dynamic> json) {
    final protocol = TransformKernelProtocolWire.fromWire(
      json['protocol'] as String? ?? '',
    );
    return TransformKernelSpec(
      protocol: protocol,
      libraryFileName: json['library'] as String? ?? '',
      frbContentHash: (json['frbContentHash'] as num?)?.toInt(),
      requiredSymbols:
          (json['requiredSymbols'] as List?)?.cast<String>() ?? const [],
      handshakeAction: json['handshakeAction'] as String?,
    );
  }
}

/// 界面段：变身后整套界面切到包的布局/主题键。
///
/// 本批只落切换骨架：宿主按 [homeLayoutKey]/[themeKey] 选面，火蚁全套
/// 界面复刻按对差清单分段后续落，不在本段假装已全变。
class TransformUiSpec {
  const TransformUiSpec({required this.homeLayoutKey, required this.themeKey});

  /// 首页布局键（如 builtin / huoyi_win7_desktop）。
  final String homeLayoutKey;

  /// 主题键（如 builtin / huoyi_neon）。
  final String themeKey;

  Map<String, dynamic> toJson() => {
    'homeLayoutKey': homeLayoutKey,
    'themeKey': themeKey,
  };

  factory TransformUiSpec.fromJson(Map<String, dynamic> json) =>
      TransformUiSpec(
        homeLayoutKey: json['homeLayoutKey'] as String? ?? '',
        themeKey: json['themeKey'] as String? ?? '',
      );
}

/// 市场段：变身后市场随包绑定到该包自己的货架（替换非并存，用户定版）。
class TransformMarketSpec {
  const TransformMarketSpec({
    required this.indexUrl,
    required this.section,
    this.displayName = '',
  });

  /// 货架索引地址（本线与火蚁现行同为 fanren-apk-plugins 索引）。
  final String indexUrl;

  /// 索引内归属段标识：市场只列该段条目并按段判定兼容点。
  final String section;

  /// 市场页展示的市场名（空则用核心名称）。
  final String displayName;

  Map<String, dynamic> toJson() => {
    'indexUrl': indexUrl,
    'section': section,
    if (displayName.isNotEmpty) 'displayName': displayName,
  };

  factory TransformMarketSpec.fromJson(Map<String, dynamic> json) =>
      TransformMarketSpec(
        indexUrl: json['indexUrl'] as String? ?? '',
        section: json['section'] as String? ?? '',
        displayName: json['displayName'] as String? ?? '',
      );
}

/// 设置段：每包一套设置账，命名空间隔离、互不覆盖（用户定版双账）。
class TransformSettingsSpec {
  const TransformSettingsSpec({required this.namespace, this.defaults = const {}});

  /// 设置命名空间＝设置账的键（一般等于包 id）。
  final String namespace;

  /// 该包设置的出厂默认值（首次变身时种入其设置账）。
  final Map<String, dynamic> defaults;

  Map<String, dynamic> toJson() => {
    'namespace': namespace,
    if (defaults.isNotEmpty) 'defaults': defaults,
  };

  factory TransformSettingsSpec.fromJson(Map<String, dynamic> json) =>
      TransformSettingsSpec(
        namespace: json['namespace'] as String? ?? '',
        defaults: (json['defaults'] as Map?)?.cast<String, dynamic>() ?? const {},
      );
}

/// 图标段：桌面图标走 activity-alias（本树 Manifest 别名与此一一对应）。
class TransformIconSpec {
  const TransformIconSpec({required this.aliasSuffix, required this.launcherLabel});

  /// 别名类名后缀；空串＝主 Activity 本身（本线内置包走默认别名
  /// IconDefaultAlias，后缀见 TransformIconSwitcher 的登记表）。
  final String aliasSuffix;

  /// 桌面图标下显示的名字（变身连图标带名字一起变）。
  final String launcherLabel;

  Map<String, dynamic> toJson() => {
    'aliasSuffix': aliasSuffix,
    'launcherLabel': launcherLabel,
  };

  factory TransformIconSpec.fromJson(Map<String, dynamic> json) =>
      TransformIconSpec(
        aliasSuffix: json['aliasSuffix'] as String? ?? '',
        launcherLabel: json['launcherLabel'] as String? ?? '',
      );
}

/// 一份变身包清单。
class TransformPackManifest {
  const TransformPackManifest({
    required this.id,
    required this.name,
    required this.version,
    required this.kernel,
    required this.ui,
    required this.market,
    required this.settings,
    required this.icon,
    this.subEcosystems = const [],
  });

  /// 包 id（ascii 小写，作命名空间与账本键）。
  final String id;

  /// 核心名称：市场条目与变身页显示的名字（如「火蚁」），必填。
  final String name;

  /// 包版本（展示与比对用）。
  final String version;

  final TransformKernelSpec kernel;
  final TransformUiSpec ui;
  final TransformMarketSpec market;
  final TransformSettingsSpec settings;
  final TransformIconSpec icon;

  /// 子生态位：该包自带的子生态能力 id 清单（火蚁：海阔小程序宿主、
  /// 网盘、网盘刮削等）。清单只声明构成，逐个子生态的复刻是后续分段。
  final List<String> subEcosystems;

  bool get isBuiltin => id == builtinPackId;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'version': version,
    'kernel': kernel.toJson(),
    'ui': ui.toJson(),
    'market': market.toJson(),
    'settings': settings.toJson(),
    'icon': icon.toJson(),
    if (subEcosystems.isNotEmpty) 'subEcosystems': subEcosystems,
  };

  String encode() => jsonEncode(toJson());

  factory TransformPackManifest.fromJson(Map<String, dynamic> json) {
    return TransformPackManifest(
      id: json['id'] as String? ?? '',
      name: json['name'] as String? ?? '',
      version: json['version'] as String? ?? '',
      kernel: TransformKernelSpec.fromJson(
        (json['kernel'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
      ui: TransformUiSpec.fromJson(
        (json['ui'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
      market: TransformMarketSpec.fromJson(
        (json['market'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
      settings: TransformSettingsSpec.fromJson(
        (json['settings'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
      icon: TransformIconSpec.fromJson(
        (json['icon'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
      subEcosystems: (json['subEcosystems'] as List?)?.cast<String>() ?? const [],
    );
  }

  factory TransformPackManifest.decode(String source) =>
      TransformPackManifest.fromJson(
        (jsonDecode(source) as Map).cast<String, dynamic>(),
      );

  /// 格式校验：返回中文问题清单，空＝合格。变身入口与市场侧共用。
  List<String> validate() {
    final problems = <String>[];
    if (!RegExp(r'^[a-z0-9][a-z0-9_-]*$').hasMatch(id)) {
      problems.add('包 id 不合法：$id');
    }
    if (name.trim().isEmpty) problems.add('核心名称不能为空');
    if (version.trim().isEmpty) problems.add('包版本不能为空');
    if (kernel.libraryFileName.trim().isEmpty) {
      problems.add('内核库文件名不能为空');
    }
    switch (kernel.protocol) {
      case TransformKernelProtocol.frb:
        if (kernel.frbContentHash == null) {
          problems.add('FRB 内核必须带内容指纹');
        }
      case TransformKernelProtocol.moyiFfi:
        if (kernel.requiredSymbols.isEmpty) {
          problems.add('FFI 内核必须声明必需导出符号');
        }
    }
    if (ui.homeLayoutKey.trim().isEmpty) problems.add('界面布局键不能为空');
    if (market.indexUrl.trim().isEmpty) problems.add('市场索引地址不能为空');
    if (market.section.trim().isEmpty) problems.add('市场归属段不能为空');
    if (settings.namespace.trim().isEmpty) problems.add('设置命名空间不能为空');
    if (icon.launcherLabel.trim().isEmpty) problems.add('图标名称不能为空');
    return problems;
  }
}

/// 本线内置包 id：不变身时的原样形态，恢复内置即回到它。
const String builtinPackId = 'builtin';

/// 本线内置包清单（宿主原样：FRB 自研芯、现行市场段、现行图标）。
final TransformPackManifest builtinPackManifest = TransformPackManifest(
  id: builtinPackId,
  name: '鸿蒙影视',
  version: 'builtin',
  kernel: const TransformKernelSpec(
    protocol: TransformKernelProtocol.frb,
    libraryFileName: 'libfqapi_core.so',
    frbContentHash: 107169241,
  ),
  ui: const TransformUiSpec(homeLayoutKey: 'builtin', themeKey: 'builtin'),
  market: const TransformMarketSpec(
    indexUrl:
        'https://raw.githubusercontent.com/hoyittvggfh45/fanren-apk-plugins/main/index.json',
    section: 'hongmeng',
  ),
  settings: const TransformSettingsSpec(namespace: builtinPackId),
  icon: const TransformIconSpec(aliasSuffix: 'IconDefaultAlias', launcherLabel: '鸿蒙影视'),
);
