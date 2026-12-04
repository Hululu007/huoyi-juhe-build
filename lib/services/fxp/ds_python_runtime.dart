import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';

import '../runtime_exec.dart';
import 'ds_runtime.dart';

/// DS「Python 运行时」插件（共享索引 id=`python`，type=import /
/// runtime=binary-runtime）的消费端：市场按 B 路（解压消费）装到
/// 应用支持目录后，本服务负责把它**跑起来**——独立进程的 musl
/// CPython 3.12，与包内自带的 pip 一起提供：
///
/// - 运行自检（解释器版本探针）；
/// - 蜘蛛执行：经同源蜘蛛宿主（assets/py_runtime/）在独立进程里
///   跑 TVBox py 蜘蛛的 home/category/detail 等动作；
/// - 依赖管理（DS 同款口径）：`python -m pip` 安装/卸载/列表，
///   落点是包契约声明的 site-packages，一键装九件套见
///   [kSpiderDependencyBundle]。
///
/// 与内置 Python 的分工（文案与报告都不许混）：**内置** Chaquopy
/// 引擎（进程内、随包发布）继续跑源管理里的 py 站点，本服务一行
/// 不动它；**市场运行时**是独立进程版，装上才有，跑的是本服务
/// 的调用面。两者在市场卡与依赖管理页都分开标注。
class DsPythonRuntime {
  DsPythonRuntime._();

  static final DsPythonRuntime instance = DsPythonRuntime._();

  /// 共享索引里的条目 id（plugin.json 的 name 同值）。
  static const String pluginId = 'python';

  /// 测试注入：支持目录根（缺省走 path_provider）。
  static Future<Directory> Function()? supportDirForTest;

  /// 测试注入：宿主资产释放开关（单测里 rootBundle 没有这两个
  /// 资产时置 false，只测账与命令拼装）。
  static bool extractHostAssetsForTest = true;

  DsRuntimeManifest? _manifestCache;
  Directory? _dirCache;

  /// 测试收尾：清掉目录/契约缓存与注入钩子，免得跨用例串账。
  @visibleForTesting
  static void resetForTest() {
    instance._manifestCache = null;
    instance._dirCache = null;
    supportDirForTest = null;
    extractHostAssetsForTest = true;
  }

  /// 安装目录：`<support>/ds_runtimes/python`（卸载整目录删）。
  Future<Directory> installDir() async {
    final cached = _dirCache;
    if (cached != null) return cached;
    final support = await (supportDirForTest?.call() ??
        getApplicationSupportDirectory());
    final dir = Directory('${support.path}/ds_runtimes/$pluginId');
    _dirCache = dir;
    return dir;
  }

  /// 宿主资产目录（蜘蛛宿主+驱动，与运行时本体分开：运行时卸载
  /// 不带走它，重装/别的运行时还能复用）。
  Future<Directory> hostDir() async {
    final support = await (supportDirForTest?.call() ??
        getApplicationSupportDirectory());
    return Directory('${support.path}/ds_runtimes/_host');
  }

  /// 已装契约：读安装目录里的 plugin.json；没装/损坏返回 null。
  Future<DsRuntimeManifest?> installedManifest() async {
    if (_manifestCache != null) return _manifestCache;
    final dir = await installDir();
    final file = File('${dir.path}/plugin.json');
    if (!await file.exists()) return null;
    try {
      final manifest = parseDsRuntimeManifest(await file.readAsString());
      _manifestCache = manifest;
      return manifest;
    } catch (_) {
      return null;
    }
  }

  Future<bool> isInstalled() async => (await installedManifest()) != null;

  /// 安装后由市场分发调：清缓存 + 给解释器/加载器补可执行位。
  Future<void> onInstalled() async {
    _manifestCache = null;
    final manifest = await installedManifest();
    if (manifest == null) return;
    final dir = await installDir();
    await RuntimeExec.markExecutable([
      '${dir.path}/${manifest.pythonBin}',
      '${dir.path}/${manifest.loaderPath}',
    ]);
  }

