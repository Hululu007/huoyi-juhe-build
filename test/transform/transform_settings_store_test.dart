import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/transform/huoyi_pack.dart';
import 'package:fqapp/services/transform/transform_pack.dart';
import 'package:fqapp/services/transform/transform_settings_store.dart';

/// 设置双账：两包各存各的、互不覆盖、变回去读回自己的值。
void main() {
  late Directory root;
  late TransformSettingsStore store;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('transform_settings_');
    store = TransformSettingsStore(
      supportDirectory: () async => root,
    );
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  test('内置账写值，切火蚁账读不到、火蚁默认值种入', () async {
    await store.write('themeKey', 'builtin');
    expect(await store.read<String>('themeKey'), 'builtin');

    await store.switchTo(huoyiPackManifest.settings);
    expect(store.activeNamespace, 'huoyi');
    // 火蚁账是它自己的：读到的是火蚁出厂默认，不是内置的值。
    expect(await store.read<String>('themeKey'), 'huoyi_neon');
  });

  test('两账互不覆盖：各自写各自的，切回读回', () async {
    await store.write('homeLayoutKey', 'builtin');
    await store.switchTo(huoyiPackManifest.settings);
    await store.write('homeLayoutKey', 'huoyi_win7_desktop');

    await store.switchTo(builtinPackManifest.settings);
    expect(await store.read<String>('homeLayoutKey'), 'builtin');

    final huoyiSnapshot = await store.snapshotOf('huoyi');
    expect(huoyiSnapshot['homeLayoutKey'], 'huoyi_win7_desktop');
  });

  test('账文件落盘在 transform/settings 下按命名空间分文件', () async {
    await store.write('k', 'v');
    await store.switchTo(huoyiPackManifest.settings);
    await store.write('k', 'v2');
    final builtinFile = File('${root.path}/transform/settings/builtin.json');
    final huoyiFile = File('${root.path}/transform/settings/huoyi.json');
    expect(await builtinFile.exists(), isTrue);
    expect(await huoyiFile.exists(), isTrue);
    expect(await builtinFile.readAsString(), contains('"k":"v"'));
    expect(await huoyiFile.readAsString(), contains('"k":"v2"'));
  });
}
