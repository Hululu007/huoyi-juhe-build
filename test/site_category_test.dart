import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/services/site_category.dart';
import 'package:fqapp/services/site_library.dart';

/// 内置站自动分类（2026-11-28 用户令「639 站点列表分类」）验收：
/// 判定规则逐项 + 拿包内真名单 roster.json 全量对账——各类计数
/// 之和必须等于名单总数，一站不丢、一站不重，类内保持名单
/// 原序（sort 升序）。2026-12-03 影视内置站摘除后名单剩 255 站，
/// 最大类（小说 86、成人影视 85）不再超过二级拆分门槛 100。
void main() {
  group('siteCategoryOf 判定规则', () {
    test('video 按成人标记拆影视 / 成人影视', () {
      expect(
        siteCategoryOf(zone: 'video', adult: false),
        SiteCategory.film,
      );
      expect(
        siteCategoryOf(zone: 'video', adult: true),
        SiteCategory.adultFilm,
      );
    });

    test('novel / comic / audio 同样按成人标记拆', () {
      expect(siteCategoryOf(zone: 'novel', adult: false), SiteCategory.novel);
      expect(
        siteCategoryOf(zone: 'novel', adult: true),
        SiteCategory.adultNovel,
      );
      expect(siteCategoryOf(zone: 'comic', adult: false), SiteCategory.comic);
      expect(
        siteCategoryOf(zone: 'comic', adult: true),
        SiteCategory.adultComic,
      );
      expect(siteCategoryOf(zone: 'audio', adult: false), SiteCategory.audio);
      expect(
        siteCategoryOf(zone: 'audio', adult: true),
        SiteCategory.adultAudio,
      );
    });

    test('drama 恒短剧、live 恒直播、未知分区落其他', () {
      expect(siteCategoryOf(zone: 'drama', adult: false), SiteCategory.drama);
      expect(siteCategoryOf(zone: 'drama', adult: true), SiteCategory.drama);
      expect(siteCategoryOf(zone: 'live', adult: true), SiteCategory.live);
      expect(siteCategoryOf(zone: 'live', adult: false), SiteCategory.live);
      expect(siteCategoryOf(zone: 'weird', adult: false), SiteCategory.other);
      expect(siteCategoryOf(zone: '', adult: false), SiteCategory.other);
    });
  });

  group('siteKindLabel / 分组纯函数', () {
    test('来源形态显示名', () {
      expect(siteKindLabel('pyImport'), 'Python 站');
      expect(siteKindLabel('jarImport'), 'Jar 站');
      expect(siteKindLabel('legadoImport'), '书源站');
      expect(siteKindLabel('nativeGate'), '原生站');
      expect(siteKindLabel('liveM3u'), '直播源');
      expect(siteKindLabel('livePlatform'), '直播平台');
      expect(siteKindLabel('???'), '其他来源');
    });

    test('分组保持原序、空类不出段、每项恰好一段', () {
      final items = ['a', 'b', 'c', 'd'];
      final meta = {
        'a': (zone: 'video', adult: false, kind: 'pyImport'),
        'b': (zone: 'video', adult: true, kind: 'jarImport'),
        'c': (zone: 'novel', adult: false, kind: 'legadoImport'),
        'd': (zone: 'video', adult: false, kind: 'jarImport'),
      };
      final sections = groupStationsByCategory(items, (item) => meta[item]!);
      expect(
        sections.map((s) => s.category),
        [SiteCategory.film, SiteCategory.adultFilm, SiteCategory.novel],
      );
      // 影视段内 a 在 d 前（输入原序不乱）。
      expect(sections.first.items, ['a', 'd']);
      expect(sections.fold<int>(0, (sum, s) => sum + s.count), items.length);
    });

    test('按来源分组：段序按定稿顺序、未知 kind 落最后', () {
      final items = ['x', 'y', 'z', 'w'];
      final kind = {
        'x': 'legadoImport',
        'y': 'pyImport',
        'z': 'weird',
        'w': 'pyImport',
      };
      final sections = groupStationsByKind(items, (item) => kind[item]!);
      expect(sections.map((s) => s.kind), [
        'pyImport',
        'legadoImport',
        'weird',
      ]);
      expect(sections.first.items, ['y', 'w']);
      expect(sections.last.label, '其他来源');
    });
  });

  group('包内真名单 255 全量对账', () {
    final rosterText = File(
      'assets/site_library/roster.json',
    ).readAsStringSync();
    final roster = parseSiteLibraryRoster(rosterText);

    test('名单总数 255（与站点库 stations 表逐行复核一致）', () {
      expect(roster.length, 255);
      // 名单原始 JSON 的 stations 数组同样是 255 行。
      final decoded = jsonDecode(rosterText) as Map<String, dynamic>;
      expect((decoded['stations'] as List).length, 255);
    });

    test('各类计数定稿：和为 255、不丢不重、其他类为空', () {
      final sections = groupStationsByCategory(
        roster,
        siteCategoryMetaOfRoster,
      );
      final counts = {
        for (final section in sections) section.category: section.count,
      };
      // film 3 / adultFilm 85 是短剧路由 backing 行在分类口径下
      // 的落点（zone 仍记 video），不是影视站残留——影视站已摘净，
      // 证据见 bundled_roster_fallback_test 的短剧判据逐行断言。
      expect(counts, {
        SiteCategory.film: 3,
        SiteCategory.adultFilm: 85,
        SiteCategory.drama: 17,
        SiteCategory.novel: 86,
        SiteCategory.adultNovel: 14,
        SiteCategory.comic: 12,
        SiteCategory.adultComic: 4,
        SiteCategory.audio: 6,
        SiteCategory.adultAudio: 2,
        SiteCategory.live: 26,
      });
      // 其他类为空：没有一站归不进（counts 里根本没有 other 段）。
      expect(counts.containsKey(SiteCategory.other), isFalse);
      // 总和对账 + 不重：分组是划分，段内条目按对象 identity 计数
      // 恰好覆盖全名单。
      expect(counts.values.fold<int>(0, (a, b) => a + b), 255);
      final seen = <SiteLibraryRosterEntry>{};
      for (final section in sections) {
        for (final entry in section.items) {
          expect(seen.add(entry), isTrue, reason: entry.id);
        }
      }
      expect(seen.length, 255);
    });

    test('类内保持名单原序（sort 升序）', () {
      final sections = groupStationsByCategory(
        roster,
        siteCategoryMetaOfRoster,
      );
      for (final section in sections) {
        final sorts = [for (final entry in section.items) entry.sort];
        final sorted = [...sorts]..sort();
        expect(sorts, sorted, reason: section.category.label);
      }
    });

    test('摘除后无一类超过拆分门槛：成人影视 85 不拆分、构成复核', () {
      final sections = groupStationsByCategory(
        roster,
        siteCategoryMetaOfRoster,
      );
      final adultFilm = sections.singleWhere(
        (s) => s.category == SiteCategory.adultFilm,
      );
      expect(adultFilm.count, 85);
      expect(
        adultFilm.count,
        lessThanOrEqualTo(siteCategoryKindSplitThreshold),
      );
      // 构成仍可按来源形态复核（短剧路由 backing 行的 kind 分布）。
      final kindSections = groupStationsByKind(
        adultFilm.items,
        (entry) => entry.kind,
      );
      expect(
        {for (final s in kindSections) s.kind: s.count},
        {
          'pyImport': 47,
          'jarImport': 32,
          'legadoImport': 3,
          'nativeGate': 3,
        },
      );
      // 其余各类都不超过门槛，不拆分。
      for (final section in sections) {
        expect(
          section.count,
          lessThanOrEqualTo(siteCategoryKindSplitThreshold),
          reason: section.category.label,
        );
      }
    });

    test('构成复核：按 kind 与按 zone 两条轴各自和为 255', () {
      final byKind = groupStationsByKind(roster, (entry) => entry.kind);
      expect(
        {for (final s in byKind) s.kind: s.count},
        {
          'pyImport': 48,
          'legadoImport': 95,
          'jarImport': 35,
          'nativeGate': 51,
          'livePlatform': 3,
          'liveM3u': 23,
        },
      );
      final zoneCounts = <String, int>{};
      for (final entry in roster) {
        zoneCounts[entry.zone] = (zoneCounts[entry.zone] ?? 0) + 1;
      }
      expect(zoneCounts, {
        'video': 88,
        'novel': 100,
        'comic': 16,
        'audio': 8,
        'live': 26,
        'drama': 17,
      });
    });
  });
}
