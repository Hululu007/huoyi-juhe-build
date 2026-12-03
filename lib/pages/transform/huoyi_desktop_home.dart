import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../services/transform/neon_theme.dart';
import '../../services/transform/transform_settings_store.dart';
import '../../widgets/editable_bottom_nav_bar.dart';

/// 火蚁变身包的桌面式首页（S3 界面段，布局键 huoyi_win7_desktop）。
///
/// 形态参照火蚁 tree_104 的 win7_desktop / xp_desktop：墙纸＋左侧
/// 图标列（渐变色块图标＋白字标题、满列换列）＋底部任务栏（开始
/// 钮＋当前位置条目）＋开始菜单（全入口列表）＋长按编辑态拖动
/// 换位；Win7 与 XP 两套皮肤同构不同色（Win7 深蓝玻璃墙纸＋深灰
/// 任务栏，XP 蓝天绿山丘墙纸＋Luna 蓝任务栏＋绿开始钮＋浅色菜单）。
/// 全部在本壳自写，不搬火蚁代码；与火蚁的一处结构差异如实记：
/// 火蚁桌面点图标是开「窗口」（自带窗口管理器），本壳是页签壳，
/// 图标点按＝切到对应页签/打开对应功能页，任务栏条目表示当前
/// 所在页签，不假装有窗口层。
///
/// 数据纪律（S3 定版）：图标/入口只来自本壳现行入口（七页签＋
/// 搜索/市场/变身/设置四个功能页，页签图标文案与底栏同源
/// [bottomNavTabDef]），不另立假数据；皮肤与图标顺序落变身设置
/// 账（[HuoyiDesktopPrefs]），不污染内置账。

/// 桌面皮肤（同一桌面、两套外观，存变身账 `desktopSkin`）。
enum HuoyiDesktopSkin {
  win7('win7', 'Win7'),
  xp('xp', 'XP');

  const HuoyiDesktopSkin(this.wireName, this.label);

  final String wireName;
  final String label;

  static HuoyiDesktopSkin fromWire(String? value) => switch (value) {
    'xp' => HuoyiDesktopSkin.xp,
    _ => HuoyiDesktopSkin.win7,
  };
}

/// 一个桌面入口：页签入口带 [tabId]（与壳层页签 id 同名），
/// 功能入口带 [actionId]；两者必居其一，壳层据此分发。
@immutable
class HuoyiDesktopEntry {
  const HuoyiDesktopEntry({
    required this.id,
    required this.label,
    required this.icon,
    required this.gradient,
    this.tabId,
    this.actionId,
  });

  final String id;
  final String label;
  final IconData icon;

  /// 图标底块渐变（一深一浅，成套彩色，亮/深墙纸上都可读）。
  final List<Color> gradient;

  final String? tabId;
  final String? actionId;

  bool get isTab => tabId != null;
}

/// 桌面默认入口顺序：我的（电脑位）置顶，其余按页签与功能排。
const List<String> kHuoyiDesktopDefaultOrder = <String>[
  'mine',
  'home',
  'drama',
  'live',
  'actress',
  'library',
  'game',
  'search',
  'market',
  'transform',
  'settings',
];

