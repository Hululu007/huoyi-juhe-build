import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/transform/huoyi_pack.dart';
import 'package:fqapp/services/transform/transform_pack.dart';

void main() {
  group('变身包清单格式', () {
    test('内置包与火蚁包清单自洽（validate 空）', () {
      expect(builtinPackManifest.validate(), isEmpty);
      expect(huoyiPackManifest.validate(), isEmpty);
    });

    test('火蚁包核心名称与构成齐全', () {
      // 市场条目显示名只能取清单 name（用户令：市场要有核心名称）。
      expect(huoyiPackManifest.name, '火蚁');
      expect(huoyiPackManifest.kernel.protocol, TransformKernelProtocol.moyiFfi);
      expect(huoyiPackManifest.kernel.libraryFileName, 'libmoyi_core.so');
      expect(
        huoyiPackManifest.kernel.requiredSymbols,
        containsAll(['MoyiRequest', 'MoyiFree']),
      );
      expect(huoyiPackManifest.icon.aliasSuffix, 'IconHuoyiAlias');
      expect(huoyiPackManifest.settings.namespace, 'huoyi');
      // 完整性口径：海阔小程序子生态必须在位。
      expect(huoyiPackManifest.subEcosystems, contains('haikuo_miniapp'));
    });

    test('JSON 往返不丢字段', () {
      final round = TransformPackManifest.decode(huoyiPackManifest.encode());
      expect(round.id, huoyiPackManifest.id);
      expect(round.name, huoyiPackManifest.name);
      expect(round.kernel.protocol, TransformKernelProtocol.moyiFfi);
      // S2 实证改正：芯侧握手动作真名是 coreInfo（Go dispatch 与
      // 火蚁宿主 coreInfo() 双证），并无 app_build 这个动作。
      expect(round.kernel.handshakeAction, 'coreInfo');
      expect(round.subEcosystems, huoyiPackManifest.subEcosystems);
      expect(round.validate(), isEmpty);
    });

    test('缺核心名称的清单被校验拦下', () {
      final bad = TransformPackManifest(
        id: 'bad',
        name: '',
        version: '1',
        kernel: huoyiPackManifest.kernel,
        ui: huoyiPackManifest.ui,
        market: huoyiPackManifest.market,
        settings: huoyiPackManifest.settings,
        icon: huoyiPackManifest.icon,
      );
      expect(bad.validate(), contains('核心名称不能为空'));
    });

    test('FRB 包缺指纹被校验拦下', () {
      final bad = TransformPackManifest(
        id: 'bad2',
        name: 'x',
        version: '1',
        kernel: const TransformKernelSpec(
          protocol: TransformKernelProtocol.frb,
          libraryFileName: 'libx.so',
        ),
        ui: huoyiPackManifest.ui,
        market: huoyiPackManifest.market,
        settings: huoyiPackManifest.settings,
        icon: huoyiPackManifest.icon,
      );
      expect(bad.validate(), contains('FRB 内核必须带内容指纹'));
    });
  });
}
