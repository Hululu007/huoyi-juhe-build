// S6 网盘刮削对齐批测试：国产链独立开关、链上三闸（单站
// 超时/总预算/最多打站数）、新落盘字段往返、素人/自拍分
// 型与分类、合并后封面校验、缓存代次失效、TMDB 时长透传。
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/cloud_drive/pan_scrape_adapter.dart';
import 'package:fqapp/cloud_drive/pan_scrape_adapters_impl.dart';
import 'package:fqapp/cloud_drive/pan_scrape_archive.dart';
import 'package:fqapp/cloud_drive/pan_scrape_cache.dart';
import 'package:fqapp/cloud_drive/pan_scrape_identify.dart';
import 'package:fqapp/cloud_drive/pan_scrape_models.dart';
import 'package:fqapp/cloud_drive/pan_scrape_service.dart';
import 'package:fqapp/cloud_drive/pan_scrape_settings.dart';
import 'package:fqapp/tmdb/tmdb_metadata.dart';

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

/// 造一张指定宽度的最小 PNG 头（panImageSizeOf 只读 IHDR）。
List<int> _pngHeader(int width, int height) {
  final bytes = List<int>.filled(33, 0);
  bytes[0] = 0x89;
  bytes[1] = 0x50;
  bytes[2] = 0x4E;
  bytes[3] = 0x47;
  bytes[16] = (width >> 24) & 0xFF;
  bytes[17] = (width >> 16) & 0xFF;
  bytes[18] = (width >> 8) & 0xFF;
  bytes[19] = width & 0xFF;
  bytes[20] = (height >> 24) & 0xFF;
  bytes[21] = (height >> 16) & 0xFF;
  bytes[22] = (height >> 8) & 0xFF;
  bytes[23] = height & 0xFF;
  return bytes;
}

PanScrapeService _service({
  required Map<String, PanScrapeAdapter> adapters,
  PanScrapeSettings? settings,
  PanScrapeDeps? deps,
  int Function()? nowMs,
}) {
  return PanScrapeService(
    settings: settings ?? PanScrapeDefaults.settings,
    adapters: adapters,
    deps: deps,
    cache: PanScrapeMemoryCache(nowMs: nowMs),
    sleeper: (d) async {},
    nowMs: nowMs,
  );
}

