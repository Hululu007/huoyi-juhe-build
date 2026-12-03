import 'dart:io';

import 'package:flutter/services.dart';

import 'transform_pack.dart';

/// 图标切换失败（中文原因上屏，不许静默）。
class TransformIconException implements Exception {
  const TransformIconException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 桌面图标切换接缝：变身连图标一起变（用户定版），走
/// activity-alias 正路——Manifest 里每个包一个别名，恰好一个
/// 启用。原生实现见 TransformIconPlugin（通道 fqapp/transform_icon）。
abstract class TransformIconSwitcher {
  /// 切到指定别名后缀（见登记表 [knownIconAliases]）。
  Future<void> switchTo(String aliasSuffix);

  /// 当前启用的别名后缀（原生回读校验用；测试实现可自记）。
  Future<String> currentAlias();
}

/// 本树 Manifest 里的图标别名登记表：后缀 ↔ 包。
/// 加新包＝Manifest 加一个别名＋这里加一行＋包清单图标段对齐。
const Map<String, String> knownIconAliases = {
  'IconDefaultAlias': builtinPackId,
  'IconHuoyiAlias': 'huoyi',
};

class MethodChannelTransformIconSwitcher implements TransformIconSwitcher {
  MethodChannelTransformIconSwitcher({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('fqapp/transform_icon');

  final MethodChannel _channel;
  String _current = 'IconDefaultAlias';

  @override
  Future<void> switchTo(String aliasSuffix) async {
    if (!knownIconAliases.containsKey(aliasSuffix)) {
      throw TransformIconException('未登记的图标别名：$aliasSuffix');
    }
    if (!Platform.isAndroid) {
      // 桌面端无桌面图标概念：记账即可，不算失败。
      _current = aliasSuffix;
      return;
    }
    try {
      final ok = await _channel.invokeMethod<bool>('setLauncherIcon', {
        'alias': aliasSuffix,
        'knownAliases': knownIconAliases.keys.toList(),
      });
      if (ok != true) {
        throw const TransformIconException('系统拒绝切换桌面图标');
      }
      _current = aliasSuffix;
    } on PlatformException catch (error) {
      // 鸿蒙容器等环境可能拒掉组件状态变更（火蚁侧有同款实证）：
      // 如实报中文原因，由变身链决定回滚还是降级，不许假装切了。
      throw TransformIconException('切换桌面图标失败：${error.message ?? error.code}');
    }
  }

  @override
  Future<String> currentAlias() async => _current;
}
