import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';

import 'ds_packages.dart' show safeZipSegments;

/// DS 二进制运行时包（type=import、runtime=binary-runtime）的包级
/// 工具：包内 plugin.json 契约解析、环境变量占位符展开、zip 安全
/// 解压。全部是可单测的纯函数 / 本地 IO，不碰平台通道——市场分发
/// 在 PluginMarketStore 里拿这些结果办事，进程执行在
/// ds_python_runtime.dart + 原生 RuntimeExecPlugin 里。
///
/// 契约来源（真包实证，python-1.0.3.zip 的 plugin.json）：
/// - `runtime: "binary-runtime"`，`binaries.android` 是跑包内可执行
///   文件用的 musl 加载器文件名（相对包根，如
///   `ld-musl-aarch64.so.1` 实际落在 bin/ 下靠 pythonBin 同目录
///   解析，见 [DsRuntimeManifest.loaderPath]）；
/// - `pyRuntime.pythonBin` 包内解释器相对路径（`bin/python3.12`）；
/// - `pyRuntime.siteDir` 第三方包落点（`lib/python3.12/site-packages`，
///   pip 安装/卸载都写这里，解压后必须可写）；
/// - `pyRuntime.env` 是环境变量模板，值里的 `__plugin:<name>__`
///   占位符在安装后展开成安装目录绝对路径。

/// 一个二进制运行时包的契约（plugin.json 解析结果）。
class DsRuntimeManifest {
  const DsRuntimeManifest({
    required this.name,
    required this.title,
    required this.version,
    required this.runtime,
    required this.loaderFileName,
    required this.pythonBin,
    required this.siteDir,
    required this.shimFile,
    required this.examplesDir,
    required this.envTemplate,
  });

  /// 包名（plugin.json 的 name，与市场条目 id 对应，如 `python`）。
  final String name;
  final String title;
  final String version;

  /// 运行时形态（本批只认 `binary-runtime`）。
  final String runtime;

  /// binaries.android：musl 加载器文件名（只有文件名、无目录）。
  final String loaderFileName;

  /// pyRuntime.pythonBin：解释器相对包根路径。
  final String pythonBin;

  /// pyRuntime.siteDir：site-packages 相对包根路径（pip 落点）。
  final String siteDir;

  /// pyRuntime.shimFile：运行时自带的 sitecustomize 垫片相对路径。
  final String shimFile;

  /// pyRuntime.examples：示例目录相对路径。
  final String examplesDir;

  /// pyRuntime.env 原始模板（值可含 `__plugin:<name>__` 占位符）。
  final Map<String, String> envTemplate;

  /// 加载器在包内的相对路径：与 pythonBin 同目录（bin/）。
  String get loaderPath {
    final binDir = pythonBin.contains('/')
        ? pythonBin.substring(0, pythonBin.lastIndexOf('/') + 1)
        : '';
    return '$binDir$loaderFileName';
  }

  /// 把 env 模板里的 `__plugin:<name>__` 占位符展开为安装目录。
  Map<String, String> resolveEnv(String installDir) {
    final placeholder = '__plugin:${name}__';
    return envTemplate.map(
      (key, value) =>
          MapEntry(key, value.replaceAll(placeholder, installDir)),
    );
  }
}

/// 解析包内 plugin.json。格式不对抛 FormatException（中文原因，
/// 调用方原样给用户看）。
DsRuntimeManifest parseDsRuntimeManifest(String text) {
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } catch (_) {
    throw const FormatException('运行时包清单不是合法的 JSON');
  }
  if (decoded is! Map) {
    throw const FormatException('运行时包清单格式不对（顶层不是对象）');
  }
  final name = '${decoded['name'] ?? ''}'.trim();
  final runtime = '${decoded['runtime'] ?? ''}'.trim();
  if (name.isEmpty) {
    throw const FormatException('运行时包清单缺 name');
  }
  if (runtime != 'binary-runtime') {
    throw FormatException('运行时包形态不对（runtime=$runtime，本版只认 binary-runtime）');
  }
  final binaries = decoded['binaries'];
  final loader =
      binaries is Map ? '${binaries['android'] ?? ''}'.trim() : '';
  if (loader.isEmpty || loader.contains('/')) {
    throw const FormatException('运行时包清单缺 binaries.android 加载器');
  }
  final py = decoded['pyRuntime'];
  if (py is! Map) {
    throw const FormatException('运行时包清单缺 pyRuntime 段');
  }
  final pythonBin = '${py['pythonBin'] ?? ''}'.trim();
  final siteDir = '${py['siteDir'] ?? ''}'.trim();
  if (pythonBin.isEmpty || siteDir.isEmpty) {
    throw const FormatException('运行时包清单缺 pythonBin/siteDir');
  }
  final envRaw = py['env'];
  final env = <String, String>{};
  if (envRaw is Map) {
    for (final e in envRaw.entries) {
      env['${e.key}'] = '${e.value}';
    }
  }
  return DsRuntimeManifest(
    name: name,
    title: '${decoded['title'] ?? name}'.trim(),
    version: '${decoded['version'] ?? ''}'.trim(),
    runtime: runtime,
    loaderFileName: loader,
    pythonBin: pythonBin,
    siteDir: siteDir,
    shimFile: '${py['shimFile'] ?? ''}'.trim(),
    examplesDir: '${py['examples'] ?? ''}'.trim(),
    envTemplate: env,
  );
}