/// 桌面入口全集（数据源＝本壳现行入口）：七页签的图标/文案走
/// 底栏同一份定义 [bottomNavTabDef]，功能入口为壳层真实页面。
List<HuoyiDesktopEntry> huoyiDesktopEntries({required bool actressUnlocked}) {
  HuoyiDesktopEntry tab(String id, List<Color> gradient) {
    final def = bottomNavTabDef(id, actressUnlocked: actressUnlocked);
    return HuoyiDesktopEntry(
      id: id,
      label: def.label,
      icon: def.icon,
      gradient: gradient,
      tabId: id,
    );
  }

  return <HuoyiDesktopEntry>[
    tab('mine', const [Color(0xFF3A93FF), Color(0xFF0058E6)]),
    tab('home', const [Color(0xFF6366F1), Color(0xFF4338CA)]),
    tab('drama', const [Color(0xFFA855F7), Color(0xFF7E22CE)]),
    tab('live', const [Color(0xFFF25022), Color(0xFFC2410C)]),
    tab('actress', const [Color(0xFFEC4899), Color(0xFFDB2777)]),
    tab('library', const [Color(0xFF0EA5A4), Color(0xFF0F766E)]),
    tab('game', const [Color(0xFFEAB308), Color(0xFFA16207)]),
    const HuoyiDesktopEntry(
      id: 'search',
      label: '搜索',
      icon: LucideIcons.search,
      gradient: [Color(0xFF38BDF8), Color(0xFF0369A1)],
      actionId: 'search',
    ),
    const HuoyiDesktopEntry(
      id: 'market',
      label: '插件市场',
      icon: LucideIcons.layout_grid,
      gradient: [Color(0xFF06B6D4), Color(0xFF0284C7)],
      actionId: 'market',
    ),
    const HuoyiDesktopEntry(
      id: 'transform',
      label: '变身包',
      icon: LucideIcons.wand_sparkles,
      gradient: [Color(0xFFB14BFF), Color(0xFF7B2BD6)],
      actionId: 'transform',
    ),
    const HuoyiDesktopEntry(
      id: 'settings',
      label: '设置',
      icon: LucideIcons.settings,
      gradient: [Color(0xFF64748B), Color(0xFF475569)],
      actionId: 'settings',
    ),
  ];
}

/// 把存下来的图标顺序规整成合法顺序：未知/重复 id 丢弃，默认
/// 列表里有但存表里没有的按默认相对顺序补到末尾；没存过回默认。
List<String> resolveDesktopIconOrder(
  List<String>? stored,
  List<String> defaults,
) {
  if (stored == null) return List.of(defaults);
  final order = <String>[];
  for (final id in stored) {
    if (defaults.contains(id) && !order.contains(id)) order.add(id);
  }
  for (final id in defaults) {
    if (!order.contains(id)) order.add(id);
  }
  return order;
}

/// 桌面偏好（皮肤＋图标顺序）：存取走变身设置账当前生效账
/// （变身包命名空间），恢复内置后这本账原样躺着、再变回来
/// 读回自己的皮肤与顺序（双账口径）。
class HuoyiDesktopPrefs extends ChangeNotifier {
  HuoyiDesktopPrefs({required TransformSettingsStore store})
    // 接缝参数名是公开口径，私有字段名有意不同，不用初始化形参。
    : _store = store; // ignore: prefer_initializing_formals

  final TransformSettingsStore _store;

  static const String skinKey = 'desktopSkin';
  static const String iconOrderKey = 'desktopIconOrder';

  HuoyiDesktopSkin _skin = HuoyiDesktopSkin.win7;
  List<String> _iconOrder = List.of(kHuoyiDesktopDefaultOrder);
  bool _loaded = false;

  HuoyiDesktopSkin get skin => _skin;
  List<String> get iconOrder => List.unmodifiable(_iconOrder);
  bool get loaded => _loaded;

  Future<void> load() async {
    _skin = HuoyiDesktopSkin.fromWire(await _store.read<String>(skinKey));
    final stored = await _store.read<List<dynamic>>(iconOrderKey);
    _iconOrder = resolveDesktopIconOrder(
      stored?.cast<String>(),
      kHuoyiDesktopDefaultOrder,
    );
    _loaded = true;
    notifyListeners();
  }

  // 写入顺序口径：先改内存态发通知（界面即时响应），落盘紧随；
  // 通知若排在真实文件 IO 之后，慢盘会让界面迟钝、控件测试区
  // 里 IO 不完成还会把通知吞掉。账面结果与先落盘后通知一致。
  Future<void> setSkin(HuoyiDesktopSkin skin) async {
    if (skin == _skin) return;
    _skin = skin;
    notifyListeners();
    await _store.write(skinKey, skin.wireName);
  }