  /// 卸载后由市场分发调：清缓存（目录由分发删）。
  void onUninstalled() {
    _manifestCache = null;
  }

  /// 进程环境：契约 env 模板展开 + 编码钉死 UTF-8。
  Future<Map<String, String>> buildEnv(DsRuntimeManifest manifest) async {
    final dir = await installDir();
    return {
      ...manifest.resolveEnv(dir.path),
      'PYTHONIOENCODING': 'utf-8',
      'PYTHONUTF8': '1',
    };
  }

  /// 用运行时解释器跑一段 python：args 原样传给解释器。
  Future<RuntimeExecResult> runPython(
    List<String> args, {
    String? stdinText,
    Duration timeout = const Duration(seconds: 120),
  }) async {
    final manifest = await installedManifest();
    if (manifest == null) {
      return const RuntimeExecResult(
        exitCode: -1,
        stdout: '',
        stderr: 'Python 运行时还没安装',
      );
    }
    final dir = await installDir();
    return RuntimeExec.run(
      program: '${dir.path}/${manifest.pythonBin}',
      args: args,
      loader: '${dir.path}/${manifest.loaderPath}',
      env: await buildEnv(manifest),
      cwd: dir.path,
      stdinText: stdinText,
      timeout: timeout,
    );
  }

  /// 运行自检：回解释器版本串（如 `3.12.x`），跑不通返回 null +
  /// [detail] 带原因。
  Future<({String? version, String detail})> probe() async {
    final result = await runPython([
      '-c',
      'import sys; print(sys.version.split()[0])',
    ], timeout: const Duration(seconds: 60));
    if (result.ok) {
      return (version: result.stdout.trim(), detail: '');
    }
    return (version: null, detail: result.summary);
  }

  /// 把宿主资产（蜘蛛宿主+驱动）释放到 [hostDir]，已释放且内容
  /// 一致就不重写。回驱动脚本路径。
  Future<String> ensureHostDriver() async {
    final dir = await hostDir();
    await dir.create(recursive: true);
    if (extractHostAssetsForTest) {
      for (final name in ['py_spider_host.py', 'spider_driver.py']) {
        final data = await rootBundle.load('assets/py_runtime/$name');
        final bytes = data.buffer.asUint8List();
        final target = File('${dir.path}/$name');
        if (await target.exists() &&
            (await target.length()) == bytes.length) {
          continue;
        }
        await target.writeAsBytes(bytes, flush: true);
      }
    }
    return '${dir.path}/spider_driver.py';
  }

  /// 在独立进程里跑一个 py 蜘蛛的一串动作（同进程内顺序执行，
  /// init 只发生一次）：[requests] 是 py_spider_host 的请求对象
  /// （action/categories/home/catalog/detail/search/resolve…）。
  /// 回每条动作的原始结果串（host 的 JSON：{"ok":..,"data":..}）。
  Future<List<String>> runSpider(
    String spiderPath,
    List<Map<String, dynamic>> requests, {
    Duration timeout = const Duration(seconds: 180),
  }) async {
    final driver = await ensureHostDriver();
    final job = jsonEncode({'spider': spiderPath, 'requests': requests});
    final result = await runPython([driver], stdinText: job, timeout: timeout);
    if (!result.ok) {
      throw StateError('蜘蛛运行失败：${result.summary}');
    }
    // 驱动的结果带标记单独成行（蜘蛛自己的 print 是杂音，取最后
    // 一行标记行解析，见 spider_driver.py）。
    const marker = '__DS_PY_RESULT__';
    var payload = '';
    for (final line in result.stdout.split('\n')) {
      if (line.startsWith(marker)) payload = line.substring(marker.length);
    }
    if (payload.isEmpty) {
      throw StateError('蜘蛛运行失败：驱动没有回结果');
    }
    final decoded = jsonDecode(payload);
    if (decoded is Map && decoded['error'] is String) {
      throw StateError('蜘蛛运行失败：${decoded['error']}');
    }
    if (decoded is Map && decoded['results'] is List) {
      return [
        for (final row in decoded['results'] as List) '$row',
      ];
    }
    throw StateError('蜘蛛运行失败：驱动没有回结果');
  }