/// 解压结果：契约 + 落盘文件数（卸载/台账用）。
class DsRuntimeExtractResult {
  const DsRuntimeExtractResult({
    required this.manifest,
    required this.fileCount,
  });

  final DsRuntimeManifest manifest;
  final int fileCount;
}

/// 把运行时 zip 解压到 [targetDir]：先全量校验（路径穿越、清单
/// 存在、契约可解析、解释器与加载器在包里）再落盘，不落一半。
/// [expectedName] 非空时包内 name 必须与之一致（防张冠李戴）。
Future<DsRuntimeExtractResult> extractDsRuntimePackage(
  List<int> bytes,
  Directory targetDir, {
  String expectedName = '',
}) async {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes, verify: true);
  } catch (_) {
    throw const FormatException('运行时包解压失败（不是合法的 zip 包）');
  }
  final planned = <(ArchiveFile file, List<String> segments)>[];
  ArchiveFile? manifestFile;
  for (final file in archive) {
    final segments = safeZipSegments(file.name);
    if (segments == null) {
      throw FormatException('运行时包里有不安全的路径（${file.name}），已拒收');
    }
    if (segments.isEmpty) continue;
    if (segments.length == 1 && segments.single == 'plugin.json') {
      manifestFile = file;
    }
    planned.add((file, segments));
  }
  if (manifestFile == null) {
    throw const FormatException('运行时包里没有 plugin.json 清单，已拒收');
  }
  final manifest = parseDsRuntimeManifest(
    utf8.decode(manifestFile.content as List<int>),
  );
  if (expectedName.isNotEmpty && manifest.name != expectedName) {
    throw FormatException(
        '运行时包对不上：要装的是「$expectedName」，包里是「${manifest.name}」');
  }
  final names = <String>{
    for (final (_, segments) in planned) segments.join('/'),
  };
  if (!names.contains(manifest.pythonBin)) {
    throw FormatException('运行时包里缺解释器 ${manifest.pythonBin}，已拒收');
  }
  if (!names.contains(manifest.loaderPath)) {
    throw FormatException('运行时包里缺加载器 ${manifest.loaderPath}，已拒收');
  }
  if (await targetDir.exists()) {
    await targetDir.delete(recursive: true);
  }
  await targetDir.create(recursive: true);
  var fileCount = 0;
  for (final (file, segments) in planned) {
    if (!file.isFile) continue;
    final target = File('${targetDir.path}/${segments.join('/')}');
    await target.parent.create(recursive: true);
    await target.writeAsBytes(file.content as List<int>, flush: true);
    fileCount++;
  }
  return DsRuntimeExtractResult(manifest: manifest, fileCount: fileCount);
}

/// pip 镜像三档（DS py_runtime.dart:39-44 同口径）：清华默认 /
/// 阿里 / 官方 PyPI。依赖管理默认走清华档。
const Map<String, String> kPipIndexMirrors = {
  '清华': 'https://pypi.tuna.tsinghua.edu.cn/simple',
  '阿里': 'https://mirrors.aliyun.com/pypi/simple',
  '官方': 'https://pypi.org/simple',
};

/// 默认 pip 镜像（清华，DS 默认档）。
const String kPipDefaultIndexUrl = 'https://pypi.tuna.tsinghua.edu.cn/simple';

/// 解析 `pip list --format=freeze` 的输出：一行一个 `name==version`
/// （`pip list` 的 freeze 形态），注释/空行跳过，版本缺失记空串。
List<({String name, String version})> parsePipFreezeList(String output) {
  final result = <({String name, String version})>[];
  for (final rawLine in output.split('\n')) {
    final line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final sep = line.indexOf('==');
    if (sep <= 0) continue;
    result.add((
      name: line.substring(0, sep).trim(),
      version: line.substring(sep + 2).trim(),
    ));
  }
  result.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return result;
}

/// DS 口径的爬虫依赖九件套（一键装依赖的目标集）：与 DS 的
/// python-win 条目 desc 里预置清单同集（bs4 的发行名是
/// beautifulsoup4）。其中八件有 musllinux/py3 wheel 可直装
/// （lxml/pycryptodome 的 C 扩展走 musllinux wheel，免编译）；
/// jsonpath 在 PyPI 只有 sdist，安装走 pip 构建隔离——一键装
/// 按 DS 弹层口径逐个顺序装、单个失败不中断（见
/// DsPythonRuntime.pipInstallSpiderBundle）。
const List<String> kSpiderDependencyBundle = <String>[
  'requests',
  'lxml',
  'pycryptodome',
  'pyquery',
  'beautifulsoup4',
  'jsonpath',
  'json5',
  'jinja2',
  'cachetools',
];
