import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/fxp/ds_packages.dart';

/// DS 包工具（DS-1/2/3）单测：md5 校验口径、直播配置解析、
/// 资源包解压落盘与路径穿越守卫。
void main() {
  group('verifyDsPackageIntegrity 校验口径', () {
    final bytes = utf8.encode('hello ds');
    final goodMd5 = md5.convert(bytes).toString();

    test('md5 对上 → 通过', () {
      expect(
        verifyDsPackageIntegrity(bytes, md5Hex: goodMd5, size: bytes.length),
        isNull,
      );
    });

    test('md5 不符 → 拒（硬关）', () {
      final reason = verifyDsPackageIntegrity(
        bytes,
        md5Hex: '0' * 32,
        size: bytes.length,
      );
      expect(reason, isNotNull);
      expect(reason, contains('MD5'));
    });

    test('md5 对上但 size 不符 → 放行（j2me-games 索引 size 实证有误）', () {
      expect(
        verifyDsPackageIntegrity(bytes, md5Hex: goodMd5, size: bytes.length + 9),
        isNull,
      );
    });

    test('没有 md5 时 size 不符 → 拒（兜底把关）', () {
      expect(
        verifyDsPackageIntegrity(bytes, md5Hex: '', size: bytes.length + 1),
        isNotNull,
      );
      expect(
        verifyDsPackageIntegrity(bytes, md5Hex: '', size: bytes.length),
        isNull,
      );
    });
  });

  group('parseDsLiveConfig 直播配置解析', () {
    // iptv-ccsh-1.1.0.json 真包原文（385 字节，md5 与索引一致）。
    const realJson =
        '{"lives": [{"name": "IPTV-CCSH 全量", "url": "https://gh-proxy.com/https://raw.githubusercontent.com/CCSH/IPTV/refs/heads/main/live.m3u", "ua": "", "epg": "https://gh-proxy.com/https://github.com/CCSH/IPTV/raw/refs/heads/main/e.xml.gz"}, {"name": "IPTV-CCSH 精简", "url": "https://gh-proxy.com/https://raw.githubusercontent.com/CCSH/IPTV/refs/heads/main/live_lite.m3u", "ua": ""}]}';

    test('真包解析出两条，字段 1:1', () {
      final lives = parseDsLiveConfig(realJson);
      expect(lives.length, 2);
      expect(lives[0].name, 'IPTV-CCSH 全量');
      expect(lives[0].url, contains('live.m3u'));
      expect(lives[0].epg, contains('e.xml.gz'));
      expect(lives[1].name, 'IPTV-CCSH 精简');
      expect(lives[1].epg, isEmpty);
    });

    test('不是 JSON / 没有 lives / 空列表都按原因抛错', () {
      expect(
        () => parseDsLiveConfig('not json'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => parseDsLiveConfig('{"x":1}'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => parseDsLiveConfig('{"lives":[]}'),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => parseDsLiveConfig('{"lives":[{"name":"无地址"}]}'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('safeZipSegments 路径守卫', () {
    test('正常相对路径切段', () {
      expect(safeZipSegments('game/nes/a.nes'), ['game', 'nes', 'a.nes']);
      expect(safeZipSegments('/game/x'), ['game', 'x']);
      expect(safeZipSegments('game\\nes\\a.nes'), ['game', 'nes', 'a.nes']);
    });

    test('穿越与盘符拒收', () {
      expect(safeZipSegments('../evil'), isNull);
      expect(safeZipSegments('game/../../evil'), isNull);
      expect(safeZipSegments('C:/evil'), isNull);
    });
  });

  group('extractDsResourcePack 资源包解压', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('ds_pack_test_');
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    List<int> buildZip(Map<String, String> files) {
      final archive = Archive();
      for (final entry in files.entries) {
        final content = utf8.encode(entry.value);
        archive.addFile(ArchiveFile(entry.key, content.length, content));
      }
      return ZipEncoder().encode(archive);
    }

    test('按包内相对树落盘，source.json 改名留底', () async {
      final bytes = buildZip({
        'source.json': '{"target":"dsplayer","dirs":["game"]}',
        'game/nes/动作类/a.nes': 'ROM-A',
        'game/nes/b.nes': 'ROM-B',
        'game/nes/其它类/c.nes': 'ROM-C',
      });
      final result = await extractDsResourcePack(
        bytes,
        tempDir,
        pluginId: 'nes-games',
      );
      expect(result.fileCount, 3);
      expect(result.topDirs, ['game/nes']);
      expect(result.manifestName, 'source-nes-games.json');
      expect(
        await File('${tempDir.path}/game/nes/动作类/a.nes').readAsString(),
        'ROM-A',
      );
      expect(
        await File('${tempDir.path}/source-nes-games.json').exists(),
        isTrue,
      );
      // 原名 source.json 不落原位（两包同名清单不互伤）。
      expect(await File('${tempDir.path}/source.json').exists(), isFalse);
    });

    test('含穿越条目整包拒收且不落一半', () async {
      final bytes = buildZip({
        'source.json': '{"target":"dsplayer"}',
        'game/nes/ok.nes': 'OK',
        '../evil.txt': 'EVIL',
      });
      await expectLater(
        extractDsResourcePack(bytes, tempDir, pluginId: 'nes-games'),
        throwsA(isA<FormatException>()),
      );
      expect(await File('${tempDir.path}/game/nes/ok.nes').exists(), isFalse);
    });

    test('没有 source.json 清单拒收', () async {
      final bytes = buildZip({'game/nes/a.nes': 'ROM'});
      await expectLater(
        extractDsResourcePack(bytes, tempDir, pluginId: 'nes-games'),
        throwsA(isA<FormatException>()),
      );
    });

    test('不是 zip 拒收', () async {
      await expectLater(
        extractDsResourcePack(
          utf8.encode('definitely not a zip'),
          tempDir,
          pluginId: 'nes-games',
        ),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
