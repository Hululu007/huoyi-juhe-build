import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/actress/actress_db_import.dart';
import 'package:fqapp/actress/actress_db_source.dart';
import 'package:fqapp/actress/actress_library_version.dart';
import 'package:fqapp/services/fxp/fxp_package.dart';
import 'package:fqapp/services/fxp/plugin_market_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 段一复现探针转正（2026-12-04 段二）：修复前三例全红——
/// 格式层拒 data 载荷、兼容判定拒 data 条目、市场 install 在
/// 兼容关即回失败。段二落法（用户 08:51＋对表收口）：data
/// 不进通用格式层载荷集，走专用提取 parseFxpDataPackage＋
/// 模块数据通道（DB 走导入路、索引走 K-5 标准落点）。探针 1
/// 按新口径改断言（通用解析仍拒 data 且原因中文、专用提取
/// 通），探针 2/3 原样转正。夹具形态照线上真包头实读
/// （actress_db.exe：单 data 载荷 actress_library_slim.db.gz；
/// actress_index_data.exe：四 data 载荷）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  List<int> dbPkg() => buildFxpPackageBytes(
        pluginId: 'com.fanren.plugin.data.actress_db',
        name: '🔞女优库数据库',
        version: '20261129slim3',
        payloads: [
          (
            type: 'data',
            name: 'actress_library_slim.db.gz',
            // 导入分路按内容嗅探：带 SQLite 魔数才会走 .db 直收路。
            bytes: GZipCodec().encode([
              ...'SQLite format 3\u0000'.codeUnits,
              ...utf8.encode('FAKE-DB'),
            ]),
          ),
        ],
      );

  MarketPluginEntry dbEntry(List<int> bytes) => MarketPluginEntry.fromJson({
        'pluginId': 'com.fanren.plugin.data.actress_db',
        'name': '🔞女优库数据库',
        'version': '20261129slim3',
        'url': 'packages/actress_db.exe',
        'format': 'fxp1',
        'sha256': sha256.convert(bytes).toString(),
        'size': bytes.length,
        'stations': 0,
        'category': '数据库',
        'updatedAt': '2026-12-03',
      })!;

  test('探针1 格式层：通用解析拒 data（中文原因）、专用提取通', () {
    // data 不进 FXPK 通用载荷类型集（规格定版）：通用解析对
    // 纯 data 包仍拒，但拒得明白；数据通道走专用提取。
    expect(
      () => parseFxpPackage(dbPkg()),
      throwsA(isA<FormatException>()
          .having((e) => e.message, 'message', contains('data'))),
    );
    final parsed = parseFxpDataPackage(dbPkg());
    expect(parsed.manifest.pluginId, 'com.fanren.plugin.data.actress_db');
    expect(parsed.manifest.dataFiles, ['actress_library_slim.db.gz']);
  });

  test('探针2 兼容判定：女优库数据库条目应可装', () {
    final entry = dbEntry(dbPkg());
    expect(entry.installable, isTrue, reason: entry.unsupportedReason);
  });

  test('探针3 市场全链：点装数据库包应成功且回读生效', () async {
    SharedPreferences.setMockInitialValues({});
    PluginMarketStore.resetTestHooks();
    final supportDir = await Directory.systemTemp.createTemp('probe_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async =>
          call.method == 'getApplicationSupportDirectory'
              ? supportDir.path
              : null,
    );
    // 导入服务与回读 source 同一本账（假校验器/假版本回读，
    // 与 actress_db_dual_test 同款注入法）：导入落 fakeSource
    // 的 imported 槽，市场装后经 status() 回读必须已激活。
    final importedPath = '${supportDir.path}/imported/actress.db';
    final source = ActressDbSource(
      externalPath: () async => '${supportDir.path}/external/actress.db',
      importedPath: () async => importedPath,
      worksCounter: (_) async => 7,
    );
    PluginMarketStore.actressDbSourceForTest = source;
    PluginMarketStore.actressDbImportServiceForTest =
        ActressDbImportService(
      source: source,
      dbValidator: (_) async => const ActressDbValidation(ok: true, works: 7),
      dbVersionChecker: (_) async => (
        info: const ActressLibraryVersionInfo(
          format: 'actress_library',
          formatVersion: '1',
          coreVersion: '2026.11.27',
          libraryVersion: '20261129slim3',
        ),
        error: null,
      ),
    );
    final bytes = dbPkg();
    PluginMarketStore.downloadBytesForTest = (_) async => bytes;
    addTearDown(() {
      PluginMarketStore.resetTestHooks();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'), null);
    });
    final outcome = await PluginMarketStore.instance.install(dbEntry(bytes));
    expect(outcome.ok, isTrue, reason: outcome.message);
    expect(outcome.addedSites, 7);
    final status = await source.status();
    expect(status.activated, isTrue);
    expect(status.effectivePath, importedPath);
  });
}
