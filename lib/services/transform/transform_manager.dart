import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'core_gateway.dart';
import 'transform_icon_switcher.dart';
import 'transform_market_binding.dart';
import 'transform_pack.dart';
import 'transform_settings_store.dart';

/// 变身账本（包级状态，与核心账本分工：核心选芯账归导入核心批 B，
/// 本账只记「哪个变身包生效、它的内核暂存到哪、四段切到哪」）。
class TransformState {
  const TransformState({
    this.activePackId = builtinPackId,
    this.stagedKernel,
    this.iconAlias = 'IconDefaultAlias',
    this.appliedAtIso = '',
  });

  final String activePackId;

  /// 已暂存待核心账本生效的内核；null＝用内置芯。
  final StagedKernel? stagedKernel;

  final String iconAlias;
  final String appliedAtIso;

  bool get isTransformed => activePackId != builtinPackId;

  Map<String, dynamic> toJson() => {
    'activePackId': activePackId,
    if (stagedKernel != null) 'stagedKernel': stagedKernel!.toJson(),
    'iconAlias': iconAlias,
    'appliedAtIso': appliedAtIso,
  };

  factory TransformState.fromJson(Map<String, dynamic> json) =>
      TransformState(
        activePackId: json['activePackId'] as String? ?? builtinPackId,
        stagedKernel: json['stagedKernel'] is Map
            ? StagedKernel.fromJson(
                (json['stagedKernel'] as Map).cast<String, dynamic>(),
              )
            : null,
        iconAlias: json['iconAlias'] as String? ?? 'IconDefaultAlias',
        appliedAtIso: json['appliedAtIso'] as String? ?? '',
      );
}

/// 变身结果：哪些段已切、内核是否待重启生效、有没有降级
/// 段与给用户看的中文提示。
class TransformApplyResult {
  const TransformApplyResult({
    required this.pack,
    required this.kernelPendingRestart,
    this.stagedKernel,
    this.iconSwitched = true,
    this.notices = const [],
  });

  final TransformPackManifest pack;

  /// 内核段已暂存、要下个进程由核心账本选芯后才真正顶班
  /// （与导入核心同口径：不许运行时热换）。
  final bool kernelPendingRestart;

  final StagedKernel? stagedKernel;

  /// 桌面图标这一段有没有真切过去。图标切换走系统组件开关，
  /// 个别容器（鸿蒙容器等）会拒绝组件状态变更——2026-12-04
  /// 真机四报件三定版：图标失败**降级不回滚**（其余段照常
  /// 完成、账本如实记原别名），false 时 [notices] 里有原因。
  final bool iconSwitched;

  /// 要上屏给用户看的中文提示（缺芯、图标降级等），页面
  /// 必须原样展示，不许吞掉。
  final List<String> notices;
}

/// 恢复内置的结果：恢复本身完成了，[notices] 是降级提示
/// （图标没切回去等），同样必须上屏。
class TransformRestoreResult {
  const TransformRestoreResult({this.notices = const []});

  final List<String> notices;
}

/// 变身编排：应用一个变身包＝六段同切，失败整单回滚到
/// 变身前状态，不许变一半。恢复内置走同一条路反向执行。
///
/// 顺序（先验芯、后切面、账本最后落字）：
/// 1. 清单格式校验；2. 内核对拍＋暂存（网关）；3. 设置切账；
/// 4. 市场绑定；5. 图标切换；6. 写变身账本。
/// 第 2–4 步任一失败：设置/市场切回变身前、清内核暂存、
/// 账本不动，抛中文原因。
///
/// 例外（2026-12-04 真机四报件三定版，覆盖原「任一段失败
/// 整单回滚」口径中的图标段）：第 5 步图标切换失败**降级
/// 不回滚**——图标是唯一走系统组件开关、会被容器拒绝的
/// 一段，为它把整单掀翻等于用户永远变不了身（真机实报
/// 「点了切不过去」正是此形态）。降级时其余段照常完成，
/// 账本如实记变身前的图标别名（不许假装切了），原因进
/// 结果的 notices 上屏。内核段同理分开看：芯不在本机时
/// 不算失败——其余段先切、内核保持内置芯、缺芯原因上屏；
/// 芯在位但对拍/暂存失败才是真失败、整单回滚。
class TransformManager {
  TransformManager({
    required this._coreGateway,
    required this._settingsStore,
    required this._marketBinding,
    required this._iconSwitcher,
    Future<Directory> Function()? supportDirectory,
    List<TransformPackManifest>? knownPacks,
    Future<void> Function()? onSettingsAccountChanged,
  }) : _supportDirectory = supportDirectory ?? getApplicationSupportDirectory,
       knownPacks = knownPacks ?? [builtinPackManifest],
       // S5：设置切账后的通知口（当前账层据此换后端＋让消费方重读）；
       // 接缝参数名是公开口径，私有字段名有意不同。
       _onSettingsAccountChanged = // ignore: prefer_initializing_formals
           onSettingsAccountChanged;

