import 'package:flutter/material.dart';

/// XP 开机屏最短显示时长：初始化再快也至少亮这么久，免得一闪
/// 而过看不出变身态（形态照火蚁 xp_boot_screen 的口径，自写）。
const Duration xpBootMinDisplay = Duration(milliseconds: 700);

/// XP 开机屏最长显示时长：到点无论初始化完没完都撤屏交回壳层
/// 既有启动流（加载/降级横幅照旧），开机屏只是视觉皮，绝不许
/// 它拖慢或堵住冷启（S3 定版：超时即跳过进首页流）。
const Duration xpBootMaxDisplay = Duration(seconds: 5);

/// 开机屏门控判定（纯函数，壳层与测试共用）：只在变身包生效时
/// 才有 XP 开机屏；显示到「初始化门全过且最短时长已满」或
/// 「最长时长到点」为止，两者先到为准。[armed] 是冷启武装位：
/// 只有启动阶段（壳层初始化时已变身、或读账在启动门未过时
/// 迟到完成）才武装计时器，运行中从变身页点变身不弹开机屏；
/// 未武装时恒不显示，杜绝无计时器兜底把用户卡在黑屏上。
bool shouldShowXpBoot({
  required bool packActive,
  required bool armed,
  required bool gatesPending,
  required bool minDisplayElapsed,
  required bool maxDisplayElapsed,
}) {
  if (!packActive || !armed) return false;
  if (maxDisplayElapsed) return false;
  return gatesPending || !minDisplayElapsed;
}

/// XP 开机屏（S3 界面段）：只在变身包激活时作为启动视觉出现，
/// 恢复内置即消失。黑底＋居中文字标识（应用名＋蓝色 XP 字样，
/// 纯文字排版、不用任何品牌标志图）＋下方经典分段加载条
/// （描边轨道＋3 段蓝色块来回滚动）。出错分支不转加载条，只
/// 显示错误文案＋重试钮，绝不把用户困在黑屏上。
class XpBootScreen extends StatefulWidget {
  const XpBootScreen({super.key, required this.appName, this.error, this.onRetry});

  /// 显示名（变身包的核心名称，如「火蚁」）。
  final String appName;

  /// 初始化错误文案；非空时显示出错分支（不转加载条）。
  final String? error;
  final VoidCallback? onRetry;

  @override
  State<XpBootScreen> createState() => _XpBootScreenState();
}

class _XpBootScreenState extends State<XpBootScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    duration: const Duration(milliseconds: 1400),
    vsync: this,
  );

  @override
  void initState() {
    super.initState();
    if (widget.error == null) _controller.repeat();
  }

  @override
  void didUpdateWidget(XpBootScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.error == null && !_controller.isAnimating) {
      _controller.repeat();
    } else if (widget.error != null && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final error = widget.error;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.appName,
                key: const ValueKey('xp-boot-app-name'),
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 40,
                  fontWeight: FontWeight.w300,
                  letterSpacing: 2,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'XP',
                key: ValueKey('xp-boot-xp-mark'),
                style: TextStyle(
                  color: Color(0xFF3A93FF),
                  fontSize: 40,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 6,
                ),
              ),
              const SizedBox(height: 48),
              if (error == null) ...[
                _XpLoadBar(animation: _controller),
                const SizedBox(height: 24),
                const Text(
                  '正在启动…',
                  style: TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ] else ...[
                Text(
                  error,
                  key: const ValueKey('xp-boot-error'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                ),
                const SizedBox(height: 24),
                FilledButton(
                  onPressed: widget.onRetry,
                  child: const Text('重新打开'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 分段加载条：描边轨道＋3 段蓝色渐变块自左向右滚动、循环往复。
class _XpLoadBar extends StatelessWidget {
  const _XpLoadBar({required this.animation});

  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('xp-boot-load-bar'),
      width: 180,
      height: 16,
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFF8A8A8A), width: 1),
        borderRadius: BorderRadius.circular(3),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(2),
        child: AnimatedBuilder(
          animation: animation,
          builder: (context, _) {
            return LayoutBuilder(
              builder: (context, constraints) {
                final track = constraints.maxWidth;
                const segCount = 3;
                final segWidth = track / 7;
                const gap = 4.0;
                final groupWidth = segCount * segWidth + (segCount - 1) * gap;
                final travel = track + groupWidth;
                final x = animation.value * travel - groupWidth;
                return Stack(
                  children: [
                    for (var i = 0; i < segCount; i++)
                      Positioned(
                        left: x + i * (segWidth + gap),
                        top: 2,
                        bottom: 2,
                        width: segWidth,
                        child: Container(
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Color(0xFF7DB3E8), Color(0xFF245EDC)],
                            ),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}
