import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter/foundation.dart';

import '../../services/core_library_binary.dart';
import '../../services/core_library_manager.dart';
import '../../services/core_market.dart';
import '../../services/fxp/ds_python_runtime.dart';
import '../../services/fxp/ds_runtime.dart' show kSpiderDependencyBundle;
import '../../services/fxp/market_core.dart';
import '../../services/runtime_exec.dart' show RuntimeExecResult;
import '../../services/fxp/plugin_market_store.dart';
import '../xp/xp_window_kit.dart';

/// XP 风格的下载/安装进度窗（分段绿条 + 虚拟文件图标）。
///
/// 只画进度，不做业务：调用方把 [progress] 与 [label] 喂进来，完成
/// 后由调用方关闭。形态对齐 XP 的自解压向导，不用 Material 弹窗底盘。
class XpInstallProgressDialog extends StatelessWidget {
  const XpInstallProgressDialog({
    super.key,
    required this.title,
    required this.progress,
    required this.label,
  });

  final String title;
  final ValueListenable<double> progress;
  final ValueListenable<String> label;

  @override
  Widget build(BuildContext context) {
    return XpDialogHost(
      child: XpWindowFrame(
        maxWidth: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            XpTitleBar(title: title),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(
                        width: 46,
                        height: 46,
                        child: CustomPaint(painter: XpFileIconPainter()),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ValueListenableBuilder<String>(
                          valueListenable: label,
                          builder: (_, text, _) => Text(
                            text,
                            style: const TextStyle(
                              fontSize: 13,
                              color: Color(0xFF1B1B18),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  ValueListenableBuilder<double>(
                    valueListenable: progress,
                    builder: (_, value, _) => XpSegmentedProgress(
                      fraction: value.clamp(0.0, 1.0),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 「我的」页里的插件市场（鸿蒙市场的观感与操作口径，落地走本树
/// 自己的站点表）：
///
/// 顶部搜索 + 分类条，下面是市场卡片网格（图标/名称/版本/装或卸），
/// 底部是已装列表（可卸载）。安装进度走 [XpInstallProgressDialog]。
/// 装完不是假活：py 站点包直接进站点列表，能选源能播放。
/// 卡片带兼容点（market_compat.dart）：绿点 = 鸿蒙影视能用，红点 =
/// 不能用（鸿蒙 DS 原生条目与本应用没消费端的载荷形态），红点卡
/// 下行写原因、点「不支持」看全文，点装仍走统一判定拒装。
/// 索引的 cores 段另成「核心库」一节（分类条与「全部插件」附节）：
/// 核心卡显核心名称/版本/指纹归属，不挂兼容点；点装走核心导入链
/// （预检→下载→验校验→契约预检→同链导入→提示重启生效）。
class PluginMarketSection extends StatefulWidget {
  const PluginMarketSection({super.key});

  @override
  State<PluginMarketSection> createState() => _PluginMarketSectionState();
}

class _PluginMarketSectionState extends State<PluginMarketSection> {
  final PluginMarketStore _store = PluginMarketStore.instance;
  final TextEditingController _search = TextEditingController();

  List<MarketPluginEntry> _entries = const [];

  /// 当前归属段可见条目（S4）：变身包激活时按包市场段过滤，
  /// 未变身时与 _entries 逐条一致。分类/网格/已装区都只认它。
  List<MarketPluginEntry> _sectionEntries = const [];

  /// 当前包市场段的市场名（变身包清单登记，如「火蚁插件市场」；
  /// 内置段为空，标题用缺省「插件市场」）。
  String _marketTitle = '';
  List<MarketCoreEntry> _coreEntries = const [];

  /// cores 段严校验没过的条目（跳过账）：不许从市场消失——
  /// 在核心库节里挂红点＋中文原因列出来（K-3 全列口径，
  /// 2026-12-04 对表收口）。
  List<MarketSkippedEntry> _skippedCores = const [];
  Map<String, String> _installed = const {};
  Map<String, String> _installedCores = const {};
  bool _loading = true;
  String _category = '全部插件';
  String _keyword = '';
  bool _expandedInstalled = false;
  String _busyId = '';
  // 内核分区：引擎本体也从这个市场换。
  final CoreLibraryManager _core = CoreLibraryManager.instance;
  final CoreMarket _coreMarket = CoreMarket.instance;
  CoreMarketIndex? _coreIndex;
  bool _coreLoading = false;
  String _coreError = '';
  String _coreBusyVersion = '';
  String _coreBusyLabel = '';
  double? _coreProgress;
  /// 首屏只铺这么多张卡，剩下的点「显示更多」再铺：一百多张卡一次
  /// 全建出来，进页那一下就会明显卡（2026-12-15 卡顿优化）。
  int _pageSize = 24;
  static const int _pageStep = 24;

  /// 变身绑定监听：包一切换（变身/恢复内置），市场段与已装账
  /// 跟着换，页面重读一遍——不许还按上一个包的账显示已装。
  VoidCallback? _bindingListener;

  @override
  void initState() {
    super.initState();
    final binding = PluginMarketStore.boundMarketBinding;
    if (binding != null) {
      _bindingListener = () {
        if (mounted) unawaited(_load());
      };
      binding.listenable.addListener(_bindingListener!);
    }
    unawaited(_load());
    unawaited(_core.refreshState());
  }

  @override
  void dispose() {
    final binding = PluginMarketStore.boundMarketBinding;
    final listener = _bindingListener;
    if (binding != null && listener != null) {
      binding.listenable.removeListener(listener);
    }
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool refresh = false}) async {
    if (mounted) setState(() => _loading = true);
    try {
      final entries = await _store.load(refresh: refresh);
      final installed = await _store.installedVersions();
      final installedCores = await _store.installedCoreVersions();
      if (!mounted) return;
      setState(() {
        _entries = entries;
        _sectionEntries = _store.entriesInActiveSection;
        _marketTitle = _store.activeMarketSpec.displayName;
        _coreEntries = _store.coreEntries;
        _skippedCores = _store.skippedEntries
            .where((entry) => entry.kind == 'cores')
            .toList(growable: false);
        _installed = installed;
        _installedCores = installedCores;
        _loading = false;
      });
      // 本地缓存先出结果、页面立刻可用；再用空闲时间静默刷一次索引，
      // 有新插件才重建界面（网络慢的时候不再干等转圈）。
      if (!refresh) unawaited(_silentRefresh());
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  Future<void> _silentRefresh() async {
    if (_store.loading) return;
    try {
      final entries = await _store.load(refresh: true);
      final installed = await _store.installedVersions();
      final installedCores = await _store.installedCoreVersions();
      if (!mounted) return;
      final skippedCores = _store.skippedEntries
          .where((entry) => entry.kind == 'cores')
          .toList(growable: false);
      final changed = entries.length != _entries.length ||
          installed.length != _installed.length ||
          _store.coreEntries.length != _coreEntries.length ||
          skippedCores.length != _skippedCores.length ||
          installedCores.length != _installedCores.length;
      if (!changed) return;
      setState(() {
        _entries = entries;
        _sectionEntries = _store.entriesInActiveSection;
        _marketTitle = _store.activeMarketSpec.displayName;
        _coreEntries = _store.coreEntries;
        _skippedCores = skippedCores;
        _installed = installed;
        _installedCores = installedCores;
      });
    } catch (_) {
      // 静默刷新失败就继续用缓存，不打扰用户。
    }
  }

  List<String> get _categories {
    // 「内核」是固定分类：换引擎本体也走这个市场（上游 12.20 市场换核）。
    final names = <String>{'全部插件', '内核'};
    // 分类按全部条目出：不能用的条目不再藏起来，而是照常列出、
    // 卡上标红点写明原因（2026-12-03 20:47 定版：市场条目区分
    // 鸿蒙与鸿蒙影视，能通用绿点、不能用红点＋中文原因）。
    for (final entry in _sectionEntries) {
      if (entry.category.isEmpty) continue;
      names.add(entry.category);
    }
    const order = ['全部插件', '内核', '影视', '短剧', '听书', '小说', '漫画', 'idj'];
    final list = <String>[];
    for (final name in order) {
      if (names.contains(name)) list.add(name);
    }
    for (final name in names) {
      if (!list.contains(name)) list.add(name);
    }
    // 核心库是索引里独立的 cores 段（不是插件分类）：有核心条目
    // （含严校验没过、挂红点列出的）才出这个分类，点进去只看
    // 核心（见 build 的核心库段）。
    if (_coreEntries.isNotEmpty || _skippedCores.isNotEmpty) {
      list.add('核心库');
    }
    return list;
  }

  /// 跳过账里 cores 段的可见条目：只按搜索词过滤。
  List<MarketSkippedEntry> get _visibleSkippedCores {
    final keyword = _keyword.trim().toLowerCase();
    if (keyword.isEmpty) return _skippedCores;
    return _skippedCores
        .where((entry) =>
            entry.id.toLowerCase().contains(keyword) ||
            entry.reason.toLowerCase().contains(keyword))
        .toList(growable: false);
  }

  /// 核心库段的可见条目：只按搜索词过滤（核心不归插件分类管）。
  List<MarketCoreEntry> get _visibleCores {
    final keyword = _keyword.trim().toLowerCase();
    if (keyword.isEmpty) return _coreEntries;
    return _coreEntries
        .where((entry) =>
            entry.name.toLowerCase().contains(keyword) ||
            entry.pluginId.toLowerCase().contains(keyword))
        .toList(growable: false);
  }

  List<MarketPluginEntry> get _visible {
    final keyword = _keyword.trim().toLowerCase();
    return _sectionEntries.where((entry) {
      // 全部条目都列：能用的绿点、不能用的红点＋原因（见 _card），
      // 不再按可装与否藏条目（2026-12-03 20:47 定版）。
      if (_category != '全部插件' && entry.category != _category) return false;
      if (keyword.isEmpty) return true;
      return entry.name.toLowerCase().contains(keyword) ||
          entry.pluginId.toLowerCase().contains(keyword);
    }).toList(growable: false);
  }

  bool _isInstalled(MarketPluginEntry entry) =>
      _installed.containsKey(entry.pluginId);

  Future<void> _install(MarketPluginEntry entry) async {
    if (_busyId.isNotEmpty) return;
    setState(() => _busyId = entry.pluginId);
    final progress = ValueNotifier<double>(0);
    final label = ValueNotifier<String>('准备安装…');
    var dialogOpen = true;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => XpInstallProgressDialog(
          title: '正在安装 ${entry.name}',
          progress: progress,
          label: label,
        ),
      ).then((_) => dialogOpen = false),
    );

    MarketInstallOutcome outcome;
    try {
      outcome = await _store.install(
        entry,
        onProgress: (value, text) {
          progress.value = value;
          label.value = text;
        },
      );
    } catch (error) {
      outcome = MarketInstallOutcome(ok: false, message: '装不上：$error');
    }
    progress.value = 1;
    label.value = outcome.ok ? '安装完成' : outcome.message;

    // 让进度条走完再收窗，避免一闪而过看不清。
    await Future<void>.delayed(const Duration(milliseconds: 650));
    if (dialogOpen && mounted) Navigator.of(context, rootNavigator: true).pop();
    progress.dispose();
    label.dispose();
    if (!mounted) return;
    setState(() => _busyId = '');
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(outcome.message), duration: const Duration(seconds: 2)),
    );
  }

  /// 核心点装：进度窗与插件安装同形态；导入成功后给「立即重启
  /// 生效 / 下次打开时生效」二选一（与设置-核心库页同口径）——
  /// 核心只在新进程里顶班，装完不重启等于还没换上。
  Future<void> _installSharedCore(MarketCoreEntry entry) async {
    final busyKey = 'core:${entry.pluginId}';
    if (_busyId.isNotEmpty) return;
    setState(() => _busyId = busyKey);
    final progress = ValueNotifier<double>(0);
    final label = ValueNotifier<String>('准备导入…');
    var dialogOpen = true;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => XpInstallProgressDialog(
          title: '正在导入 ${entry.name}',
          progress: progress,
          label: label,
        ),
      ).then((_) => dialogOpen = false),
    );

    MarketInstallOutcome outcome;
    try {
      outcome = await _store.installCore(
        entry,
        onProgress: (value, text) {
          progress.value = value;
          label.value = text;
        },
      );
    } catch (error) {
      outcome = MarketInstallOutcome(ok: false, message: '导入失败：$error');
    }
    progress.value = 1;
    label.value = outcome.ok ? '导入完成' : outcome.message;

    await Future<void>.delayed(const Duration(milliseconds: 650));
    if (dialogOpen && mounted) Navigator.of(context, rootNavigator: true).pop();
    progress.dispose();
    label.dispose();
    if (!mounted) return;
    setState(() => _busyId = '');
    await _load();
    if (!mounted) return;
    if (!outcome.ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(outcome.message),
          duration: const Duration(seconds: 2),
        ),
      );
      return;
    }
    final restart = await showDialog<bool>(
      context: context,
      builder: (_) => _XpConfirmDialog(
        title: '核心已导入',
        message: '「${entry.name}」已验证并导入。请选择何时生效：立即重启，'
            '或下次打开 App 时自动顶班。当前运行中的核心不会被替换。',
        confirmText: '立即重启',
        cancelText: '下次打开时',
      ),
    );
    if (restart != true || !mounted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('已保存导入核心，下次打开 App 时生效'),
            duration: Duration(seconds: 2),
          ),
        );
      }
      return;
    }
    final restarted = await CoreLibraryManager.instance.restartNow();
    if (!restarted && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('当前平台无法安全自动重启，导入核心将在下次打开时生效'),
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  void _showCoreImported(MarketCoreEntry entry) {
    unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => _XpConfirmDialog(
          title: '这颗核心已导入',
          message: '「${entry.name}」核心 v${entry.coreVersion} 已在核心库里。'
              '去「设置 → 核心库」可以查看当前核心或恢复内置核心。',
          confirmText: '知道了',
          hideCancel: true,
        ),
      ),
    );
  }