  final TransformCoreGateway _coreGateway;
  final TransformSettingsStore _settingsStore;
  final TransformMarketBinding _marketBinding;
  final TransformIconSwitcher _iconSwitcher;
  final Future<Directory> Function() _supportDirectory;
  final Future<void> Function()? _onSettingsAccountChanged;

  /// 设置账已切到目标包后通知当前账层（S5）。通知失败不许掀翻
  /// 已完成的变身/恢复：账本与设置账都已落字，当前账层下次同步
  /// （重启读账）会自对齐。
  Future<void> _notifySettingsAccountChanged() async {
    final callback = _onSettingsAccountChanged;
    if (callback == null) return;
    try {
      await callback();
    } catch (_) {
      // 见上：不让当前账层的重读失败回滚变身本身。
    }
  }

  /// 已知包登记（内置＋火蚁＋后续市场来的包都进这张表）。
  final List<TransformPackManifest> knownPacks;

  final ValueNotifier<TransformState> state = ValueNotifier(
    const TransformState(),
  );

  TransformState get currentState => state.value;

  TransformPackManifest packById(String id) => knownPacks.firstWhere(
    (pack) => pack.id == id,
    orElse: () => throw StateError('未登记的变身包：$id'),
  );

  Future<File> _stateFile() async {
    final support = await _supportDirectory();
    final dir = Directory('${support.path}/transform');
    await dir.create(recursive: true);
    return File('${dir.path}/transform_state.json');
  }

