import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../services/transform/huoyi_pack.dart';
import '../services/transform/transform_manager.dart';
import '../services/transform/transform_pack.dart';

/// 变身包页：列已知包、显示当前变身状态、应用/恢复内置。
///
/// 已落段：切换编排与四段账（S1）、内核动态（Moyi 传输＋账本
/// 选芯，S2）、界面段（桌面首页＋霓虹主题＋XP 开机屏＋包账
/// 底栏，S3）、市场已装分账存储（S4）、包设置项逐项接入
/// （S5：对表①类走当前账双账、②类补齐、③类登记不接；变身
/// 态设置首页多「火蚁设置」分类）、设置页入口（本页即从设置
/// 「变身包」分类与桌面入口到达）。未落段如实记：子生态
/// （S6）。
///
/// 结果上屏口径（2026-12-04 真机四报件三）：变身/恢复的
/// 失败与降级（缺芯、图标没切过去）一律弹中文对话框说清
/// 原因、须手动关，不再只靠一闪而过的 SnackBar——真机
/// 实报「点变身切不过去」时用户连失败原因都没截到。内核
/// 段由编排层先查核心账本：在位自动换芯，不在位降级提示。
class TransformPackPage extends StatelessWidget {
  const TransformPackPage({super.key, required this.manager});

  final TransformManager manager;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('变身包')),
      body: ValueListenableBuilder<TransformState>(
        valueListenable: manager.state,
        builder: (context, state, _) {
          final packs = manager.knownPacks;
          return ListView(
            children: [
              ListTile(
                title: const Text('当前形态'),
                subtitle: Text(
                  state.isTransformed
                      ? '${manager.packById(state.activePackId).name}（已变身）'
                      : '内置原样（鸿蒙影视）',
                ),
              ),
              const Divider(),
              for (final pack in packs)
                _PackTile(
                  pack: pack,
                  active: state.activePackId == pack.id,
                  onApply: pack.isBuiltin
                      ? null
                      : () => _apply(context, pack),
                ),
              if (state.isTransformed)
                ListTile(
                  leading: const Icon(Icons.restore),
                  title: const Text('恢复内置'),
                  subtitle: const Text('脸、芯、市场、设置、图标一起变回原样'),
                  onTap: () => _restore(context),
                ),
            ],
          );
        },
      ),
    );
  }

  /// 失败原因的人话版：已知异常自带中文消息就取消息本体，
  /// 文件异常翻成中文，其余取第一行——不许把英文异常原文
  /// 整段端上屏，也不许只报「失败」不给原因。
  static String _reasonText(Object error) {
    if (error is FormatException) return error.message;
    if (error is FileSystemException) {
      final where = error.path == null ? '' : '（${error.path}）';
      return '文件读写失败$where：${error.osError?.message ?? '系统没让读写这个文件'}';
    }
    return error.toString().split('\n').first;
  }

  /// 结果/失败对话框：须手动点「知道了」关，原因不会一闪
  /// 而过（件三上屏口径）。
  Future<void> _showOutcome(
    BuildContext context, {
    required String title,
    required List<String> lines,
  }) {
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < lines.length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                Text(lines[i]),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  Future<void> _apply(BuildContext context, TransformPackManifest pack) async {
    try {
      final result = await manager.applyPack(pack);
      if (!context.mounted) return;
      final headline = result.kernelPendingRestart
          ? '已变身为${pack.name}，内核将在下次启动生效。'
          : '已变身为${pack.name}。';
      if (result.notices.isEmpty) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(headline)));
        return;
      }
      // 有降级段（缺芯/图标）：连同主结果一起进对话框上屏。
      await _showOutcome(
        context,
        title: '变身结果',
        lines: [headline, ...result.notices],
      );
    } catch (error) {
      if (!context.mounted) return;
      await _showOutcome(
        context,
        title: '变身失败',
        lines: [_reasonText(error), '没有切换任何部分，还是原来的样子。'],
      );
    }
  }

  Future<void> _restore(BuildContext context) async {
    try {
      final result = await manager.restoreBuiltin();
      if (!context.mounted) return;
      if (result.notices.isEmpty) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('已恢复内置')));
        return;
      }
      await _showOutcome(
        context,
        title: '恢复结果',
        lines: ['已恢复内置。', ...result.notices],
      );
    } catch (error) {
      if (!context.mounted) return;
      await _showOutcome(
        context,
        title: '恢复失败',
        lines: [_reasonText(error)],
      );
    }
  }
}

class _PackTile extends StatelessWidget {
  const _PackTile({required this.pack, required this.active, this.onApply});

  final TransformPackManifest pack;
  final bool active;
  final VoidCallback? onApply;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(active ? Icons.check_circle : Icons.circle_outlined),
      title: Text(pack.name),
      subtitle: Text(
        '版本 ${pack.version} · 内核 ${pack.kernel.libraryFileName}'
        '${pack.subEcosystems.isEmpty ? '' : ' · 子生态 ${pack.subEcosystems.length} 项'}',
      ),
      trailing: active
          ? const Text('生效中')
          : (onApply == null ? const Text('内置') : TextButton(onPressed: onApply, child: const Text('变身'))),
    );
  }
}

/// 已知包登记表（页面与管理器共用同一份）。
List<TransformPackManifest> get knownTransformPacks => [
  builtinPackManifest,
  huoyiPackManifest,
];
