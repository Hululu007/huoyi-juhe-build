import 'dart:async';

import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:material_ui/material_ui.dart';

import '../cloud_drive/pan_scrape_settings.dart';
import '../cloud_drive/pan_scrape_settings_page.dart';
import '../services/drama_cache_preferences.dart';
import '../services/hls_ad_filter.dart';
import '../services/live_settings.dart';
import '../services/net_resilience.dart';
import '../services/player_menu_preferences.dart';
import '../services/player_panel_preferences.dart';
import '../services/player_preferences.dart';
import '../services/site_health.dart';
import '../services/transform/settings_account.dart';
import '../services/transform/transform_runtime.dart';
import '../widgets/player/playlet_danmaku_layer.dart';
import '../widgets/player/playlet_danmaku_settings.dart';
import '../widgets/series_detail/moyi_detail_theme.dart';
import '../widgets/settings/settings_widgets.dart';
import '../widgets/xp/xp_dialog_shell.dart';

/// 火蚁设置页（S5 设置段）：只在变身包生效时从设置首页进入。
///
/// 页里每一行都是对表①/②类的落点，控件直接绑各偏好类——那些
/// 类的持久化已统一走设置当前账，所以本页读写的就是火蚁账，
/// 恢复内置后本页消失、内置账原样。页头一行标明当前账，属
/// 随变身态呈现，不另设说明页。
class HuoyiSettingsPage extends StatefulWidget {
  const HuoyiSettingsPage({super.key});

  @override
  State<HuoyiSettingsPage> createState() => _HuoyiSettingsPageState();
}

class _HuoyiSettingsPageState extends State<HuoyiSettingsPage> {
  bool _fillScreen = true;
  bool _danmakuEnabled = DanmakuPreference.defaultEnabled;
  DanmakuSettings _danmaku = const DanmakuSettings();
  double _playbackRate = 1;
  VideoDecoderPreference _decoder = VideoDecoderPreference.automatic;

  @override
  void initState() {
    super.initState();
    unawaited(_loadLocalState());
    unawaited(PlayerMenuPreferences.loadAll());
    unawaited(NetResiliencePreferences.instance.load());
    unawaited(LiveSettingsStore.instance.load());
    unawaited(DramaCachePreferences.instance.load());
    unawaited(SiteHealthPrefs.instance.load());
  }

  Future<void> _loadLocalState() async {
    final fill = await PlayerPanelPreferences.loadFillScreen();
    final danmakuEnabled = await DanmakuPreference.load();
    final danmaku = await DanmakuSettings.load();
    final rate = await PlayerPreferences.loadPlaybackRate();
    if (!mounted) return;
    setState(() {
      _fillScreen = fill;
      _danmakuEnabled = danmakuEnabled;
      _danmaku = danmaku;
      _playbackRate = rate;
      _decoder = DecoderPreferenceCache.current;
    });
  }