  /// 已装依赖列表（pip freeze 口径）。
  Future<List<({String name, String version})>> pipList() async {
    final result = await runPython(
      ['-m', 'pip', 'list', '--format=freeze', '--disable-pip-version-check'],
      timeout: const Duration(seconds: 120),
    );
    if (!result.ok) {
      throw StateError('读依赖列表失败：${result.summary}');
    }
    return parsePipFreezeList(result.stdout);
  }

  /// DS 同款 spec 字符白名单（py_runtime.dart:215-218）：包名 /
  /// `包名==版本` / `包名[extras]` 之外一律拒，不让怪字符进
  /// pip 参数。
  static final RegExp pipSpecPattern =
      RegExp(r'^[A-Za-z0-9._\-\[\]=<>!,~ ]+$');

  static void _checkSpec(String spec) {
    if (!pipSpecPattern.hasMatch(spec.trim())) {
      throw FormatException('包名格式不对：$spec（可写 包名 或 包名==版本）');
    }
  }

  /// 装依赖（一个或多个发行名）：走运行时自带 pip，落契约
  /// site-packages。与 DS 同命令形（参数数组直传、不走 shell）：
  /// `pip install --no-cache-dir --index-url 镜像 --timeout 30
  /// spec...`；镜像默认清华（DS 默认档，见 [kPipIndexMirrors]）。
  Future<RuntimeExecResult> pipInstall(List<String> packages,
      {String indexUrl = kPipDefaultIndexUrl}) async {
    if (packages.isEmpty) {
      return const RuntimeExecResult(
          exitCode: 1, stdout: '', stderr: '没有要安装的包');
    }
    for (final p in packages) {
      _checkSpec(p);
    }
    return runPython(
      [
        '-m', 'pip', 'install',
        '--no-cache-dir',
        '--disable-pip-version-check',
        '--no-warn-script-location',
        '--index-url', indexUrl,
        '--timeout', '30',
        ...packages,
      ],
      timeout: const Duration(minutes: 10),
    );
  }

  /// 卸一个依赖。
  Future<RuntimeExecResult> pipUninstall(String package) {
    _checkSpec(package);
    return runPython(
      ['-m', 'pip', 'uninstall', '-y', '--disable-pip-version-check', package],
      timeout: const Duration(minutes: 3),
    );
  }

  /// 一键装九件套：照 DS 依赖弹层流程——先扫已装跳过、逐个
  /// 顺序装、单个失败不中断、末尾汇总（py_deps_sheet 口径）。
  /// 逐个装也是实证逼出来的：九件里 jsonpath 在 PyPI 只有
  /// sdist，一次全装是原子的，它构建失败会掀翻其余八件 wheel。
  /// 本壳执行面是「每次调用新进程」，装完下一次跑蜘蛛自动
  /// 吃到新依赖，不需要 DS 那种重启 worker 的动作。
  Future<RuntimeExecResult> pipInstallSpiderBundle() async {
    final installed = await pipList();
    final installedNames = installed.map((e) => e.name.toLowerCase()).toSet();
    final lines = <String>[];
    final failed = <String>[];
    var installedCount = 0;
    for (final pkg in kSpiderDependencyBundle) {
      if (installedNames.contains(pkg.toLowerCase())) {
        lines.add('$pkg 已装，跳过');
        continue;
      }
      final r = await pipInstall([pkg]);
      if (r.ok) {
        installedCount++;
        lines.add('$pkg 装好了');
      } else {
        failed.add(pkg);
        lines.add('$pkg 没装上（可在依赖管理里单独重试）');
      }
    }
    lines.add(failed.isEmpty
        ? '九件套齐了（新装 $installedCount 件）'
        : '九件套还差：${failed.join('、')}');
    return RuntimeExecResult(
      exitCode: failed.isEmpty ? 0 : 1,
      stdout: lines.join('\n'),
      stderr: '',
    );
  }
}