  Future<void> saveIconOrder(List<String> order) async {
    _iconOrder = resolveDesktopIconOrder(order, kHuoyiDesktopDefaultOrder);
    notifyListeners();
    await _store.write(iconOrderKey, _iconOrder);
  }
}

/// 单个图标的占位高（底块 48＋标题行＋下间距），满列换列按它算。
const double _kDesktopItemExtent = 92;

/// Win7 皮肤配色（深蓝玻璃墙纸＋深灰任务栏＋蓝强调）。
abstract final class _Win7Skin {
  static const Color taskBarBg = Color(0xCC1C1C1C);
  static const Color startMenuBg = Color(0xE6202020);
  static const Color accentBlue = Color(0xFF0078D4);
  static const Color hoverBg = Color(0x22FFFFFF);
  static const List<Color> wallpaperGradient = [
    Color(0xFF0F4C81),
    Color(0xFF1E88E5),
    Color(0xFF002147),
  ];
}

/// XP 皮肤配色（Luna 蓝任务栏＋绿开始钮＋蓝标题头）。
abstract final class _XpSkin {
  static const Color taskBarTop = Color(0xFF3168D5);
  static const Color taskBarMid = Color(0xFF4993E6);
  static const Color taskBarBottom = Color(0xFF2157D6);
  static const Color startGreenTop = Color(0xFF5EAC56);
  static const Color startGreenBottom = Color(0xFF3C873C);
  static const Color titleLeft = Color(0xFF0058E6);
  static const Color titleMid = Color(0xFF3A93FF);
  static const Color entryBg = Color(0xFF3F8CF3);
  static const Color entryActiveBg = Color(0xFF1C4FB8);
  static const Color menuBody = Colors.white;
  static const Color menuText = Color(0xFF1A1A1A);
}

/// 桌面首页本体：墙纸＋图标列＋任务栏＋开始菜单。
class HuoyiDesktopHome extends StatefulWidget {
  const HuoyiDesktopHome({
    super.key,
    required this.entries,
    required this.prefs,
    required this.onEntryTap,
    required this.currentTabId,
    required this.packName,
    this.neon = false,
  });

  /// 桌面入口全集（顺序以 prefs 的存盘顺序为准，本表只供查定义）。
  final List<HuoyiDesktopEntry> entries;

  /// 桌面偏好（皮肤/图标顺序，走变身账）。
  final HuoyiDesktopPrefs prefs;

  /// 点入口（页签切换/功能页打开由壳层分发）。
  final ValueChanged<HuoyiDesktopEntry> onEntryTap;

  /// 当前所在页签 id（任务栏条目高亮用）。
  final String currentTabId;

  /// 变身包核心名称（开始菜单头显示）。
  final String packName;

  /// 霓虹主题键生效时为真：墙纸叠霓虹光晕、图标带发光描边、
  /// 任务栏走霓虹玻璃——布局键（桌面）与主题键（霓虹）在同一
  /// 张脸上同时成立。
  final bool neon;

  @override
  State<HuoyiDesktopHome> createState() => _HuoyiDesktopHomeState();
}

class _HuoyiDesktopHomeState extends State<HuoyiDesktopHome> {
  bool _editing = false;
  bool _startOpen = false;

  @override
  void initState() {
    super.initState();
    widget.prefs.addListener(_onPrefsChanged);
    if (!widget.prefs.loaded) unawaited(widget.prefs.load());
  }

  @override
  void dispose() {
    widget.prefs.removeListener(_onPrefsChanged);
    super.dispose();
  }

  void _onPrefsChanged() {
    if (mounted) setState(() {});
  }

  HuoyiDesktopEntry _entryById(String id) => widget.entries.firstWhere(
    (entry) => entry.id == id,
    orElse: () => widget.entries.first,
  );

