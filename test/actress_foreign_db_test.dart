// 外来库适配回归（2026-12-05 接手批 HANDOFF_FOREIGN_DB）。
// 只测纯逻辑：自家库不被接管、两个外来指纹各命中一次、认不出时报
// 实际表名、女优名提取、域名输入校验。库内读写（分类/分页/换域名）
// 走真库冒烟，见 test/foreign_db_smoke_test.dart。

import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/actress/actress_foreign_db.dart';

void main() {
  group('自家库判定优先', () {
    test('合并库/瘦身库（有 schema_meta）不被外来适配接管', () {
      final tables = {
        'schema_meta': ['key', 'value'],
        'videos': ['vod_id', 'title', 'pic_url', 'category', 'tags'],
        'actresses': ['cate_id', 'name', 'avatar', 'sex'],
      };
      expect(looksLikeOwnLibrary(tables), isTrue);
      expect(matchForeignLibrary(tables), isNull);
    });

    test('自家 videos 列（title+pic_url）也算自家，不走外来', () {
      final tables = {
        'videos': ['vod_id', 'title', 'pic_url', 'category'],
      };
      expect(looksLikeOwnLibrary(tables), isTrue);
      expect(matchForeignLibrary(tables), isNull);
    });
  });

  group('外来指纹', () {
    test('丽影族（苹果CMS 六列）命中，映射与去重标记正确', () {
      final tables = {
        'videos': [
          'vod_id',
          'vod_name',
          'vod_pic',
          'vod_remarks',
          'type_name',
          'vod_play_url',
        ],
      };
      final probe = matchForeignLibrary(tables);
      expect(probe, isNotNull);
      expect(probe!.format, ForeignLibraryFormat.appleCmsVideos);
      expect(probe.map.table, 'videos');
      expect(probe.map.title, 'vod_name');
      expect(probe.map.cover, 'vod_pic');
      expect(probe.map.playUrl, 'vod_play_url');
      expect(probe.map.code, 'vod_id');
      expect(probe.map.category, 'type_name');
      expect(probe.remarkColumn, 'vod_remarks');
      // 丽影族一行一作品，不能去重（同番号多部片是正常的）。
      expect(probe.dedupePerWork, isFalse);
      expect(probe.actressFromText, isTrue);
    });

    test('爬虫成果库（results）命中，按作品去重', () {
      final tables = {
        'results': [
          'id',
          'url',
          'title',
          'clean_title',
          'fanhao',
          'main_cate',
          'sub_cate',
          'magnet_list',
          'video_url',
          'is_youma',
          'time',
        ],
        'tasks': ['id', 'url', 'status'],
      };
      final probe = matchForeignLibrary(tables);
      expect(probe, isNotNull);
      expect(probe!.format, ForeignLibraryFormat.resultsCrawler);
      expect(probe.map.title, 'clean_title');
      expect(probe.map.playUrl, 'video_url');
      expect(probe.map.code, 'fanhao');
      expect(probe.map.category, 'main_cate');
      expect(probe.magnetColumn, 'magnet_list');
      expect(probe.dedupePerWork, isTrue);
    });

    test('认不出的库把实际表名报出来', () {
      final tables = {
        'dump_a': ['x'],
        'dump_b': ['y'],
      };
      expect(matchForeignLibrary(tables), isNull);
      final text = describeForeignTables(tables);
      expect(text, contains('dump_a'));
      expect(text, contains('dump_b'));
    });
  });

  group('女优名提取（三方关联）', () {
    test('标题末段「- 名字」认出来', () {
      expect(
        actressNameFromTitle('PMP-216 コスプレみるきぃ 性交 CHIZURU - Chizuru'),
        'Chizuru',
      );
      expect(actressNameFromTitle('TW-02695 バンコク Vol.8 - Linda'), 'Linda');
      expect(actressNameFromTitle('001HMNF-071 世界弹丸 我们的性交和胸部 NONOKA'), isNull);
    });

    test('分类名「XX专辑」认出来', () {
      expect(actressNameFromCategory('琴乃专辑'), '琴乃');
      expect(actressNameFromCategory('综合合集'), isNull);
      expect(actressNameFromCategory('素人专辑'), isNull);
      expect(actressNameFromCategory('HD高清'), isNull);
      expect(actressNameFromCategory('2024专辑'), isNull);
    });
  });

  group('换域名的输入口径', () {
    test('去掉协议与路径，只留域名', () {
      expect(normalizeHost('https://V.Hersav.me/abc/def'), 'v.hersav.me');
      expect(normalizeHost('  v.hersav.me:443/x '), 'v.hersav.me');
    });

    test('非法输入给中文原因', () {
      expect(validateHostInput(''), isNotNull);
      expect(validateHostInput('没有点'), isNotNull);
      expect(validateHostInput('v hersav me'), isNotNull);
      expect(validateHostInput('v.hersav.me'), isNull);
    });
  });
}
