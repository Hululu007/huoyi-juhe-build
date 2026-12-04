// 网盘刮削「已刮条目过段时间被自动重刮」四端同修回归
// （2026-12-04 用户报）：
// 1. 正记录不再按 30 天 TTL 过期——刮过就算数，隔再久
//    打开也直接认记录、不再打站点；
// 2. 容量淘汰不先动已归档（进了媒体库）的正记录：负记
//    录先走、未归档正记录其次，归档记录最后才淘汰。
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/cloud_drive/pan_scrape_adapter.dart';
import 'package:fqapp/cloud_drive/pan_scrape_cache.dart';
import 'package:fqapp/cloud_drive/pan_scrape_identify.dart';
import 'package:fqapp/cloud_drive/pan_scrape_models.dart';
import 'package:fqapp/cloud_drive/pan_scrape_service.dart';
import 'package:fqapp/cloud_drive/pan_scrape_settings.dart';

class _FakeAdapter extends PanScrapeAdapter {
  _FakeAdapter(this._id, this._handler);
  final String _id;
  final Future<PanScrapedMeta?> Function(PanScrapeContext ctx) _handler;
  int calls = 0;

  @override
  PanScrapeSiteSpec get spec => panScrapeSiteSpecs[_id]!;

  @override
  Future<PanScrapedMeta?> fetch(PanScrapeContext ctx) {
    calls++;
    return _handler(ctx);
  }
}

PanScrapedMeta _meta() => PanScrapedMeta(
  title: 't',
  cover: 'c',
  poster: 'c',
  stills: const [],
  rating: '',
  overview: '',
  sourceSite: 'local',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('正记录：隔 365 天再刮仍认缓存、不打站点', () async {
    var now = 1000000000;
    final local = _FakeAdapter('local', (_) async => _meta());
    final cache = PanScrapeMemoryCache(nowMs: () => now);
    final service = PanScrapeService(
      settings: PanScrapeDefaults.settings,
      adapters: {'local': local},
      cache: cache,
      sleeper: (d) async {},
      nowMs: () => now,
    );
    final id = panIdentify('SSIS-001 x.mkv');

    final first = await service.scrape(id, itemKey: 'k1');
    expect(first.fromCache, isFalse);
    expect(local.calls, 1);

    now += const Duration(days: 365).inMilliseconds;
    final second = await service.scrape(id, itemKey: 'k1');
    expect(second.fromCache, isTrue, reason: '正记录不许按龄过期');
    expect(local.calls, 1, reason: '不许再打站点重刮');
  });

  test('容量淘汰：负记录与未归档先走，已归档正记录保住', () async {
    SharedPreferences.setMockInitialValues({});
    var now = 0;
    final cache = PanScrapePrefsCache(maxEntries: 3, nowMs: () => ++now);

    // 最旧的一条是已归档正记录（进了媒体库的条目）。
    await cache.put('archived', 'code:AAA-001', _meta());
    await cache.markArchived('archived', 'jav');
    await cache.put('neg', 'code:BBB-002', null);
    await cache.put('plain', 'code:CCC-003', _meta());
    expect(await cache.byItem('archived'), isNotNull);

    // 第 4 条挤进来：该走的是负记录，不是归档记录。
    await cache.put('new1', 'code:DDD-004', _meta());
    expect(await cache.byItem('neg'), isNull);
    expect(await cache.byItem('archived'), isNotNull);

    // 再挤一条：未归档正记录先走，归档记录仍在。
    await cache.put('new2', 'code:EEE-005', _meta());
    expect(await cache.byItem('plain'), isNull);
    expect(await cache.byItem('archived'), isNotNull);
    expect((await cache.allRecords()).length, 3);
  });

  test('容量无限（出厂默认）：放多少条都不淘汰', () async {
    SharedPreferences.setMockInitialValues({});
    var now = 0;
    // 不传 maxEntries = 出厂默认（不限）；设置档同口径。
    expect(PanScrapeDefaults.settings.maxCacheEntries, 0);
    final cache = PanScrapePrefsCache(nowMs: () => ++now);
    for (var i = 0; i < 50; i++) {
      await cache.put('k$i', 'code:XX-$i', i.isEven ? _meta() : null);
    }
    expect((await cache.allRecords()).length, 50);
    expect(await cache.byItem('k0'), isNotNull);
    expect(await cache.byItem('k49'), isNotNull);
  });
}