  List<HuoyiDesktopEntry> get _orderedEntries => <HuoyiDesktopEntry>[
    for (final id in widget.prefs.iconOrder) _entryById(id),
  ];

  void _onIconTap(HuoyiDesktopEntry entry) {
    if (_editing) return;
    setState(() => _startOpen = false);
    widget.onEntryTap(entry);
  }

  @override
  Widget build(BuildContext context) {
    final skin = widget.prefs.skin;
    final topInset = MediaQuery.paddingOf(context).top;
    return Stack(
      key: const ValueKey('huoyi-desktop'),
      children: [
        Positioned.fill(child: _wallpaper(skin)),
        Positioned(
          top: topInset + 24,
          left: 16,
          // bottom 留给任务栏：不给底界图标列高度无限，满列换列
          // 算不出每列个数、图标会压进任务栏（火蚁同款坑）。
          bottom: 56,
          child: _DesktopIconColumn(
            entries: _orderedEntries,
            skin: skin,
            neon: widget.neon,
            editing: _editing,
            onIconTap: _onIconTap,
            onEnterEdit: () => setState(() => _editing = true),
            onOrderChanged: (ids) =>
                unawaited(widget.prefs.saveIconOrder(ids)),
          ),
        ),
        if (_editing)
          Positioned(
            top: topInset + 8,
            right: 12,
            child: _DesktopEditBar(
              onDone: () => setState(() => _editing = false),
            ),
          ),
        if (_startOpen)
          Positioned.fill(
            child: GestureDetector(
              key: const ValueKey('huoyi-start-dismiss'),
              onTap: () => setState(() => _startOpen = false),
              child: Container(color: Colors.black.withValues(alpha: 0.25)),
            ),
          ),
        if (_startOpen)
          Positioned(
            left: 8,
            bottom: 56,
            child: _StartMenu(
              skin: skin,
              neon: widget.neon,
              packName: widget.packName,
              entries: _orderedEntries,
              currentSkin: skin,
              onEntryTap: _onIconTap,
              onSkinSelected: (next) =>
                  unawaited(widget.prefs.setSkin(next)),
            ),
          ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: _Taskbar(
            skin: skin,
            neon: widget.neon,
            currentEntry: _entryById(widget.currentTabId),
            startOpen: _startOpen,
            onStartTap: () => setState(() => _startOpen = !_startOpen),
          ),
        ),
      ],
    );
  }

  Widget _wallpaper(HuoyiDesktopSkin skin) {
    final base = switch (skin) {
      HuoyiDesktopSkin.win7 => const DecoratedBox(
        key: ValueKey('huoyi-wallpaper-win7'),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: _Win7Skin.wallpaperGradient,
          ),
        ),
      ),
      HuoyiDesktopSkin.xp => const CustomPaint(
        key: ValueKey('huoyi-wallpaper-xp'),
        painter: _XpHillsPainter(),
        child: SizedBox.expand(),
      ),
    };
    if (!widget.neon) return base;
    // 霓虹氛围：深紫罩底＋左洋红/右青两团光晕压在墙纸上。
    return Stack(
      fit: StackFit.expand,
      children: [
        base,
        const DecoratedBox(
          decoration: BoxDecoration(color: Color(0x59120B20)),
        ),
        Positioned(
          left: -120,
          top: 180,
          child: _halo(NeonPalette.pink, 340),
        ),
        Positioned(
          right: -120,
          top: 140,
          child: _halo(NeonPalette.cyan, 320),
        ),
      ],
    );
  }

  Widget _halo(Color color, double size) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            stops: const [0, 0.45, 1],
            colors: [
              color.withValues(alpha: 0.30),
              color.withValues(alpha: 0.16),
              color.withValues(alpha: 0),
            ],
          ),
        ),
      ),
    );
  }
}

