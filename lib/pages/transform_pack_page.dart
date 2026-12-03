import 'package:material_ui/material_ui.dart';

import '../services/transform/huoyi_pack.dart';
import '../services/transform/transform_manager.dart';
import '../services/transform/transform_pack.dart';

/// 变身包页（骨架）：列已知包、显示当前变身状态、应用/恢复内置。
///
/// 本批只落切换机制的门面：内核段要芯文件（市场下载/本地导入，
/// 后续段接）、界面全套复刻按对差清单分段——页面如实标注每包的
/// 构成与未落段，不许把骨架写成已全变。设置页入口接线在叠栈时
/// 补一笔（settings_page.dart 现由导入核心批 B 占用，避让）。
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

  Future<void> _apply(BuildContext context, TransformPackManifest pack) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      // 骨架阶段：无芯文件先行（内核段待市场/导入段把芯送到暂存），
      // 界面/市场/设置/图标四段的切换机制在此验通。
      final result = await manager.applyPack(pack);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            result.kernelPendingRestart
                ? '已变身为${pack.name}，内核将在下次启动生效'
                : '已变身为${pack.name}（内核段待送芯后生效）',
          ),
        ),
      );
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text('变身失败：$error')));
    }
  }

  Future<void> _restore(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await manager.restoreBuiltin();
      messenger.showSnackBar(const SnackBar(content: Text('已恢复内置')));
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text('恢复失败：$error')));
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
