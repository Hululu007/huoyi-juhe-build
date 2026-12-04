import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/fxp/ds_python_runtime.dart';
import 'package:fqapp/services/fxp/plugin_market_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// DS Python 运行时（import/binary-runtime）市场全链：下载（注
/// 入）→ md5 校验 → B 路解压落盘 → 台账 → 运行时服务读得到契约
/// → 卸载整目录清。平台通道用 mock 承接（path_provider 指临时
/// 目录），进程执行桥在非安卓宿主上自动回不可用，不测它本身。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final store = PluginMarketStore.instance;
  late Directory supportDir;

  const pathProviderChannel =
      MethodChannel('plugins.flutter.io/path_provider');

  const manifestJson = '''
{
  "name": "python",
  "title": "Python",
  "version": "1.0.3",
  "runtime": "binary-runtime",
  "binaries": {"android": "ld-musl-aarch64.so.1"},
  "pyRuntime": {
    "pythonBin": "bin/python3.12",
    "shimFile": "lib/python3.12/site-packages/sitecustomize.py",
    "siteDir": "lib/python3.12/site-packages",
    "examples": "examples",
    "env": {
      "PYTHONHOME": "__plugin:python__",
      "LD_LIBRARY_PATH": "__plugin:python__/lib"
    }
  }
}
''';

  List<int> runtimeZip() {
    final archive = Archive();
    archive.addFile(
        ArchiveFile('plugin.json', manifestJson.length, utf8.encode(manifestJson)));
    archive.addFile(ArchiveFile('bin/python3.12', 4, [1, 2, 3, 4]));
    archive.addFile(ArchiveFile('bin/ld-musl-aarch64.so.1', 4, [5, 6, 7, 8]));
    archive.addFile(ArchiveFile(
        'lib/python3.12/site-packages/sitecustomize.py', 3, utf8.encode('# x')));
    return ZipEncoder().encode(archive);
  }

  MarketPluginEntry entryFor(List<int> bytes, {String id = 'python'}) {
    return MarketPluginEntry(
      pluginId: id,
      name: 'Python 运行时',
      version: '1.0.3',
      url: 'packages/python-1.0.3.zip',
      format: '',
      sha256: '',
      size: bytes.length,
      stations: 0,
      category: 'env',
      updatedAt: '',
      entryType: 'import',
      md5: md5.convert(bytes).toString(),
      platforms: const ['android'],
    );
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    supportDir = await Directory.systemTemp.createTemp('dsrt_support_');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(pathProviderChannel, (call) async {
      if (call.method == 'getApplicationSupportDirectory') {
        return supportDir.path;
      }
      return null;
    });
    PluginMarketStore.downloadBytesForTest = null;
    DsPythonRuntime.resetForTest();
  });

  tearDown(() async {
    PluginMarketStore.resetTestHooks();
    DsPythonRuntime.resetForTest();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(pathProviderChannel, null);
    if (await supportDir.exists()) await supportDir.delete(recursive: true);
  });

  test('装：解压落盘＋台账＋运行时契约可读；卸：整目录清', () async {
    final bytes = runtimeZip();
    PluginMarketStore.downloadBytesForTest = (_) async => bytes;

    final outcome = await store.install(entryFor(bytes));
    expect(outcome.ok, isTrue, reason: outcome.message);

    final dir = Directory('${supportDir.path}/ds_runtimes/python');
    expect(await File('${dir.path}/bin/python3.12').exists(), isTrue);
    expect(await File('${dir.path}/plugin.json').exists(), isTrue);

    final installed = await store.installedVersions();
    expect(installed['python'], '1.0.3');

    final runtime = DsPythonRuntime.instance;
    final manifest = await runtime.installedManifest();
    expect(manifest, isNotNull);
    expect(manifest!.pythonBin, 'bin/python3.12');
    final env = await runtime.buildEnv(manifest);
    expect(env['PYTHONHOME'], dir.path);
    expect(env['LD_LIBRARY_PATH'], '${dir.path}/lib');

    final un = await store.uninstall(entryFor(bytes));
    expect(un.ok, isTrue, reason: un.message);
    expect(await dir.exists(), isFalse);
    expect(await runtime.isInstalled(), isFalse);
    final after = await store.installedVersions();
    expect(after.containsKey('python'), isFalse);
  });

  test('md5 不符拒装不落盘', () async {
    final bytes = runtimeZip();
    PluginMarketStore.downloadBytesForTest = (_) async => bytes;
    final bad = MarketPluginEntry(
      pluginId: 'python',
      name: 'Python 运行时',
      version: '1.0.3',
      url: 'packages/python-1.0.3.zip',
      format: '',
      sha256: '',
      size: bytes.length,
      stations: 0,
      category: 'env',
      updatedAt: '',
      entryType: 'import',
      md5: 'deadbeefdeadbeefdeadbeefdeadbeef',
      platforms: const ['android'],
    );
    final outcome = await store.install(bad);
    expect(outcome.ok, isFalse);
    expect(
      await Directory('${supportDir.path}/ds_runtimes/python').exists(),
      isFalse,
    );
  });

  test('其余运行时条目（nodejs）仍拒装', () async {
    final bytes = runtimeZip();
    PluginMarketStore.downloadBytesForTest = (_) async => bytes;
    final outcome = await store.install(entryFor(bytes, id: 'nodejs'));
    expect(outcome.ok, isFalse);
  });
}