/// XP 墙纸（代码自绘，不用图片素材）：蓝天渐变＋两团绿色山丘。
class _XpHillsPainter extends CustomPainter {
  const _XpHillsPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final sky = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFF3A93FF), Color(0xFF7DB3E8), Color(0xFFBFE0F7)],
        stops: [0, 0.55, 1],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, sky);
    final hillBack = Paint()..color = const Color(0xFF6DBE45);
    final hillFront = Paint()..color = const Color(0xFF4CA63A);
    final back = Path()
      ..moveTo(0, size.height * 0.72)
      ..quadraticBezierTo(
        size.width * 0.35,
        size.height * 0.52,
        size.width,
        size.height * 0.68,
      )
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(back, hillBack);
    final front = Path()
      ..moveTo(0, size.height * 0.84)
      ..quadraticBezierTo(
        size.width * 0.6,
        size.height * 0.66,
        size.width,
        size.height * 0.82,
      )
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(front, hillFront);
  }

  @override
  bool shouldRepaint(_XpHillsPainter oldDelegate) => false;
}

/// 图标底块：圆角渐变色块＋白色字形＋浅边投影；霓虹态加一圈
/// 渐变发光描边。
class _DesktopIconBadge extends StatelessWidget {
  const _DesktopIconBadge({required this.entry, required this.neon});

  final HuoyiDesktopEntry entry;
  final bool neon;

  @override
  Widget build(BuildContext context) {
    const size = 48.0;
    final badge = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: entry.gradient,
        ),
        borderRadius: BorderRadius.circular(size * 0.25),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.55),
          width: 1,
        ),
        boxShadow: const [
          BoxShadow(color: Colors.black38, blurRadius: 6, offset: Offset(0, 2)),
        ],
      ),
      child: Icon(entry.icon, size: size * 0.58, color: Colors.white),
    );
    if (!neon) return badge;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.25 + 1.5),
        gradient: NeonPalette.edgeGradient,
        boxShadow: [NeonPalette.bloom(NeonPalette.purple, blur: 14)],
      ),
      child: Padding(padding: const EdgeInsets.all(1.5), child: badge),
    );
  }
}

/// 图标本体（底块＋白字标题，标题带阴影保证亮墙纸上可读）。
class _DesktopIcon extends StatelessWidget {
  const _DesktopIcon({required this.entry, required this.neon});