  /// 启动时读账：把四段恢复到账面状态（设置账、市场绑定、图标
  /// 记账值）。内核段的进程级选芯归核心账本，本方法不碰。
  Future<void> restoreFromJournal() async {
    final file = await _stateFile();
    TransformState restored = const TransformState();
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, dynamic>) {
        restored = TransformState.fromJson(decoded);
      }
    } on FileSystemException {
      // 无账＝内置原样。
    } on FormatException {
      // 坏账按内置处理，不许拿坏账卡死启动。
    }
    // 生效包已下架（火蚁包 2026-12-04 按用户令「不要
    // moyi 了」撤下）：账面回落内置原样，不许拿未登记的
    // 包 id 在启动恢复时抛错卡死。
    if (restored.isTransformed &&
        !knownPacks.any((p) => p.id == restored.activePackId)) {
      restored = const TransformState();
    }
    state.value = restored;
    final pack = restored.isTransformed
        ? packById(restored.activePackId)
        : builtinPackManifest;
    await _settingsStore.switchTo(pack.settings);
    await _settingsStore.backfillDefaults(pack.settings.defaults);
    _marketBinding.bind(pack);
    await _notifySettingsAccountChanged();
  }

  Future<void> _writeJournal(TransformState next) async {
    final file = await _stateFile();
    final temporary = File('${file.path}.tmp');
    if (await temporary.exists()) await temporary.delete();
    await temporary.writeAsString(jsonEncode(next.toJson()), flush: true);
    await temporary.rename(file.path);
    state.value = next;
  }

  /// 图标切换失败的用户话原因：已知异常取自带中文消息，
  /// 其余按类型翻成人话，不许把英文异常原文直接端上屏。
  static String _iconFailureText(Object error) {
    if (error is TransformIconException) return error.message;
    final typeName = error.runtimeType.toString();
    if (typeName.contains('MissingPluginException')) {
      return '图标切换通道没接上（系统插件未注册）';
    }
    if (typeName.contains('PlatformException')) {
      return '系统拒绝了图标切换（${error.toString().split('\n').first}）';
    }
    return '系统拒绝了图标切换';
  }

  /// 应用变身包。[kernelFile] 是包的芯文件（市场下载或本地导入来的
  /// 已落盘文件）；不传时先查核心账本——芯已经装进核心库
  /// （市场装芯/导入核心）就自动接上暂存；账本里也没有＝
  /// 芯不在本机，内核段跳过并给缺芯提示（见类注释的定版）。
  /// 内置包恢复走 [restoreBuiltin]，不走这里。
  Future<TransformApplyResult> applyPack(
    TransformPackManifest pack, {
    File? kernelFile,
  }) async {
    final problems = pack.validate();
    if (problems.isNotEmpty) {
      throw FormatException('变身包清单不合格：${problems.join('；')}');
    }
    if (pack.isBuiltin) {
      await restoreBuiltin();
      return TransformApplyResult(
        pack: builtinPackManifest,
        kernelPendingRestart: false,
      );
    }

    final before = state.value;
    final beforePack = before.isTransformed
        ? packById(before.activePackId)
        : builtinPackManifest;
    final notices = <String>[];

    // 内核段先定源：调用方给了文件就用它；没给就查账本。
    var resolvedKernel = kernelFile;
    if (resolvedKernel == null) {
      resolvedKernel = await _coreGateway.findManagedKernel(pack.kernel);
      if (resolvedKernel != null) {
        notices.add(
          '已在核心库找到 ${pack.kernel.libraryFileName}，本轮一并换芯，'
          '下次启动生效。',
        );
      }
    }
    if (resolvedKernel == null) {
      notices.add(
        '内核暂未切换：${pack.kernel.libraryFileName} 还不在本机'
        '（应用包和市场暂时都没有这颗芯），界面、市场、设置已先切换，'
        '内核仍用内置芯；芯到位后再点一次变身就能换芯。',
      );
    }

    StagedKernel? staged;
    var settingsSwitched = false;
    var marketSwitched = false;
    var iconSwitched = false;
    try {
      if (resolvedKernel != null) {
        staged = await _coreGateway.stageKernel(resolvedKernel, pack.kernel);
      }
      await _settingsStore.switchTo(pack.settings);
      await _settingsStore.backfillDefaults(pack.settings.defaults);
      settingsSwitched = true;
      _marketBinding.bind(pack);
      marketSwitched = true;
      // 图标段：失败降级不回滚（类注释定版）——账本如实记
      // 切换结果，别名没切过去就记原别名。
      try {
        await _iconSwitcher.switchTo(pack.icon.aliasSuffix);
        iconSwitched = true;
      } catch (error) {
        notices.add(
          '桌面图标没能切换：${_iconFailureText(error)}。'
          '桌面上暂时还是原来的图标，应用里面的样子已经切换。',
        );
      }
      await _writeJournal(
        TransformState(
          activePackId: pack.id,
          stagedKernel: staged ?? before.stagedKernel,
          iconAlias: iconSwitched ? pack.icon.aliasSuffix : before.iconAlias,
          appliedAtIso: DateTime.now().toIso8601String(),
        ),
      );
    } catch (_) {
      // 整单回滚：面切回去、暂存清掉、账本保持变身前。
      if (marketSwitched) _marketBinding.bind(beforePack);
      if (settingsSwitched) {
        await _settingsStore.switchTo(beforePack.settings);
        await _settingsStore.backfillDefaults(beforePack.settings.defaults);
        await _notifySettingsAccountChanged();
      }
      if (staged != null) await _coreGateway.clearStagedKernel();
      if (iconSwitched) {
        try {
          await _iconSwitcher.switchTo(before.iconAlias);
        } catch (_) {
          // 图标回滚失败不掩盖原始失败原因；账面仍记变身前别名，
          // 下次启动 restoreFromJournal 会再对齐。
        }
      }
      rethrow;
    }
    await _notifySettingsAccountChanged();
    return TransformApplyResult(
      pack: pack,
      kernelPendingRestart: staged != null,
      stagedKernel: staged,
      iconSwitched: iconSwitched,
      notices: notices,
    );
  }

  /// 恢复内置：四段各自还原（设置切回内置账、市场绑回内置段、
  /// 图标回默认别名、内核清暂存——选芯回滚归核心账本）。
  /// 图标回不去同样降级（与变身同口径）：恢复照常完成、
  /// 账本如实记原别名、原因进结果 notices 上屏，不许让
  /// 图标一段把恢复卡死、留下账实不一致。
  Future<TransformRestoreResult> restoreBuiltin() async {
    final before = state.value;
    final notices = <String>[];
    await _coreGateway.clearStagedKernel();
    await _settingsStore.switchTo(builtinPackManifest.settings);
    await _settingsStore.backfillDefaults(
      builtinPackManifest.settings.defaults,
    );
    _marketBinding.restoreBuiltin();
    var iconSwitched = true;
    try {
      await _iconSwitcher.switchTo(builtinPackManifest.icon.aliasSuffix);
    } catch (error) {
      iconSwitched = false;
      notices.add(
        '桌面图标没能切回：${_iconFailureText(error)}。'
        '应用里面的样子已经恢复内置，桌面图标暂时还是变身包的。',
      );
    }
    await _writeJournal(
      TransformState(
        iconAlias: iconSwitched
            ? builtinPackManifest.icon.aliasSuffix
            : before.iconAlias,
      ),
    );
    await _notifySettingsAccountChanged();
    return TransformRestoreResult(notices: notices);
  }
}