  /// 核心库一节（「全部插件」下的附节）：节头 + 核心卡网格 +
  /// 跳过账红点行。命名 _sharedCoreSection 是为与上游「内核」
  /// 通道的 _coreSection 并存（v4 适配笔），两节各走各链。
  Widget _sharedCoreSection(
    List<MarketCoreEntry> cores,
    List<MarketSkippedEntry> skippedCores,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(14, 10, 12, 0),
          child: Row(
            children: [
              Icon(Icons.memory, size: 15, color: Colors.white70),
              SizedBox(width: 6),
              Text(
                '核心库',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: Colors.white70,
                ),
              ),
            ],
          ),
        ),
        if (cores.isNotEmpty) _coreGrid(cores),
        if (skippedCores.isNotEmpty) _skippedCoreList(skippedCores),
      ],
    );
  }

  /// 跳过账核心行：严校验没过的条目不许从市场消失——红点＋
  /// 条目 id＋中文原因整行列出，没有安装键（校验不放松，
  /// 它就是装不上，原因明示）。
  Widget _skippedCoreList(List<MarketSkippedEntry> skipped) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final entry in skipped)
            Container(
              key: ValueKey('core-market-skipped-${entry.id}'),
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.fromLTRB(9, 7, 9, 7),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(10),
                border:
                    Border.all(color: Colors.white.withValues(alpha: 0.06)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 7,
                    height: 7,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(0xFFFF5252),
                    ),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.id.isEmpty ? '（条目缺 id）' : entry.id,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11.5,
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                            height: 1.15,
                          ),
                        ),
                        Text(
                          entry.reason,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 9.5,
                            color: Color(0xFFFF8A80),
                            height: 1.1,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _coreGrid(List<MarketCoreEntry> cores) {
    return LayoutBuilder(
      builder: (_, constraints) {
        const gap = 8.0;
        const padding = 24.0;
        final cardWidth = (constraints.maxWidth - padding - gap) / 2;
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          child: Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final entry in cores)
                SizedBox(
                  width: cardWidth,
                  height: cardWidth / 2.3,
                  child: _coreCard(entry),
                ),
            ],
          ),
        );
      },
    );
  }

  /// 核心卡：主行核心名称（必填字段，不许显文件名）、右上指纹
  /// 归属；下行「核心版本 · 指纹 · ABI」+ 安装键。核心不进插件
  /// 兼容点口径，卡上不挂红绿点。
  Widget _coreCard(MarketCoreEntry entry) {
    final installedVersion = _installedCores[entry.pluginId];
    final isCurrent = installedVersion == entry.coreVersion;
    final busy = _busyId == 'core:${entry.pluginId}';
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.1,
      child: Container(
        padding: const EdgeInsets.fromLTRB(9, 7, 9, 7),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    entry.name,
                    key: ValueKey('core-market-name-${entry.pluginId}'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      height: 1.15,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  entry.attributionLabel,
                  maxLines: 1,
                  style: const TextStyle(fontSize: 9, color: Colors.white38),
                ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '核心 v${entry.coreVersion} · 指纹 ${entry.fingerprint}'
                    ' · ${entry.abi}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 9.5,
                      color: Colors.white38,
                      height: 1.1,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                if (busy)
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  XpSilverButton(
                    label: isCurrent
                        ? '已导入'
                        : installedVersion != null
                            ? '更新'
                            : '安装',
                    width: 52,
                    height: 24,
                    fontSize: 11,
                    onTap: isCurrent
                        ? () => _showCoreImported(entry)
                        : () => unawaited(_installSharedCore(entry)),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 卸载确认文案按条目形态分：DS 独立应用只能删安装记录、
  /// 直播配置删订阅、游戏包删落盘文件，默认才是删站点。
  String _uninstallMessage(MarketPluginEntry entry) {
    if (entry.entryType == 'apk') {
      return '确定移除「${entry.name}」的安装记录？应用本身请在系统设置里卸载。';
    }
    if (entry.entryType == 'live') {
      return '确定卸载「${entry.name}」？它加进来的直播订阅会一起移除。';
    }
    if (entry.entryType == 'source') {
      return '确定卸载「${entry.name}」？落盘的游戏文件会一起删掉。';
    }
    if (entry.entryType == 'import') {
      return '确定卸载「${entry.name}」？运行时文件和用依赖管理装过的包会一起清掉。';
    }
    return '确定卸载「${entry.name}」？它带进来的站点会一起移除。';
  }

  Future<void> _uninstall(MarketPluginEntry entry) async {
    if (_busyId.isNotEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => _XpConfirmDialog(
        title: '卸载插件',
        message: _uninstallMessage(entry),
        confirmText: '卸载',
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busyId = entry.pluginId);
    final outcome = await _store.uninstall(entry);
    if (!mounted) return;
    setState(() => _busyId = '');
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(outcome.message), duration: const Duration(seconds: 2)),
    );
  }

  /// 一键安装：把当前筛选下所有「可装且未装」的插件串行装完。
  ///
  /// 串行是刻意的——每个包都要解压落盘、再把里面的站点注册进站点列表，
  /// 并发装会抢同一个解压目录；一次一个，进度条也说得清是第几个。
  Future<void> _installAll() async {
    if (_busyId.isNotEmpty) return;
    final targets = _visible
        .where((entry) => entry.installable && !_isInstalled(entry))
        .toList(growable: false);
    if (targets.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('这里没有要装的插件，都已经装过了'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => _XpConfirmDialog(
        title: '全部安装',
        message: '将安装「$_category」下 ${targets.length} 个插件，'
            '装完这些插件带的站点会直接出现在站点列表里。',
        confirmText: '开始安装',
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busyId = 'all');
    final progress = ValueNotifier<double>(0);
    final label = ValueNotifier<String>('准备安装…');
    var dialogOpen = true;
    unawaited(
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => XpInstallProgressDialog(
          title: '正在安装 ${targets.length} 个插件',
          progress: progress,
          label: label,
        ),
      ).then((_) => dialogOpen = false),
    );

    var ok = 0;
    final failed = <String>[];
    for (var i = 0; i < targets.length; i++) {
      if (!mounted) break;
      final entry = targets[i];
      label.value = '第 ${i + 1}/${targets.length} 个：${entry.name}';
      MarketInstallOutcome outcome;
      try {
        outcome = await _store.install(
          entry,
          onProgress: (value, text) {
            progress.value = (i + value) / targets.length;
            label.value = '第 ${i + 1}/${targets.length} 个：${entry.name} · $text';
          },
        );
      } catch (error) {
        outcome = MarketInstallOutcome(ok: false, message: '$error');
      }
      if (outcome.ok) {
        ok++;
      } else {
        failed.add(entry.name);
      }
      progress.value = (i + 1) / targets.length;
    }
    label.value = failed.isEmpty ? '全部装好了：$ok 个' : '装好 $ok 个，${failed.length} 个没装上';
    await Future<void>.delayed(const Duration(milliseconds: 700));
    if (dialogOpen && mounted) Navigator.of(context, rootNavigator: true).pop();
    progress.dispose();
    label.dispose();
    if (!mounted) return;
    setState(() => _busyId = '');
    await _load();
    if (!mounted) return;
    final head = failed.take(3).join('、');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          failed.isEmpty
              ? '全部安装完成：$ok 个'
              : '装好 $ok 个；没装上：$head${failed.length > 3 ? ' 等' : ''}',
        ),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    final cores = _visibleCores;
    final skippedCores = _visibleSkippedCores;
    final coreMode = _category == '核心库';
    final installedEntries = _sectionEntries
        .where((entry) => _isInstalled(entry))
        .toList(growable: false);
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.045),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(installedEntries.length),
          if (_keyword.isNotEmpty) _keywordRow(),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 26),
              child: Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else ...[
            _categoryBar(),
            if (_category == '内核')
              _coreSection()
            else if (coreMode)
              // 核心库分类：只铺核心卡，插件网格与已装插件列表不掺。
              if (cores.isEmpty && skippedCores.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 22),
                  child: Center(
                    child: Text(
                      '核心库里还没有条目',
                      style: TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                  ),
                )
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (cores.isNotEmpty) _coreGrid(cores),
                    if (skippedCores.isNotEmpty)
                      _skippedCoreList(skippedCores),
                  ],
                )
            else ...[
              if (visible.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 22),
                  child: Center(
                    child: Text(
                      '这个分类下没有插件',
                      style: TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                  ),
                )
              else
                _grid(visible),
              // 「全部插件」下附核心库一节（同一仓库、另一段）。
              if (_category == '全部插件' &&
                  (cores.isNotEmpty || skippedCores.isNotEmpty))
                _sharedCoreSection(cores, skippedCores),
              if (installedEntries.isNotEmpty)
                _installedBlock(installedEntries),
            ],
          ],
        ],
      ),
    );
  }

  // ── 内核分区 ────────────────────────────────────────────────────────
  //
  // 引擎本体已经跟主仓分开发了，换核就走市场这张口子：同一套卡片，
  // 「装」的是核心引擎本身。校验、落盘、启动回滚全在 CoreLibraryManager，
  // 这里只管挑版本、给进度、问一句要不要重启。

  Future<void> _loadCores({bool force = false}) async {
    if (_coreLoading) return;
    if (!force && _coreIndex != null) return;
    setState(() {
      _coreLoading = true;
      _coreError = '';
    });
    try {
      final index = await _coreMarket.fetchIndex();
      if (!mounted) return;
      setState(() {
        _coreIndex = index;
        _coreLoading = false;
      });
    } on CoreMarketException catch (error) {
      if (!mounted) return;
      setState(() {
        _coreError = error.message;
        _coreLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _coreError = '市场暂时连不上，稍后再试';
        _coreLoading = false;
      });
    }
  }

  Widget _coreSection() {
    final state = _core.currentState;
    final target = CoreLibraryManager.supportedPlatform
        ? _core.currentTarget
        : null;
    final index = _coreIndex;
    final muted = Colors.white.withValues(alpha: 0.5);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
            ),
            child: Row(
              children: [
                const Icon(Icons.memory, size: 17, color: Colors.white70),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '当前核心',
                        style: TextStyle(
                          fontSize: 12,
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        state.version == null
                            ? '${state.activeSourceLabel}${state.pendingRestart ? ' · 待重启' : ''}'
                            : '${state.activeSourceLabel} · v${state.version}'
                                '${state.pendingRestart ? ' · 待重启' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10.5, color: muted, height: 1.2),
                      ),
                    ],
                  ),
                ),
                if (target != null)
                  Text(
                    _coreTargetLabel(target),
                    style: TextStyle(fontSize: 9.5, color: Colors.white38),
                  ),
              ],
            ),
          ),
          if (_coreBusyVersion.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '$_coreBusyLabel v$_coreBusyVersion'
                    '${_coreProgress == null ? '' : ' ${(_coreProgress! * 100).toStringAsFixed(0)}%'}',
                    style: TextStyle(fontSize: 10.5, color: muted),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: _coreProgress,
                minHeight: 3,
              ),
            ),
          ],
          const SizedBox(height: 6),
          if (_coreLoading && index == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else if (_coreError.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _coreError,
                      style: TextStyle(fontSize: 11, color: muted),
                    ),
                  ),
                  TextButton(
                    onPressed: () => unawaited(_loadCores(force: true)),
                    child: const Text(
                      '重试',
                      style: TextStyle(fontSize: 11.5),
                    ),
                  ),
                ],
              ),
            )
          else if (index != null)
            for (final release in index.releases)
              _coreRow(release, target, state),
          const SizedBox(height: 8),
          Row(
            children: [
              _coreAction('本地导入', _importCoreFromFile),
              const SizedBox(width: 6),
              // 2026-12-03 用户令「换了内核想换回原来内核怎么搞」：
              // 换回内置这颗**常显**——不管现在用的是内置还是导入核，
              // 都摆在明面上（已经是内置时点一下只回一句提示），
              // 不让人换了核之后找不到回头路。
              _coreAction(
                state.source == CoreLibrarySource.imported
                    ? '换回内置核心'
                    : '已是内置核心',
                _restoreBundledCore,
              ),
              const SizedBox(width: 6),
              _coreAction('市场源', _editCoreSource),
              const Spacer(),
              IconButton(
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                padding: EdgeInsets.zero,
                tooltip: '刷新内核市场',
                onPressed: _coreLoading
                    ? null
                    : () => unawaited(_loadCores(force: true)),
                icon: const Icon(
                  Icons.refresh,
                  size: 16,
                  color: Colors.white54,
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            '换核只换引擎本体，站点、书架和设置都不动。新核心要在重启之后才生效；'
            '如果它起不来，下次启动会自动退回内置核心。',
            style: TextStyle(fontSize: 10, color: Colors.white38, height: 1.45),
          ),
        ],
      ),
    );
  }

  Widget _coreAction(String label, Future<void> Function() onTap) {
    return GestureDetector(
      onTap: _coreBusyVersion.isNotEmpty ? null : () => unawaited(onTap()),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: const TextStyle(fontSize: 10.5, color: Colors.white60),
        ),
      ),
    );
  }

  Widget _coreRow(
    CoreMarketRelease release,
    CoreLibraryTarget? target,
    CoreLibraryState state,
  ) {
    final artifact = target == null ? null : release.artifactFor(target);
    final isCurrent = state.version != null && state.version == release.version;
    final busy = _coreBusyVersion == release.version;
    final meta = <String>[
      if (release.released != null) release.released!,
      if (artifact != null && artifact.sizeLabel.isNotEmpty) artifact.sizeLabel,
      if (target != null && artifact == null) '没有本机架构的包',
    ].join(' · ');
    final notes = release.notes ?? '';
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 7, 8, 7),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.035),
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'v${release.version}${isCurrent ? ' · 在用' : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                    ),
                  ),
                  if (meta.isNotEmpty)
                    Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 9.5,
                        color: Colors.white38,
                        height: 1.2,
                      ),
                    ),
                  if (notes.isNotEmpty)
                    Text(
                      notes,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 9.5,
                        color: Colors.white.withValues(alpha: 0.45),
                        height: 1.25,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (busy)
              const SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else if (isCurrent)
              const Icon(Icons.check_circle, size: 17, color: Colors.white38)
            else
              XpSilverButton(
                label: '换用',
                width: 50,
                height: 24,
                fontSize: 11,
                enabled: _coreBusyVersion.isEmpty && artifact != null,
                onTap: () => unawaited(_installCore(release)),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _installCore(CoreMarketRelease release) async {
    if (_coreBusyVersion.isNotEmpty) return;
    final target = CoreLibraryManager.supportedPlatform
        ? _core.currentTarget
        : null;
    final artifact = target == null ? null : release.artifactFor(target);
    if (artifact == null) {
      _toast('这个版本没有本机架构的包');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => _XpConfirmDialog(
        title: '换用 v${release.version}',
        message: '${_coreTargetLabel(target!)} · ${artifact.sizeLabel}\n\n'
            '${release.notes ?? '从市场下载这个版本的核心引擎。'}\n\n'
            '下完会先校验格式、架构和接口指纹，通过了才落到 App 私有目录。'
            '现在正在跑的核心不会被替换，重启之后才换。',
        confirmText: '下载并校验',
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _coreBusyVersion = release.version;
      _coreBusyLabel = '正在下载';
      _coreProgress = 0;
    });
    String? saved;
    try {
      saved = await _coreMarket.download(
        artifact,
        onProgress: (progress) {
          if (!mounted) return;
          setState(() => _coreProgress = progress.fraction);
        },
      );
      if (!mounted) return;
      setState(() {
        _coreBusyLabel = '正在校验';
        _coreProgress = null;
      });
      await _core.importCorePath(saved);
      if (!mounted) return;
      await _coreMarket.clearCache(keepPath: saved);
      saved = null;
      setState(() {
        _coreBusyVersion = '';
        _coreBusyLabel = '';
        _coreProgress = null;
      });
      await _askCoreRestart(release.version);
    } on CoreLibraryImportException catch (error) {
      _finishCoreBusy();
      _toast(error.message);
    } on CoreMarketException catch (error) {
      _finishCoreBusy();
      _toast(error.message);
    } catch (_) {
      _finishCoreBusy();
      _toast('换核没成功，原来的核心没动');
    } finally {
      if (saved != null) unawaited(_coreMarket.clearCache(keepPath: saved));
    }
  }

  void _finishCoreBusy() {
    if (!mounted) return;
    setState(() {
      _coreBusyVersion = '';
      _coreBusyLabel = '';
      _coreProgress = null;
    });
  }

  Future<void> _askCoreRestart(String version) async {
    final choice = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _XpConfirmDialog(
        title: '核心已备好',
        message: 'v$version 已经校验通过并保存。\n\n'
            '现在重启就立刻用新核心；不重启的话，下次打开 App 自动生效。',
        confirmText: '立即重启',
        cancelText: '下次打开时生效',
      ),
    );
    if (!mounted) return;
    if (choice != true) {
      _toast('已保存，下次打开 App 时生效');
      setState(() {});
      return;
    }
    final restarted = await _core.restartNow();
    if (!mounted) return;
    if (!restarted) {
      _toast('这台机器没法自动重启，下次打开时生效');
    }
  }

  Future<void> _importCoreFromFile() async {
    if (_coreBusyVersion.isNotEmpty) return;
    try {
      final result = await _core.pickAndImportCore();
      if (result == null || !mounted) return;
      await _askCoreRestart('导入的核心');
      setState(() {});
    } on CoreLibraryImportException catch (error) {
      _toast(error.message);
    } catch (_) {
      _toast('导入失败，确认选的是本机平台的核心文件');
    }
  }

  Future<void> _restoreBundledCore() async {
    if (_coreBusyVersion.isNotEmpty) return;
    if (_core.currentState.source != CoreLibrarySource.imported) {
      _toast('当前用的就是内置核心，不用换');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => _XpConfirmDialog(
        title: '恢复内置核心',
        message: '停用并删掉已导入的核心文件，下次启动用回主仓自带的那个。',
        confirmText: '恢复',
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await _core.restoreBundledCore();
      if (!mounted) return;
      _toast('已恢复内置核心，下次打开时生效');
      setState(() {});
    } catch (_) {
      _toast('恢复失败，稍后再试');
    }
  }

  Future<void> _editCoreSource() async {
    final current = await _coreMarket.sourceUrl();
    if (!mounted) return;
    final controller = TextEditingController(text: current);
    final saved = await showDialog<String>(
      context: context,
      builder: (_) => _XpInputDialog(
        controller: controller,
        title: '内核市场源',
        hint: 'manifest.json 地址，留空用默认',
        confirmText: '保存',
      ),
    );
    controller.dispose();
    if (saved == null || !mounted) return;
    await _coreMarket.setSourceUrl(saved);
    if (!mounted) return;
    await _loadCores(force: true);
  }

  String _coreTargetLabel(CoreLibraryTarget target) => switch (target) {
    CoreLibraryTarget.androidArmv7 => 'Android 32 位',
    CoreLibraryTarget.androidArm64 => 'Android 64 位',
    CoreLibraryTarget.windowsX64 => 'Windows x64',
    CoreLibraryTarget.linuxX64 => 'Linux x64',
    CoreLibraryTarget.macOSArm64 => 'macOS Apple 芯片',
    CoreLibraryTarget.macOSX64 => 'macOS Intel',
  };

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
      );
  }

  Widget _header(int installedCount) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 2),
      child: Row(
        children: [
          const Icon(Icons.extension_outlined, size: 18, color: Colors.white70),
          const SizedBox(width: 8),
          // 标题区可收缩：大字号 + 窄屏时不把右侧按钮挤出屏幕。
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    _marketTitle.isNotEmpty ? _marketTitle : '插件市场',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    '已装 $installedCount',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: Colors.white38),
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: EdgeInsets.zero,
            tooltip: '搜插件',
            onPressed: _openSearch,
            icon: const Icon(Icons.search, size: 18, color: Colors.white70),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: EdgeInsets.zero,
            tooltip: '全部安装',
            onPressed: _loading || _busyId.isNotEmpty
                ? null
                : () => unawaited(_installAll()),
            icon: const Icon(Icons.download_done, size: 18, color: Colors.white70),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: EdgeInsets.zero,
            tooltip: '刷新市场',
            onPressed: _loading ? null : () => unawaited(_load(refresh: true)),
            icon: const Icon(Icons.refresh, size: 18, color: Colors.white70),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: EdgeInsets.zero,
            tooltip: '从链接装插件',
            onPressed: _installFromLink,
            icon: const Icon(Icons.add, size: 20, color: Colors.white70),
          ),
        ],
      ),
    );
  }

  /// 当前搜索词（点 ✕ 清掉）。
  Widget _keywordRow() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '搜：$_keyword',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: Colors.white54),
            ),
          ),
          GestureDetector(
            onTap: () {
              _search.clear();
              setState(() {
                _keyword = '';
                _pageSize = _pageStep;
              });
            },
            child: const Icon(Icons.close, size: 14, color: Colors.white38),
          ),
        ],
      ),
    );
  }

  /// 搜索入口：弹 XP 输入框，不占页内一个常驻输入框。
  Future<void> _openSearch() async {
    final controller = TextEditingController(text: _search.text);
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _XpInputDialog(
        controller: controller,
        title: '搜插件',
        hint: '输入插件名里的字',
        confirmText: '搜索',
      ),
    );
    controller.dispose();
    if (!mounted || result == null) return;
    _search.text = result;
    setState(() {
      _keyword = result.trim();
      _pageSize = _pageStep;
    });
  }

  Widget _categoryBar() {
    final categories = _categories;
    // 分类条做成**单行横向可滑**（2026-12-03 用户令）：分类有一二十个，
    // 换行排会把下面内容挤下去、还滑不到后面的分类；横向 ListView 与
    // 外层纵向列表方向不同，不会抢手势。
    return SizedBox(
      height: 32,
      child: ListView.separated(
        key: const ValueKey('plugin-market-category-bar'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        physics: const BouncingScrollPhysics(),
        itemCount: categories.length,
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (_, index) {
          final name = categories[index];
          final selected = name == _category;
          return Center(
            child: GestureDetector(
              onTap: () {
                setState(() {
                  _category = name;
                  _pageSize = _pageStep;
                });
                if (name == '内核') unawaited(_loadCores());
              },
              child: Container(
                height: 26,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 11),
                decoration: BoxDecoration(
                  color: selected
                      ? Colors.white.withValues(alpha: 0.16)
                      : Colors.white.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(
                    color: selected
                        ? Colors.white.withValues(alpha: 0.28)
                        : Colors.transparent,
                  ),
                ),
                child: Text(
                  name,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 12,
                    color: selected ? Colors.white : Colors.white60,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _grid(List<MarketPluginEntry> entries) {
    // 用 Wrap 而不是 GridView：「我的」本身是 ListView，嵌进去的可滚动
    // 网格会和外层抢手势（也会让整页出现第二个 Scrollable）。
    return LayoutBuilder(
      builder: (_, constraints) {
        const gap = 8.0;
        const padding = 24.0;
        final cardWidth = (constraints.maxWidth - padding - gap) / 2;
        final shown = entries.length > _pageSize
            ? entries.sublist(0, _pageSize)
            : entries;
        final rest = entries.length - shown.length;
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final entry in shown)
                    SizedBox(
                      width: cardWidth,
                      height: cardWidth / 2.3,
                      child: _card(entry),
                    ),
                ],
              ),
              if (rest > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Center(
                    child: TextButton(
                      key: const ValueKey('plugin-market-more'),
                      onPressed: () =>
                          setState(() => _pageSize += _pageStep),
                      child: Text(
                        '显示更多（还有 $rest 个）',
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Colors.white70,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _card(MarketPluginEntry entry) {
    final installed = _isInstalled(entry);
    final supported = entry.unsupportedReason.isEmpty;
    final busy = _busyId == entry.pluginId;
    // 卡片是窄格子：字号、按钮、行高一起收，系统大字号也做上限，
    // 免得按钮被挤到卡片外（2026-12-15 用户反馈「安装按钮溢出错位」）。
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.1,
      child: Container(
        padding: const EdgeInsets.fromLTRB(9, 7, 9, 7),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                // 兼容点（2026-12-03 20:47 定版）：绿 = 鸿蒙影视能用，
                // 红 = 不能用，原因在卡片下行与「不支持」弹窗里。
                Container(
                  key: ValueKey('plugin-market-dot-${entry.pluginId}'),
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: supported
                        ? const Color(0xFF4CD964)
                        : const Color(0xFFFF5252),
                  ),
                ),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    entry.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      height: 1.15,
                    ),
                  ),
                ),
                if (entry.category.isNotEmpty) ...[
                  const SizedBox(width: 4),
                  Text(
                    entry.category,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        const TextStyle(fontSize: 9, color: Colors.white38),
                  ),
                ],
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: Text(
                    // 红点条目下行直接写不能用的原因（截断时点
                    // 「不支持」看全文）；绿点照旧显版本/站数。
                    // DS 独立应用的台账只记「已调起安装」（用户在
                    // 系统界面取消与否回不来），下行如实写这个态。
                    supported
                        ? installed && entry.entryType == 'apk'
                            ? '已调起安装 · v${entry.version}'
                            : 'v${entry.version}'
                                '${entry.stations > 1 ? ' · ${entry.stations} 站' : ''}'
                        : entry.unsupportedReason,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 9.5,
                      color: supported
                          ? Colors.white38
                          : const Color(0xFFFF8A80),
                      height: 1.1,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                if (busy)
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else
                  XpSilverButton(
                    label: !supported
                        ? '不支持'
                        : installed
                            ? '卸载'
                            : '安装',
                    width: 52,
                    height: 24,
                    fontSize: 11,
                    onTap: !supported
                        ? () => _showUnsupported(entry)
                        : installed
                            ? () => unawaited(_uninstall(entry))
                            : () => unawaited(_install(entry)),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _showUnsupported(MarketPluginEntry entry) {
    unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => _XpConfirmDialog(
          title: '这个装不了',
          message: entry.unsupportedReason,
          confirmText: '知道了',
          hideCancel: true,
        ),
      ),
    );
  }

  Widget _installedBlock(List<MarketPluginEntry> installedEntries) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: () =>
              setState(() => _expandedInstalled = !_expandedInstalled),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 12, 8),
            child: Row(
              children: [
                Text(
                  '已安装 ${installedEntries.length}',
                  style: const TextStyle(fontSize: 12, color: Colors.white70),
                ),
                const Spacer(),
                Icon(
                  _expandedInstalled ? Icons.expand_less : Icons.expand_more,
                  size: 18,
                  color: Colors.white38,
                ),
              ],
            ),
          ),
        ),
        if (_expandedInstalled)
          ...installedEntries.take(30).map(
                (entry) => Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 12, 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          entry.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.white70,
                          ),
                        ),
                      ),
                      Text(
                        'v${_installed[entry.pluginId] ?? entry.version}',
                        style:
                            const TextStyle(fontSize: 10, color: Colors.white30),
                      ),
                      // DS Python 运行时（独立进程版）：DS 同款
                      // 「依赖管理」入口——pip 装/卸 + 一键装九件套，
                      // 走 DsPythonRuntime，与内置引擎分开标注。
                      if (entry.entryType == 'import' &&
                          entry.pluginId == DsPythonRuntime.pluginId) ...[
                        const SizedBox(width: 10),
                        GestureDetector(
                          key: const ValueKey('plugin-market-deps-python'),
                          onTap: () => unawaited(
                            showDialog<void>(
                              context: context,
                              builder: (_) => const _PyDependencyDialog(),
                            ),
                          ),
                          child: const Text(
                            '依赖管理',
                            style: TextStyle(
                              fontSize: 11,
                              color: Color(0xFF7FC4FF),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(width: 8),
                      GestureDetector(
                        onTap: _busyId.isEmpty
                            ? () => unawaited(_uninstall(entry))
                            : null,
                        child: const Text(
                          '卸载',
                          style: TextStyle(fontSize: 11, color: Colors.white54),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
        const SizedBox(height: 4),
      ],
    );
  }

  Future<void> _installFromLink() async {
    final controller = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (dialogContext) => _XpInputDialog(controller: controller),
    );
    controller.dispose();
    final text = url?.trim() ?? '';
    if (text.isEmpty || !mounted) return;
    final outcome = await _store.installFromText(text);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(outcome.message),
        duration: const Duration(seconds: 3),
      ),
    );
    if (outcome.ok) await _load();
  }
}

/// XP 皮确认框（本文件内用，避免和全局弹窗样式打架）。
class _XpConfirmDialog extends StatelessWidget {
  const _XpConfirmDialog({
    required this.title,
    required this.message,
    required this.confirmText,
    this.hideCancel = false,
    this.cancelText = '取消',
  });

  final String title;
  final String message;
  final String confirmText;
  final bool hideCancel;
  final String cancelText;

  @override
  Widget build(BuildContext context) {
    return XpDialogHost(
      child: XpWindowFrame(
        maxWidth: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            XpTitleBar(title: title),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
              child: Text(
                message,
                style: const TextStyle(fontSize: 13, color: Color(0xFF1B1B18)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (!hideCancel) ...[
                    XpSilverButton(
                      label: cancelText,
                      width: 118,
                      onTap: () => Navigator.of(context).pop(false),
                    ),
                    const SizedBox(width: 8),
                  ],
                  XpSilverButton(
                    label: confirmText,
                    width: 84,
                    onTap: () => Navigator.of(context).pop(true),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// XP 皮输入框（加链接用）。
class _XpInputDialog extends StatelessWidget {
  const _XpInputDialog({
    required this.controller,
    this.title = '从链接装插件',
    this.hint = '粘贴插件包或订阅链接',
    this.confirmText = '确定',
  });

  final TextEditingController controller;
  final String title;
  final String hint;
  final String confirmText;

  @override
  Widget build(BuildContext context) {
    return XpDialogHost(
      child: XpWindowFrame(
        maxWidth: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            XpTitleBar(title: title),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 8),
              child: TextField(
                controller: controller,
                autofocus: true,
                style: const TextStyle(fontSize: 13, color: Color(0xFF1B1B18)),
                decoration: InputDecoration(
                  hintText: hint,
                  isDense: true,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  XpSilverButton(
                    label: '取消',
                    width: 84,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 8),
                  XpSilverButton(
                    label: confirmText,
                    width: 84,
                    onTap: () => Navigator.of(context).pop(controller.text),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// DS Python 运行时的「依赖管理」窗（DS 同款口径）：对市场装的
/// 独立进程运行时做 pip 安装/卸载/列表 + 运行自检 + 一键装九件
/// 套。页首把两套 Python 分清：这是市场运行时（独立进程），
/// App 内置的 Python 引擎（跑 py 站点的那个）是另一套，互不
/// 影响——不许在这儿冒充内置引擎的依赖管理。
class _PyDependencyDialog extends StatefulWidget {
  const _PyDependencyDialog();

  @override
  State<_PyDependencyDialog> createState() => _PyDependencyDialogState();
}

class _PyDependencyDialogState extends State<_PyDependencyDialog> {
  final _runtime = DsPythonRuntime.instance;
  final _input = TextEditingController();
  List<({String name, String version})> _deps = const [];
  String _status = '还没自检';
  String _log = '';
  bool _busy = false;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final deps = await _runtime.pipList();
      if (!mounted) return;
      setState(() {
        _deps = deps;
        _loaded = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loaded = true;
        _log = '$error';
      });
    }
  }

  Future<void> _probe() async {
    setState(() {
      _busy = true;
      _status = '自检中…';
    });
    final probe = await _runtime.probe();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = probe.version != null
          ? '能跑：Python ${probe.version}（独立进程）'
          : '跑不起来：${probe.detail}';
    });
  }

  Future<void> _runOp(
    String label,
    Future<RuntimeExecResult> future, {
    bool refreshAfter = true,
  }) async {
    setState(() {
      _busy = true;
      _log = '$label…';
    });
    final result = await future;
    if (!mounted) return;
    final out = (result.stdout + result.stderr).trim();
    setState(() {
      _busy = false;
      _log = result.ok
          ? '$label完成'
          : '$label没成：${result.summary}\n'
              '${out.length > 600 ? out.substring(out.length - 600) : out}';
    });
    if (refreshAfter) await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    const ink = Color(0xFF1B1B18);
    return XpDialogHost(
      child: XpWindowFrame(
        maxWidth: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            XpTitleBar(
              title: 'Python 运行时 · 依赖管理',
              onClose: () => Navigator.of(context).pop(),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 460),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '这是从插件市场装的 Python 运行时（独立进程版），'
                      '依赖装进它自己的包目录；App 内置的 Python 引擎'
                      '是另一套，互不影响。',
                      style: TextStyle(fontSize: 11.5, color: ink),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _status,
                            style: const TextStyle(fontSize: 12, color: ink),
                          ),
                        ),
                        XpSilverButton(
                          label: '运行自检',
                          width: 84,
                          height: 26,
                          fontSize: 11.5,
                          enabled: !_busy,
                          onTap: () => unawaited(_probe()),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _input,
                            style: const TextStyle(fontSize: 12.5, color: ink),
                            decoration: const InputDecoration(
                              hintText: '包名，如 httpx 或 httpx==0.27.0',
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        XpSilverButton(
                          label: '安装',
                          width: 64,
                          height: 26,
                          fontSize: 11.5,
                          enabled: !_busy,
                          onTap: () {
                            final pkg = _input.text.trim();
                            if (pkg.isEmpty) return;
                            _input.clear();
                            unawaited(_runOp(
                              '安装 $pkg',
                              _runtime.pipInstall([pkg]),
                            ));
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        XpSilverButton(
                          label: '一键装九件套',
                          width: 118,
                          height: 26,
                          fontSize: 11.5,
                          enabled: !_busy,
                          onTap: () => unawaited(_runOp(
                            '一键装九件套（${kSpiderDependencyBundle.join('、')}）',
                            _runtime.pipInstallSpiderBundle(),
                          )),
                        ),
                        const SizedBox(width: 8),
                        XpSilverButton(
                          label: '刷新列表',
                          width: 84,
                          height: 26,
                          fontSize: 11.5,
                          enabled: !_busy,
                          onTap: () => unawaited(_refresh()),
                        ),
                        if (_busy) ...[
                          const SizedBox(width: 10),
                          const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _loaded ? '已装依赖 ${_deps.length} 个' : '依赖列表读取中…',
                      style: const TextStyle(
                        fontSize: 12,
                        color: ink,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    for (final dep in _deps)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${dep.name} ${dep.version}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12, color: ink),
                              ),
                            ),
                            if (dep.name.toLowerCase() != 'pip')
                              GestureDetector(
                                onTap: _busy
                                    ? null
                                    : () => unawaited(_runOp(
                                          '卸载 ${dep.name}',
                                          _runtime.pipUninstall(dep.name),
                                        )),
                                child: const Text(
                                  '卸载',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFFB03030),
                                  ),
                                ),
                              )
                            else
                              const Text(
                                'pip 本体不卸',
                                style: TextStyle(fontSize: 10, color: Colors.grey),
                              ),
                          ],
                        ),
                      ),
                    if (_log.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(
                        _log,
                        style: const TextStyle(fontSize: 11, color: ink),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  XpSilverButton(
                    label: '关闭',
                    width: 84,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