  final HuoyiDesktopEntry entry;
  final bool neon;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 68,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _DesktopIconBadge(entry: entry, neon: neon),
          const SizedBox(height: 4),
          Text(
            entry.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              shadows: [
                Shadow(color: Colors.black54, blurRadius: 4, offset: Offset(0, 1)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 图标列：满列换列（按可用高度算每列个数）；非编辑态点按开
/// 入口、长按进编辑态；编辑态拖动换位（拖到图标上＝互换、拖到
/// 尾列空格＝移过去），落位立刻存变身账。
class _DesktopIconColumn extends StatelessWidget {
  const _DesktopIconColumn({
    required this.entries,
    required this.skin,
    required this.neon,
    required this.editing,
    required this.onIconTap,
    required this.onEnterEdit,
    required this.onOrderChanged,
  });

  final List<HuoyiDesktopEntry> entries;
  final HuoyiDesktopSkin skin;
  final bool neon;
  final bool editing;
  final ValueChanged<HuoyiDesktopEntry> onIconTap;
  final VoidCallback onEnterEdit;
  final ValueChanged<List<String>> onOrderChanged;

  String get _keyPrefix =>
      skin == HuoyiDesktopSkin.xp ? 'xp-desktop-icon' : 'win7-desktop-icon';

  void _swap(HuoyiDesktopEntry dragged, HuoyiDesktopEntry target) {
    if (dragged.id == target.id) return;
    final ids = entries.map((e) => e.id).toList();
    final from = ids.indexOf(dragged.id);
    final to = ids.indexOf(target.id);
    if (from < 0 || to < 0) return;
    ids[from] = target.id;
    ids[to] = dragged.id;
    onOrderChanged(ids);
  }

  void _moveToIndex(HuoyiDesktopEntry dragged, int targetIndex) {
    final ids = entries.map((e) => e.id).toList();
    final from = ids.indexOf(dragged.id);
    if (from < 0) return;
    ids.removeAt(from);
    var to = targetIndex;
    if (to > ids.length) to = ids.length;
    if (to < 0) to = 0;
    if (to == from) return;
    ids.insert(to, dragged.id);
    onOrderChanged(ids);
  }

  Widget _item(HuoyiDesktopEntry entry, {required bool hovered}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 20),
      child: Container(
        decoration: hovered || editing
            ? BoxDecoration(
                color: Colors.white.withValues(alpha: editing ? 0.10 : 0.18),
                borderRadius: BorderRadius.circular(8),
                border: editing
                    ? Border.all(color: Colors.white.withValues(alpha: 0.35))
                    : null,
              )
            : null,
        child: InkWell(
          key: ValueKey('$_keyPrefix-${entry.id}'),
          onTap: editing ? () {} : () => onIconTap(entry),
          onLongPress: editing ? null : onEnterEdit,
          child: _DesktopIcon(entry: entry, neon: neon),
        ),
      ),
    );
  }

  Widget _dragTarget(HuoyiDesktopEntry entry) {
    if (!editing) return _item(entry, hovered: false);
    return DragTarget<HuoyiDesktopEntry>(
      onWillAcceptWithDetails: (details) => details.data.id != entry.id,
      onAcceptWithDetails: (details) => _swap(details.data, entry),
      builder: (context, candidateData, rejectedData) {
        return LongPressDraggable<HuoyiDesktopEntry>(
          data: entry,
          feedback: Material(
            color: Colors.transparent,
            child: Opacity(
              opacity: 0.85,
              child: _DesktopIcon(entry: entry, neon: neon),
            ),
          ),
          childWhenDragging: Opacity(
            opacity: 0.3,
            child: _item(entry, hovered: false),
          ),
          child: _item(entry, hovered: candidateData.isNotEmpty),
        );
      },
    );
  }

  Widget _emptySlot(int linearIndex) {
    return DragTarget<HuoyiDesktopEntry>(
      onWillAcceptWithDetails: (_) => true,
      onAcceptWithDetails: (details) => _moveToIndex(details.data, linearIndex),
      builder: (context, candidateData, rejectedData) {
        return Container(
          key: ValueKey('$_keyPrefix-empty-$linearIndex'),
          width: 68,
          height: _kDesktopItemExtent - 20,
          margin: const EdgeInsets.only(bottom: 20),
          decoration: BoxDecoration(
            color: Colors.white.withValues(
              alpha: candidateData.isNotEmpty ? 0.16 : 0.05,
            ),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.white.withValues(alpha: 0.35)),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        var perColumn = (constraints.maxHeight / _kDesktopItemExtent).floor();
        if (perColumn < 1) perColumn = 1;
        if (perColumn > entries.length) perColumn = entries.length;
        final columns = <List<HuoyiDesktopEntry>>[];
        for (var i = 0; i < entries.length; i += perColumn) {
          final end = i + perColumn > entries.length
              ? entries.length
              : i + perColumn;
          columns.add(entries.sublist(i, end));
        }
        return Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var c = 0; c < columns.length; c++) ...[
              if (c > 0) const SizedBox(width: 20),
              Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  for (final entry in columns[c]) _dragTarget(entry),
                  if (editing && c == columns.length - 1)
                    for (var row = columns[c].length; row < perColumn; row++)
                      _emptySlot(c * perColumn + row),
                ],
              ),
            ],
          ],
        );
      },
    );
  }
}