  @override
  Widget build(BuildContext context) {
    final pack = TransformRuntime.instance.activePack;
    return SettingsScaffold(
      title: '火蚁设置',
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        children: [
          SettingsGroupCard(
            children: [
              SettingsRow(
                icon: LucideIcons.book_copy,
                iconTile: true,
                title: '当前设置账：${pack.name}',
                subtitle: '与内置设置分开保存，恢复内置后各读各的',
              ),
            ],
          ),
          const SettingsSectionHeader(title: '播放'),
          SettingsGroupCard(children: _playbackRows()),
          const SettingsSectionHeader(title: '弹幕'),
          SettingsGroupCard(children: _danmakuRows()),
          const SettingsSectionHeader(title: '字幕与屏显'),
          SettingsGroupCard(children: _subtitleAndOsdRows()),
          const SettingsSectionHeader(title: '直播'),
          SettingsGroupCard(children: _liveRows()),
          const SettingsSectionHeader(title: '网络'),
          SettingsGroupCard(children: _networkRows()),
          const SettingsSectionHeader(title: '站点健康'),
          SettingsGroupCard(children: _siteHealthRows()),
          const SettingsSectionHeader(title: '下载'),
          SettingsGroupCard(children: _downloadRows()),
          const SettingsSectionHeader(title: '刮削与 TMDB'),
          SettingsGroupCard(children: _scrapeRows()),
        ],
      ),
    );
  }

  // ── 通用行 ──────────────────────────────────────────────────────

  SettingsRow _switchRow({
    required IconData icon,
    required String title,
    String? subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) => SettingsRow(
    icon: icon,
    iconTile: true,
    title: title,
    subtitle: subtitle,
    trailing: SettingsSwitch(
      value: value,
      semanticLabel: title,
      onChanged: onChanged,
    ),
    onTap: () => onChanged(!value),
  );

  SettingsRow _pickerRow<T>({
    required IconData icon,
    required String title,
    String? subtitle,
    required String currentLabel,
    required List<(T, String)> options,
    required T current,
    required ValueChanged<T> onPicked,
  }) => SettingsRow(
    icon: icon,
    iconTile: true,
    title: title,
    subtitle: subtitle,
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          currentLabel,
          style: const TextStyle(fontSize: 13, color: moyiMutedOnDark),
        ),
        const SizedBox(width: 4),
        const Icon(LucideIcons.chevron_right, size: 18, color: moyiMutedOnDark),
      ],
    ),
    onTap: () async {
      final picked = await _pickValue<T>(
        title: title,
        options: options,
        current: current,
      );
      if (picked != null) onPicked(picked);
    },
  );

  Future<T?> _pickValue<T>({
    required String title,
    required List<(T, String)> options,
    required T current,
  }) => showDialog<T>(
    context: context,
    builder: (c) => XpSimpleDialog(
      backgroundColor: moyiSheetFill,
      title: Text(title),
      children: [
        RadioGroup<T>(
          groupValue: current,
          onChanged: (v) {
            if (v != null) Navigator.pop(c, v);
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (value, label) in options)
                RadioListTile<T>(
                  value: value,
                  title: Text(
                    label,
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );

  // ── 播放 ────────────────────────────────────────────────────────

  List<Widget> _playbackRows() => [
    _pickerRow<double>(
      icon: LucideIcons.gauge,
      title: '播放速度',
      currentLabel: '${_playbackRate}x',
      options: [
        for (final rate in PlayerPreferences.playbackRates) (rate, '${rate}x'),
      ],
      current: _playbackRate,
      onPicked: (rate) async {
        await PlayerPreferences.savePlaybackRate(rate);
        if (mounted) setState(() => _playbackRate = rate);
      },
    ),
    ValueListenableBuilder<PlayOrderMode>(
      valueListenable: PlayerMenuPreferences.playOrder,
      builder: (context, order, _) => _switchRow(
        icon: LucideIcons.list_video,
        title: '自动连播',
        subtitle: '播完自动进下一集',
        value: order == PlayOrderMode.autoNext,
        onChanged: (v) => unawaited(
          PlayerMenuPreferences.setPlayOrder(
            v ? PlayOrderMode.autoNext : PlayOrderMode.stopAtEnd,
          ),
        ),
      ),
    ),
    ValueListenableBuilder<bool>(
      valueListenable: AdBlockPreference.enabledListenable,
      builder: (context, enabled, _) => _switchRow(
        icon: LucideIcons.shield_off,
        title: '广告过滤',
        subtitle: '过滤 HLS 流里的广告分片',
        value: enabled,
        onChanged: (v) => unawaited(AdBlockPreference.setEnabled(v)),
      ),
    ),
    ValueListenableBuilder<double>(
      valueListenable: PlayerMenuPreferences.boostRate,
      builder: (context, rate, _) => _pickerRow<double>(
        icon: LucideIcons.fast_forward,
        title: '长按倍速',
        currentLabel: '${rate}x',
        options: [
          for (final r in PlayerMenuPreferences.boostRates) (r, '${r}x'),
        ],
        current: rate,
        onPicked: (v) =>
            unawaited(PlayerMenuPreferences.setBoostRate(v)),
      ),
    ),
    ValueListenableBuilder<bool>(
      valueListenable: PlayerPreferences.pipAutoEnter,
      builder: (context, enabled, _) => _switchRow(
        icon: LucideIcons.picture_in_picture_2,
        title: '自动画中画',
        subtitle: '按 Home 时自动进入系统画中画',
        value: enabled,
        onChanged: (v) => unawaited(PlayerPreferences.setPipAutoEnter(v)),
      ),
    ),
    _switchRow(
      icon: LucideIcons.expand,
      title: '画面铺满',
      subtitle: '等比放大铺满画面（关＝完整显示）',
      value: _fillScreen,
      onChanged: (v) async {
        setState(() => _fillScreen = v);
        await PlayerPanelPreferences.saveFillScreen(v);
      },
    ),
    _pickerRow<VideoDecoderPreference>(
      icon: LucideIcons.cpu,
      title: '解码模式',
      subtitle: '直播与点播共用',
      currentLabel: _decoder.label,
      options: [
        for (final mode in VideoDecoderPreference.values) (mode, mode.label),
      ],
      current: _decoder,
      onPicked: (mode) async {
        await DecoderPreferenceCache.set(mode);
        if (mounted) setState(() => _decoder = mode);
      },
    ),
    ValueListenableBuilder<PlayerRenderMode>(
      valueListenable: PlayerPreferences.renderMode,
      builder: (context, mode, _) => _pickerRow<PlayerRenderMode>(
        icon: LucideIcons.monitor,
        title: 'EXO 渲染方式',
        currentLabel: mode.label,
        options: [
          for (final m in PlayerRenderMode.values) (m, m.label),
        ],
        current: mode,
        onPicked: (v) => unawaited(PlayerPreferences.setRenderMode(v)),
      ),
    ),
    ValueListenableBuilder<bool>(
      valueListenable: PackPlaybackSettings.preloadEnabled,
      builder: (context, enabled, _) => _switchRow(
        icon: LucideIcons.download,
        title: '预加载',
        subtitle: '提前取下一集的播放地址',
        value: enabled,
        onChanged: (v) =>
            unawaited(PackPlaybackSettings.setPreloadEnabled(v)),
      ),
    ),
  ];

  // ── 弹幕 ────────────────────────────────────────────────────────

  List<Widget> _danmakuRows() => [
    _switchRow(
      icon: LucideIcons.captions,
      title: '弹幕开关',
      value: _danmakuEnabled,
      onChanged: (v) async {
        setState(() => _danmakuEnabled = v);
        await DanmakuPreference.save(v);
      },
    ),
    _switchRow(
      icon: LucideIcons.layers,
      title: '海量弹幕',
      subtitle: '竖屏轨道上限由 4 行抬到 8 行',
      value: _danmaku.massive,
      onChanged: (v) => _updateDanmaku(_danmaku.copyWith(massive: v)),
    ),
    _switchRow(
      icon: LucideIcons.palette,
      title: '随机彩色',
      subtitle: '每条弹幕按条目取色',
      value: _danmaku.randomColor,
      onChanged: (v) => _updateDanmaku(_danmaku.copyWith(randomColor: v)),
    ),
  ];

  Future<void> _updateDanmaku(DanmakuSettings next) async {
    setState(() => _danmaku = next);
    await DanmakuSettings.save(next);
  }

  // ── 字幕与屏显 ──────────────────────────────────────────────────

  List<Widget> _subtitleAndOsdRows() => [
    ValueListenableBuilder<SubtitleStyleSettings>(
      valueListenable: PlayerMenuPreferences.subtitleStyle,
      builder: (context, style, _) => _pickerRow<double>(
        icon: LucideIcons.case_upper,
        title: '字幕字号',
        currentLabel: '${style.fontScale}x',
        options: const [
          (0.5, '0.5x'),
          (0.75, '0.75x'),
          (1.0, '1x'),
          (1.25, '1.25x'),
          (1.5, '1.5x'),
          (1.75, '1.75x'),
          (2.0, '2x'),
        ],
        current: style.fontScale,
        onPicked: (v) => unawaited(
          PlayerMenuPreferences.setSubtitleStyle(
            style.copyWith(fontScale: v),
          ),
        ),
      ),
    ),
    ValueListenableBuilder<SubtitleStyleSettings>(
      valueListenable: PlayerMenuPreferences.subtitleStyle,
      builder: (context, style, _) => _pickerRow<int>(
        icon: LucideIcons.paint_bucket,
        title: '字幕颜色',
        currentLabel: SubtitleStyleSettings.colorLabels[style.colorIndex],
        options: [
          for (var i = 0; i < SubtitleStyleSettings.colorLabels.length; i++)
            (i, SubtitleStyleSettings.colorLabels[i]),
        ],
        current: style.colorIndex,
        onPicked: (v) => unawaited(
          PlayerMenuPreferences.setSubtitleStyle(
            style.copyWith(colorIndex: v),
          ),
        ),
      ),
    ),
    ValueListenableBuilder<SubtitleStyleSettings>(
      valueListenable: PlayerMenuPreferences.subtitleStyle,
      builder: (context, style, _) => _switchRow(
        icon: LucideIcons.arrow_up_to_line,
        title: '字幕显示在上方',
        value: style.positionTop,
        onChanged: (v) => unawaited(
          PlayerMenuPreferences.setSubtitleStyle(
            style.copyWith(positionTop: v),
          ),
        ),
      ),
    ),
    ValueListenableBuilder<SubtitleStyleSettings>(
      valueListenable: PlayerMenuPreferences.subtitleStyle,
      builder: (context, style, _) => _switchRow(
        icon: LucideIcons.pen_line,
        title: '字幕描边',
        value: style.stroke,
        onChanged: (v) => unawaited(
          PlayerMenuPreferences.setSubtitleStyle(style.copyWith(stroke: v)),
        ),
      ),
    ),
    ValueListenableBuilder<PlayerOsdSettings>(
      valueListenable: PlayerMenuPreferences.osd,
      builder: (context, osd, _) => _switchRow(
        icon: LucideIcons.clock,
        title: '屏显·时间',
        value: osd.showTime,
        onChanged: (v) => unawaited(
          PlayerMenuPreferences.setOsd(osd.copyWith(showTime: v)),
        ),
      ),
    ),
    ValueListenableBuilder<PlayerOsdSettings>(
      valueListenable: PlayerMenuPreferences.osd,
      builder: (context, osd, _) => _switchRow(
        icon: LucideIcons.gauge,
        title: '屏显·网速',
        value: osd.showSpeed,
        onChanged: (v) => unawaited(
          PlayerMenuPreferences.setOsd(osd.copyWith(showSpeed: v)),
        ),
      ),
    ),
    ValueListenableBuilder<PlayerOsdSettings>(
      valueListenable: PlayerMenuPreferences.osd,
      builder: (context, osd, _) => _switchRow(
        icon: LucideIcons.monitor_play,
        title: '屏显·分辨率',
        value: osd.showResolution,
        onChanged: (v) => unawaited(
          PlayerMenuPreferences.setOsd(osd.copyWith(showResolution: v)),
        ),
      ),
    ),
    ValueListenableBuilder<PlayerOsdSettings>(
      valueListenable: PlayerMenuPreferences.osd,
      builder: (context, osd, _) => _switchRow(
        icon: LucideIcons.type,
        title: '屏显·标题',
        value: osd.showTitle,
        onChanged: (v) => unawaited(
          PlayerMenuPreferences.setOsd(osd.copyWith(showTitle: v)),
        ),
      ),
    ),
    ValueListenableBuilder<PlayerOsdSettings>(
      valueListenable: PlayerMenuPreferences.osd,
      builder: (context, osd, _) => _pickerRow<int>(
        icon: LucideIcons.case_lower,
        title: '屏显字号',
        currentLabel: '${osd.fontSize}',
        options: [for (var i = 8; i <= 20; i++) (i, '$i')],
        current: osd.fontSize,
        onPicked: (v) => unawaited(
          PlayerMenuPreferences.setOsd(osd.copyWith(fontSize: v)),
        ),
      ),
    ),
    ValueListenableBuilder<PersistentProgressMode>(
      valueListenable: PlayerMenuPreferences.progressMode,
      builder: (context, mode, _) => _pickerRow<PersistentProgressMode>(
        icon: LucideIcons.sliders_horizontal,
        title: '底部常驻进度',
        currentLabel: mode.label,
        options: [
          for (final m in PersistentProgressMode.values) (m, m.label),
        ],
        current: mode,
        onPicked: (v) =>
            unawaited(PlayerMenuPreferences.setProgressMode(v)),
      ),
    ),
  ];

  // ── 直播 ────────────────────────────────────────────────────────

  List<Widget> _liveRows() => [
    ListenableBuilder(
      listenable: LiveSettingsStore.instance,
      builder: (context, _) {
        final store = LiveSettingsStore.instance;
        return _pickerRow<int>(
          icon: LucideIcons.moon,
          title: '睡眠定时默认时长',
          subtitle: '进直播时自动起算',
          currentLabel: store.sleepDefaultLabel,
          options: [
            for (final m in LiveSettingsStore.sleepOptions)
              (m, m == 0 ? '关闭' : '$m 分钟'),
          ],
          current: store.sleepDefaultMinutes,
          onPicked: (v) => unawaited(store.setSleepDefaultMinutes(v)),
        );
      },
    ),
  ];

  // ── 网络 ────────────────────────────────────────────────────────

  List<Widget> _networkRows() => [
    ValueListenableBuilder<bool>(
      valueListenable: NetResiliencePreferences.instance.githubMirrorEnabled,
      builder: (context, enabled, _) => _switchRow(
        icon: LucideIcons.git_branch,
        title: 'GitHub 镜像回退',
        subtitle: 'GitHub 文件拉不到时改走 jsDelivr 镜像',
        value: enabled,
        onChanged: (v) => unawaited(
          NetResiliencePreferences.instance.setGithubMirrorEnabled(v),
        ),
      ),
    ),
    ValueListenableBuilder<bool>(
      valueListenable: NetResiliencePreferences.instance.dohEnabled,
      builder: (context, enabled, _) => _switchRow(
        icon: LucideIcons.lock,
        title: '加密 DNS（DoH）',
        subtitle: '系统解析失败或被污染时走加密解析兜底',
        value: enabled,
        onChanged: (v) =>
            unawaited(NetResiliencePreferences.instance.setDohEnabled(v)),
      ),
    ),
  ];

  // ── 站点健康 ────────────────────────────────────────────────────

  List<Widget> _siteHealthRows() => [
    ValueListenableBuilder<bool>(
      valueListenable: SiteHealthPrefs.instance.enabled,
      builder: (context, enabled, _) => _switchRow(
        icon: LucideIcons.activity,
        title: '站点健康排序',
        subtitle: '按搜索 / 详情 / 播放成功率优先调度健康站',
        value: enabled,
        onChanged: (v) =>
            unawaited(SiteHealthPrefs.instance.setEnabled(v)),
      ),
    ),
    ValueListenableBuilder<bool>(
      valueListenable: SiteHealthPrefs.instance.pickerSort,
      builder: (context, enabled, _) => _switchRow(
        icon: LucideIcons.arrow_down_wide_narrow,
        title: '选站弹窗按健康排序',
        value: enabled,
        onChanged: (v) =>
            unawaited(SiteHealthPrefs.instance.setPickerSort(v)),
      ),
    ),
  ];

  // ── 下载 ────────────────────────────────────────────────────────

  List<Widget> _downloadRows() => [
    ValueListenableBuilder<int>(
      valueListenable: DramaCachePreferences.instance.downloadHeight,
      builder: (context, height, _) => _pickerRow<int>(
        icon: LucideIcons.film,
        title: '下载画质上限',
        currentLabel: height == 0 ? '最高' : '${height}P',
        options: const [
          (0, '最高'),
          (1080, '1080P'),
          (720, '720P'),
          (480, '480P'),
        ],
        current: height,
        onPicked: (v) =>
            unawaited(DramaCachePreferences.instance.setDownloadHeight(v)),
      ),
    ),
  ];

  // ── 刮削与 TMDB ─────────────────────────────────────────────────

  List<Widget> _scrapeRows() => [
    SettingsRow(
      icon: LucideIcons.database,
      iconTile: true,
      title: '刮削设置与 TMDB Key',
      subtitle: '刮削开关、归档、站点链与 TMDB 配置（走当前账）',
      trailing: const Icon(
        LucideIcons.chevron_right,
        size: 18,
        color: moyiMutedOnDark,
      ),
      onTap: () async {
        final initial = await PanScrapeSettingsStore().load();
        if (!mounted) return;
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => PanScrapeSettingsPage(initial: initial),
          ),
        );
      },
    ),
  ];
}
