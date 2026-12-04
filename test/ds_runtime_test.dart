import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/fxp/ds_runtime.dart';
import 'package:fqapp/services/fxp/market_compat.dart';

/// DS 二进制运行时包（段一/段二）：契约解析、env 占位展开、解压
/// 落盘、pip 列表解析、九件套常量与市场判定（python 翻绿、其余
/// 运行时保持红、py APK 身份锁原因）。
void main() {
  const manifestJson = '''
{
  "name": "python",
  "title": "Python",
  "version": "1.0.3",
  "desc": "Python 3.12 运行时",
  "author": "DsPlayer",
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

  group('契约解析', () {
    test('真包同款 plugin.json 全字段解析', () {
      final m = parseDsRuntimeManifest(manifestJson);
      expect(m.name, 'python');
      expect(m.version, '1.0.3');
      expect(m.runtime, 'binary-runtime');
      expect(m.loaderFileName, 'ld-musl-aarch64.so.1');
      expect(m.loaderPath, 'bin/ld-musl-aarch64.so.1');
      expect(m.pythonBin, 'bin/python3.12');
      expect(m.siteDir, 'lib/python3.12/site-packages');
    });

    test('env 占位符展开成安装目录', () {
      final m = parseDsRuntimeManifest(manifestJson);
      final env = m.resolveEnv('/data/app/support/ds_runtimes/python');
      expect(env['PYTHONHOME'], '/data/app/support/ds_runtimes/python');
      expect(env['LD_LIBRARY_PATH'],
          '/data/app/support/ds_runtimes/python/lib');
    });

    test('形态不对/缺段给中文拒因', () {
      expect(
        () => parseDsRuntimeManifest('{"name":"x","runtime":"apk"}'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => parseDsRuntimeManifest(
            '{"name":"x","runtime":"binary-runtime","binaries":{"android":"ld.so"}}'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => parseDsRuntimeManifest('not json'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('解压落盘', () {
    List<int> buildZip({bool withBin = true, String name = 'python'}) {
      final archive = Archive();
      final manifest = manifestJson.replaceFirst('"name": "python"', '"name": "$name"');
      final manifestBytes = utf8.encode(manifest);
      archive.addFile(ArchiveFile('plugin.json', manifestBytes.length, manifestBytes));
      if (withBin) {
        archive.addFile(ArchiveFile('bin/python3.12', 4, [1, 2, 3, 4]));
        archive.addFile(ArchiveFile('bin/ld-musl-aarch64.so.1', 4, [5, 6, 7, 8]));
      }
      archive.addFile(ArchiveFile(
          'lib/python3.12/site-packages/sitecustomize.py', 3, utf8.encode('# x')));
      return ZipEncoder().encode(archive);
    }

    test('全量校验后落盘，文件计数对', () async {
      final dir = await Directory.systemTemp.createTemp('dsrt_');
      addTearDown(() => dir.delete(recursive: true));
      final target = Directory('${dir.path}/python');
      final result = await extractDsRuntimePackage(
        buildZip(),
        target,
        expectedName: 'python',
      );
      expect(result.fileCount, 4);
      expect(await File('${target.path}/bin/python3.12').exists(), isTrue);
      expect(await File('${target.path}/plugin.json').exists(), isTrue);
    });

    test('缺解释器整包拒收不落盘', () async {
      final dir = await Directory.systemTemp.createTemp('dsrt_');
      addTearDown(() => dir.delete(recursive: true));
      final target = Directory('${dir.path}/python');
      await expectLater(
        extractDsRuntimePackage(buildZip(withBin: false), target),
        throwsA(isA<FormatException>()),
      );
      expect(await target.exists(), isFalse);
    });

    test('包内 name 与条目对不上拒收', () async {
      final dir = await Directory.systemTemp.createTemp('dsrt_');
      addTearDown(() => dir.delete(recursive: true));
      await expectLater(
        extractDsRuntimePackage(
          buildZip(name: 'nodejs'),
          Directory('${dir.path}/python'),
          expectedName: 'python',
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('路径穿越整包拒收', () async {
      final archive = Archive();
      final manifestBytes = utf8.encode(manifestJson);
      archive.addFile(ArchiveFile('plugin.json', manifestBytes.length, manifestBytes));
      archive.addFile(ArchiveFile('../evil', 1, [0]));
      final bytes = ZipEncoder().encode(archive);
      final dir = await Directory.systemTemp.createTemp('dsrt_');
      addTearDown(() => dir.delete(recursive: true));
      await expectLater(
        extractDsRuntimePackage(bytes, Directory('${dir.path}/python')),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('pip 列表解析与九件套', () {
    test('freeze 输出解析（排序/跳注释/缺版本跳过）', () {
      final deps = parsePipFreezeList(
        '# comment\nrequests==2.32.3\n\npip==26.2.1\nbroken-line\nlxml==5.3.0\n',
      );
      expect(deps.map((d) => d.name), ['lxml', 'pip', 'requests']);
      expect(deps.first.version, '5.3.0');
    });

    test('九件套与 DS 口径同集（9 件）', () {
      expect(kSpiderDependencyBundle, hasLength(9));
      expect(kSpiderDependencyBundle, containsAll(<String>[
        'requests',
        'lxml',
        'pycryptodome',
        'pyquery',
        'beautifulsoup4',
        'jsonpath',
        'json5',
        'jinja2',
        'cachetools',
      ]));
    });
  });

  group('市场判定', () {
    MarketCompatVerdict verdict(String id, String type) => classifyMarketCompat(
          format: '',
          url: 'packages/$id.zip',
          pluginId: id,
          entryType: type,
          category: 'env',
          platforms: const ['android'],
        );

    test('python 运行时翻绿', () {
      expect(verdict('python', 'import').universal, isTrue);
    });

    test('其余运行时保持红点', () {
      for (final id in ['nodejs', 'php', 'proot', 'nodejs-arm32']) {
        expect(verdict(id, 'import').universal, isFalse, reason: id);
      }
    });

    test('py 爬虫引擎 APK 保持红点且原因指明身份锁与替代路', () {
      final v = verdict('py', 'apk');
      expect(v.universal, isFalse);
      expect(v.reason, contains('只认鸿蒙本体'));
      expect(v.reason, contains('Python 运行时'));
    });
  });
}