/// 编辑态顶栏：一句提示＋「完成」钮（退出由它负责）。
class _DesktopEditBar extends StatelessWidget {
  const _DesktopEditBar({required this.onDone});

  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text(
          '拖动图标换位',
          style: TextStyle(
            color: Colors.white,
            fontSize: 12,
            shadows: [
              Shadow(color: Colors.black54, blurRadius: 4, offset: Offset(0, 1)),
            ],
          ),
        ),
        const SizedBox(width: 10),
        Material(
          color: Colors.black.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            key: const ValueKey('huoyi-desktop-edit-done'),
            borderRadius: BorderRadius.circular(16),
            onTap: onDone,
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 7),
              child: Text(
                '完成',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 任务栏：48 高；左起开始钮，后跟当前页签条目。Win7＝深灰半
/// 透明＋窗口字形开始钮；XP＝Luna 蓝渐变＋绿开始钮（四格小窗格
/// 代码色块＋「开始」字样）。
class _Taskbar extends StatelessWidget {
  const _Taskbar({
    required this.skin,
    required this.neon,
    required this.currentEntry,
    required this.startOpen,
    required this.onStartTap,
  });

  final HuoyiDesktopSkin skin;
  final bool neon;
  final HuoyiDesktopEntry currentEntry;
  final bool startOpen;
  final VoidCallback onStartTap;

  @override
  Widget build(BuildContext context) {
    final isXp = skin == HuoyiDesktopSkin.xp;
    return Container(
      key: const ValueKey('huoyi-taskbar'),
      height: 48,
      decoration: BoxDecoration(
        color: isXp ? null : _Win7Skin.taskBarBg,
        gradient: isXp
            ? const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  _XpSkin.taskBarTop,
                  _XpSkin.taskBarMid,
                  _XpSkin.taskBarBottom,
                ],
                stops: [0, 0.12, 1],
              )
            : (neon
                  ? const LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      colors: [Color(0xE61B1030), Color(0xE6120B20)],
                    )
                  : null),
        border: neon && !isXp
            ? const Border(top: BorderSide(color: NeonPalette.lineOnDark))
            : null,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (isXp) _xpStartButton() else _win7StartButton(),
          const SizedBox(width: 8),
          _currentChip(isXp),
          const Spacer(),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Text(
              isXp ? 'XP' : 'Win7',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.75),
                fontSize: 11,
                letterSpacing: 1,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _win7StartButton() {
    return InkWell(
      key: const ValueKey('win7-start-button'),
      onTap: onStartTap,
      child: Container(
        padding: const EdgeInsets.all(10),
        child: Icon(
          Icons.window,
          color: startOpen ? Colors.white : _Win7Skin.accentBlue,
          size: 28,
        ),
      ),
    );
  }

  Widget _xpStartButton() {
    return InkWell(
      key: const ValueKey('xp-start-button'),
      onTap: onStartTap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [_XpSkin.startGreenTop, _XpSkin.startGreenBottom],
          ),
          borderRadius: BorderRadius.only(
            topRight: Radius.circular(12),
            bottomRight: Radius.circular(12),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 四格小窗格：代码画的四个色块，不用任何标志图。
            SizedBox(
              width: 20,
              height: 20,
              child: Column(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Expanded(child: Container(color: const Color(0xFFF65314))),
                        const SizedBox(width: 2),
                        Expanded(child: Container(color: const Color(0xFF7CBB00))),
                      ],
                    ),
                  ),
                  const SizedBox(height: 2),
                  Expanded(
                    child: Row(
                      children: [
                        Expanded(child: Container(color: const Color(0xFF00A1F1))),
                        const SizedBox(width: 2),
                        Expanded(child: Container(color: const Color(0xFFFFBB00))),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Text(
              '开始',
              style: TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.bold,
                fontStyle: FontStyle.italic,
                shadows: [Shadow(color: Colors.black38, blurRadius: 2)],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _currentChip(bool isXp) {
    return Container(
      key: const ValueKey('huoyi-taskbar-current'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: isXp ? _XpSkin.entryActiveBg : _Win7Skin.hoverBg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: isXp
              ? Colors.white.withValues(alpha: 0.45)
              : _Win7Skin.accentBlue,
          width: 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(currentEntry.icon, size: 18, color: Colors.white),
          const SizedBox(width: 5),
          Text(
            currentEntry.label,
            style: const TextStyle(color: Colors.white, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

/// 开始菜单：底部弹出的入口面板。Win7＝深色玻璃（包名头＋白字
/// 列表）；XP＝蓝渐变头＋白身深字。含全部入口（按桌面顺序）与
/// 皮肤切换行（Win7/XP 两钮，当前皮肤高亮）。
class _StartMenu extends StatelessWidget {
  const _StartMenu({
    required this.skin,
    required this.neon,
    required this.packName,
    required this.entries,
    required this.currentSkin,
    required this.onEntryTap,
    required this.onSkinSelected,
  });

  final HuoyiDesktopSkin skin;
  final bool neon;
  final String packName;
  final List<HuoyiDesktopEntry> entries;
  final HuoyiDesktopSkin currentSkin;
  final ValueChanged<HuoyiDesktopEntry> onEntryTap;
  final ValueChanged<HuoyiDesktopSkin> onSkinSelected;

  @override
  Widget build(BuildContext context) {
    final isXp = skin == HuoyiDesktopSkin.xp;
    final bodyText = isXp ? _XpSkin.menuText : Colors.white;
    final dimText = isXp
        ? _XpSkin.menuText.withValues(alpha: 0.6)
        : Colors.white.withValues(alpha: 0.65);
    return Material(
      key: const ValueKey('huoyi-start-menu'),
      color: Colors.transparent,
      child: Container(
        width: 264,
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.62,
        ),
        decoration: BoxDecoration(
          color: isXp ? _XpSkin.menuBody : _Win7Skin.startMenuBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: neon
                ? NeonPalette.purple.withValues(alpha: 0.6)
                : Colors.white.withValues(alpha: 0.25),
            width: 1,
          ),
          boxShadow: const [
            BoxShadow(color: Colors.black54, blurRadius: 18, offset: Offset(0, 6)),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                gradient: isXp
                    ? const LinearGradient(
                        colors: [_XpSkin.titleMid, _XpSkin.titleLeft],
                      )
                    : null,
                color: isXp ? null : Colors.white.withValues(alpha: 0.08),
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(10),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    LucideIcons.wand_sparkles,
                    size: 18,
                    color: isXp ? Colors.white : NeonPalette.purple,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    packName,
                    style: TextStyle(
                      color: isXp ? Colors.white : Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '变身中',
                    style: TextStyle(color: dimText, fontSize: 11),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 6),
                children: [
                  for (final entry in entries)
                    InkWell(
                      key: ValueKey('huoyi-start-entry-${entry.id}'),
                      onTap: () => onEntryTap(entry),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: entry.gradient,
                                ),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Icon(
                                entry.icon,
                                size: 17,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              entry.label,
                              style: TextStyle(color: bodyText, fontSize: 14),
                            ),
                          ],
                        ),
                      ),
                    ),
                  Divider(color: dimText.withValues(alpha: 0.3), height: 12),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
                    child: Row(
                      children: [
                        Text(
                          '桌面外观',
                          style: TextStyle(color: dimText, fontSize: 12),
                        ),
                        const Spacer(),
                        for (final option in HuoyiDesktopSkin.values) ...[
                          const SizedBox(width: 6),
                          _skinChip(option, bodyText, isXp),
                        ],
                      ],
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

  Widget _skinChip(HuoyiDesktopSkin option, Color bodyText, bool isXp) {
    final selected = option == currentSkin;
    return InkWell(
      key: ValueKey('huoyi-skin-${option.wireName}'),
      onTap: () => onSkinSelected(option),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: selected
              ? (isXp ? _XpSkin.entryBg : _Win7Skin.accentBlue)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? Colors.transparent
                : bodyText.withValues(alpha: 0.4),
          ),
        ),
        child: Text(
          option.label,
          style: TextStyle(
            color: selected ? Colors.white : bodyText,
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}