void main() {
  group('S6 设置落盘往返', () {
    test('新落盘字段经 toJson/fromJson 不丢', () {
      final custom = PanScrapeDefaults.settings.copyWith(
        guochanChainEnabled: false,
        requestTimeoutSeconds: 12,
        totalBudgetSeconds: 45,
        maxAdaptersPerScrape: 8,
        placeholderMinWidth: 800,
        concurrency: 5,
        cacheTtl: const Duration(days: 7),
        negativeCacheTtl: const Duration(minutes: 60),
        fieldPriority: {
          ...PanScrapeDefaults.settings.fieldPriority,
          'cover': ['javdb', 'dmm'],
        },
      );
      final restored = PanScrapeSettings.fromJson(
        jsonDecode(jsonEncode(custom.toJson())) as Map<String, dynamic>,
        defaults: PanScrapeDefaults.settings,
      );
      expect(restored.guochanChainEnabled, isFalse);
      expect(restored.requestTimeoutSeconds, 12);
      expect(restored.totalBudgetSeconds, 45);
      expect(restored.maxAdaptersPerScrape, 8);
      expect(restored.placeholderMinWidth, 800);
      expect(restored.concurrency, 5);
      expect(restored.cacheTtl, const Duration(days: 7));
      expect(restored.negativeCacheTtl, const Duration(minutes: 60));
      expect(restored.fieldPriority['cover'], ['javdb', 'dmm']);
    });

    test('老存档（无 S6 键）读回：新字段回出厂、新站并入启用集', () {
      final legacy = PanScrapeDefaults.settings.toJson()
        ..remove('guochanChainEnabled')
        ..remove('fieldPriority')
        ..remove('concurrency')
        ..remove('cacheTtlHours');
      legacy['enabledSites'] = ['local', 'javdb'];
      final restored = PanScrapeSettings.fromJson(
        legacy,
        defaults: PanScrapeDefaults.settings,
      );
      expect(restored.guochanChainEnabled, isTrue);
      expect(restored.concurrency, PanScrapeDefaults.settings.concurrency);
      expect(restored.cacheTtl, PanScrapeDefaults.settings.cacheTtl);
      expect(restored.enabledSites, containsAll(['avwiki', 'guochan']));
    });

    test('出厂新链：素人/自拍链在位，国产链补挂标题检索站', () {
      final s = PanScrapeDefaults.settings;
      expect(s.chains['amateur'], [
        'local',
        'mgstage',
        'mywife',
        'javdb',
        'thejavdb',
        'avwiki',
        'dmm',
        'official',
      ]);
      expect(s.chains['zipai'], ['javdb', 'cnmdb', 'madouqu', 'mdtv', 'guochan']);
      expect(
        s.chains['domestic'],
        containsAll(['guochan', 'hdouban', 'lulubar', 'love6', 'mmtv']),
      );
      expect(panScrapeSiteSpecs.containsKey('avwiki'), isTrue);
      expect(panScrapeSiteSpecs.containsKey('guochan'), isTrue);
      expect(
        panScrapeCategories.map((c) => c.id),
        contains('zipai'),
      );
    });
  });

  group('S6 分型与分类', () {
    test('MGStage 数字标签判素人型（横杠形与连写形）', () {
      final a = panIdentify('259LUXU-1234.mp4');
      expect(a.kind, PanScrapeKind.amateur);
      expect(a.code, '259LUXU-1234');
      expect(a.chainKey, 'amateur');
      final b = panIdentify('200gana1234.mp4');
      expect(b.kind, PanScrapeKind.amateur);
      expect(b.code, '200GANA-1234');
    });

    test('素人厂牌前缀番号判素人型', () {
      final id = panIdentify('SIRO-1234.mp4');
      expect(id.kind, PanScrapeKind.amateur);
      expect(id.code, 'SIRO-1234');
    });

    test('渠道序号前缀不误判素人（001HMNF-071 仍走番号）', () {
      final id = panIdentify('001HMNF-071.mp4');
      expect(id.kind, PanScrapeKind.coded);
    });

    test('带「自拍」判自拍型，有番号的按番号优先', () {
      final z = panIdentify('小美自拍日常.mp4');
      expect(z.kind, PanScrapeKind.zipai);
      expect(z.chainKey, 'zipai');
      final coded = panIdentify('SSIS-001 自拍.mp4');
      expect(coded.kind, PanScrapeKind.coded);
    });

    test('新分型分类：素人→素人类、自拍→自拍类', () {
      const meta = PanScrapedMeta(title: 't', cover: 'c');
      expect(panClassify(panIdentify('SIRO-1234.mp4'), meta), 'amateur');
      expect(panClassify(panIdentify('小美自拍日常.mp4'), meta), 'zipai');
    });
  });

  group('S6 国产链独立开关', () {
    test('国产链关：国产型不打任何站；成人链关同样拦', () async {
      final adapter = _FakeAdapter(
        'javdb',
        (_) async => const PanScrapedMeta(title: 't', cover: 'c'),
      );
      final identity = panIdentify('麻豆传媒 MD-001.mp4');
      expect(identity.kind, PanScrapeKind.domestic);
      final off = await _service(
        adapters: {'javdb': adapter},
        settings: PanScrapeDefaults.settings.copyWith(
          guochanChainEnabled: false,
        ),
      ).scrape(identity, itemKey: 'k1');
      expect(off.meta, isNull);
      expect(adapter.calls, 0);
      final on = await _service(
        adapters: {'javdb': adapter},
      ).scrape(identity, itemKey: 'k2');
      expect(on.meta, isNotNull);
      expect(adapter.calls, 1);
    });
  });

  group('S6 链上三闸', () {
    PanScrapeIdentity coded() => panIdentify('SSIS-001.mp4');

    test('最多打站数：链长 3、上限 2，第三站不打', () async {
      PanScrapeAdapter nullAdapter(String id) =>
          _FakeAdapter(id, (_) async => null);
      final a = nullAdapter('local');
      final b = nullAdapter('javdb');
      final c = nullAdapter('dmm');
      final outcome = await _service(
        adapters: {'local': a, 'javdb': b, 'dmm': c},
        settings: PanScrapeDefaults.settings.copyWith(maxAdaptersPerScrape: 2),
      ).scrape(coded(), itemKey: 'cap');
      expect(outcome.visitedSites, ['local', 'javdb']);
      expect((c as _FakeAdapter).calls, 0);
    });

    test('总预算：时钟跳过预算后停链', () async {
      var now = 1000000;
      PanScrapeAdapter nullAdapter(String id) =>
          _FakeAdapter(id, (_) async => null);
      final outcome = await _service(
        adapters: {
          'local': nullAdapter('local'),
          'javdb': nullAdapter('javdb'),
          'dmm': nullAdapter('dmm'),
        },
        settings: PanScrapeDefaults.settings.copyWith(totalBudgetSeconds: 45),
        nowMs: () => now += 30000,
      ).scrape(coded(), itemKey: 'budget');
      // 起始取一次时刻、每站前查一次：第二站前已过 60 秒
      // （>45 秒预算），链停在第一站后。
      expect(outcome.visitedSites.length, lessThan(3));
    });

    test('单站超时：慢站按抛错处理、链继续走下一站', () async {
      final slow = _FakeAdapter(
        'local',
        (_) => Future<PanScrapedMeta?>.delayed(
          const Duration(seconds: 3),
          () => const PanScrapedMeta(title: 'slow', cover: 'c'),
        ),
      );
      final fast = _FakeAdapter(
        'javdb',
        (_) async => const PanScrapedMeta(title: 'fast', cover: 'c2'),
      );
      final outcome = await _service(
        adapters: {'local': slow, 'javdb': fast},
        settings: PanScrapeDefaults.settings.copyWith(
          requestTimeoutSeconds: 1,
        ),
      ).scrape(coded(), itemKey: 'timeout');
      expect(outcome.meta?.title, 'fast');
      expect(outcome.chainErrored, isTrue);
    });
  });

  group('S6 合并后封面校验', () {
    PanScrapeIdentity coded() => panIdentify('SSIS-001.mp4');

    test('占位地址封面被换成已收集结果里的下一张真图', () async {
      // 链序 javdb→local：javdb 先给占位封面（无标题、不
      // 刮成），local 再给标题＋真图；合并封面按优先级取
      // javdb 的占位图——校验应把它换成 local 的真图。
      final settings = PanScrapeDefaults.settings.copyWith(
        chains: {
          ...PanScrapeDefaults.settings.chains,
          'coded': ['javdb', 'local'],
        },
      );
      final outcome = await _service(
        adapters: {
          'javdb': _FakeAdapter(
            'javdb',
            (_) async => const PanScrapedMeta(
              cover: 'https://pics.example/nowprinting.jpg',
            ),
          ),
          'local': _FakeAdapter(
            'local',
            (_) async => const PanScrapedMeta(
              title: 't',
              cover: 'https://img.example/real.jpg',
            ),
          ),
        },
        settings: settings,
        deps: PanScrapeDeps(
          httpBytes: (_) async => _pngHeader(1200, 800),
        ),
      ).scrape(coded(), itemKey: 'cover1');
      expect(outcome.meta?.cover, 'https://img.example/real.jpg');
      expect(outcome.meta?.fieldSources['cover'], 'local');
      expect(outcome.complete, isTrue);
    });

    test('小图封面（探宽不足）被清，刮成门槛不过', () async {
      final outcome = await _service(
        adapters: {
          'local': _FakeAdapter(
            'local',
            (_) async => const PanScrapedMeta(
              title: 't',
              cover: 'https://img.example/small.jpg',
              poster: 'https://img.example/small.jpg',
            ),
          ),
        },
        deps: PanScrapeDeps(httpBytes: (_) async => _pngHeader(320, 240)),
      ).scrape(coded(), itemKey: 'cover2');
      expect(outcome.meta?.cover, isEmpty);
      expect(outcome.meta?.poster, isEmpty);
      expect(outcome.complete, isFalse);
    });

    test('探不到尺寸不误杀（网络失败按未知放行）', () async {
      final outcome = await _service(
        adapters: {
          'local': _FakeAdapter(
            'local',
            (_) async => const PanScrapedMeta(
              title: 't',
              cover: 'https://img.example/encrypted.jpg',
            ),
          ),
        },
        deps: PanScrapeDeps(
          httpBytes: (_) async => throw StateError('net down'),
        ),
      ).scrape(coded(), itemKey: 'cover3');
      expect(outcome.meta?.cover, 'https://img.example/encrypted.jpg');
      expect(outcome.complete, isTrue);
    });
  });

  group('S6 缓存代次失效', () {
    test('纯函数：伪作品删、成人保留、无证据电视剧删、错配年份清', () {
      final input = <String, PanScrapeCacheRecord>{
        'pseudo': const PanScrapeCacheRecord(
          atMs: 100,
          identityKey: 'film:movie|2020|',
          fileName: '电影',
          meta: PanScrapedMeta(title: '某电影'),
        ),
        'adult': const PanScrapeCacheRecord(
          atMs: 100,
          identityKey: 'code:SSIS-001',
          fileName: 'SSIS-001.mp4',
          meta: PanScrapedMeta(title: '作品'),
          categoryId: 'coded',
        ),
        'defaultTv': const PanScrapeCacheRecord(
          atMs: 100,
          identityKey: 'film:某剧|2021|',
          fileName: '某剧.mp4',
          meta: PanScrapedMeta(title: '某剧', releaseDate: '2021'),
          categoryId: 'tv',
        ),
        'tvWithEvidence': const PanScrapeCacheRecord(
          atMs: 100,
          identityKey: 'film:某剧|2021|1',
          fileName: '某剧 S01.mp4',
          meta: PanScrapedMeta(title: '某剧', releaseDate: '2021'),
          categoryId: 'tv',
        ),
        'wrongYear': const PanScrapeCacheRecord(
          atMs: 100,
          identityKey: 'film:甲片|1999|',
          fileName: '甲片.mp4',
          meta: PanScrapedMeta(title: '乙片', releaseDate: '1999'),
          categoryId: 'movie',
        ),
      };
      final (survivors, result) = panApplyScrapeInvalidation(input);
      expect(survivors.keys, containsAll(['adult', 'tvWithEvidence', 'wrongYear']));
      expect(survivors.containsKey('pseudo'), isFalse);
      expect(survivors.containsKey('defaultTv'), isFalse);
      expect(result.deletedPseudoWorks, 1);
      expect(result.deletedDefaultTv, 1);
      expect(result.fieldCleansed, 1);
      expect(survivors['wrongYear']!.meta!.releaseDate, isEmpty);
      expect(survivors['wrongYear']!.atMs, 0);
      expect(survivors['adult']!.meta!.title, '作品');
    });

    test('Prefs 缓存：旧信封（无代次）加载即失效并以新代次落盘', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        PanScrapePrefsCache.storageKey,
        jsonEncode({
          'items': {
            'pseudo': const PanScrapeCacheRecord(
              atMs: 100,
              identityKey: 'film:movie|2020|',
              fileName: '高清有码',
              meta: PanScrapedMeta(title: '伪作品'),
            ).toJson(),
            'adult': const PanScrapeCacheRecord(
              atMs: 100,
              identityKey: 'code:SSIS-001',
              fileName: 'SSIS-001.mp4',
              meta: PanScrapedMeta(title: '作品'),
            ).toJson(),
          },
        }),
      );
      final cache = PanScrapePrefsCache(
        prefsProvider: () async => prefs,
        nowMs: () => 1000,
      );
      final all = await cache.allRecords();
      expect(all.containsKey('pseudo'), isFalse);
      expect(all.containsKey('adult'), isTrue);
      final raw = jsonDecode(prefs.getString(PanScrapePrefsCache.storageKey)!)
          as Map<String, dynamic>;
      expect(raw['generation'], panScrapeCacheGeneration);
    });
  });

  group('S6 TMDB 时长透传', () {
    test('PanTmdbAdapter 把 runtime 带进 durationMinutes', () async {
      final adapter = PanTmdbAdapter();
      final meta = await adapter.fetch(
        PanScrapeContext(
          identity: panIdentify('某电影 2021.mp4'),
          settings: PanScrapeDefaults.settings,
          deps: PanScrapeDeps(
            tmdbFetch: ({required title, year, typeHint}) async =>
                const TmdbMetadata(
                  tmdbId: 42,
                  title: '某电影',
                  runtime: 118,
                ),
          ),
        ),
      );
      expect(meta?.durationMinutes, 118);
    });
  });
}
