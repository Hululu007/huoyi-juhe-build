import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fqapp/services/cultivation.dart';
import 'package:fqapp/services/drama_site_content.dart';
import 'package:fqapp/services/reading_zone_sites.dart';
import 'package:fqapp/services/source_registry.dart';
import 'package:fqapp/services/zone_source_gate.dart';
import 'package:fqapp/widgets/site_grid_dialog.dart';

/// 小说 / 听书区站表组表测试（2026-12-02）：钉住「各有各的源都在
/// 各自区域显示站点列表」——
/// - 小说区站表 = 多源合并默认项 + 小说核心站全集（含成人小说站）
///   + 小说导入源；听书区同理；
/// - 跨区源（听书站进小说表、小说站进听书表、视频/漫画站）不串入；
/// - 成人核心站按境界分档锁过滤（与影视区同一把锁）：锁临时关闭
///   时全数在表、锁生效时未解锁的不出现；导入成人源不受境界控制；
/// - 被站源管理关掉的核心站不进表；
/// - 当前源持久化一区一把、互不干扰，选「多源合并」等价清键。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late bool wasDisabled;

  setUp(() {
    wasDisabled = cultivationAdultTierGateDisabledForTesting;
    cultivationAdultTierGateDisabledForTesting = true;
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    cultivationAdultTierGateDisabledForTesting = wasDisabled;
  });

  SourceEntry entry({
    required String id,
    String name = '',
    SourceKind kind = SourceKind.legadoImport,
    String type = 'novel',
    bool enabled = true,
    Map<String, dynamic> extra = const {},
  }) => SourceEntry(
    id: id,
    name: name.isEmpty ? id : name,
    kind: kind,
    enabled: enabled,
    extra: {'contentType': type, ...extra},
  );

  List<String> idsOf(List<SiteGridEntry> entries) => [
    for (final entry in entries) entry.id,
  ];

  group('readingZoneSiteEntries 小说区', () {
    test('默认项打头 + 核心小说站全集（含 12 个成人站）', () {
      final entries = readingZoneSiteEntries(ReadingZone.novel, const [], 0);
      final ids = idsOf(entries);
      expect(ids.first, readingZoneMergedSiteId);
      // 核心小说站 14 个全在（含成人站：锁临时关闭时不硬藏）。
      for (final id in [
        '1000novel', '69story', 'aabook', 'buliang', 'canovel', 'cheniyo',
        'cjg', 'h528', 'hwg4', 'jywx2', 'lbwen', 'ssxxs', 'ylxs', 'yinse',
      ]) {
        expect(ids, contains(id), reason: '小说核心站 $id 应在小说区站表');
      }
      expect(ids.length, 1 + 14);
    });

    test('成人核心站进成人小说组、普通站进小说组', () {
      final entries = readingZoneSiteEntries(ReadingZone.novel, const [], 0);
      SiteGridGroup groupOf(String id) =>
          entries.firstWhere((entry) => entry.id == id).group;
      expect(groupOf('aabook'), SiteGridGroup.novel);
      expect(groupOf('ylxs'), SiteGridGroup.novel);
      expect(groupOf('yinse'), SiteGridGroup.adultNovel);
      expect(groupOf('1000novel'), SiteGridGroup.adultNovel);
      // 核心站都在内置区。
      expect(
        entries.firstWhere((entry) => entry.id == 'aabook').zone,
        SiteGridZone.builtin,
      );
    });

    test('听书/漫画/视频核心站不串入小说表', () {
      final ids = idsOf(
        readingZoneSiteEntries(ReadingZone.novel, const [], 0),
      );
      for (final id in [
        'tingyou', 'hsvoice31', 'hysxs', 'ximalaya', 'hongguo', 'shuyinfm',
        'kuaikan', 'tencent', 'modu18',
      ]) {
        expect(ids, isNot(contains(id)), reason: '$id 不该进小说区站表');
      }
    });

    test('小说导入源进导入区，听书导入源不串入', () {
      final entries = readingZoneSiteEntries(ReadingZone.novel, [
        entry(id: 'my-novel', type: 'novel'),
        entry(id: 'my-audio', type: 'audio'),
        entry(id: 'my-video', kind: SourceKind.pyImport, type: 'video'),
        entry(id: 'my-adult-novel', name: '🔞深夜书屋', type: 'novel'),
      ], 0);
      final ids = idsOf(entries);
      expect(ids, contains('my-novel'));
      expect(ids, contains('my-adult-novel'));
      expect(ids, isNot(contains('my-audio')));
      expect(ids, isNot(contains('my-video')));
      final imported = entries.firstWhere((e) => e.id == 'my-novel');
      expect(imported.zone, SiteGridZone.import);
      expect(imported.group, SiteGridGroup.novel);
      final adult = entries.firstWhere((e) => e.id == 'my-adult-novel');
      expect(adult.group, SiteGridGroup.adultNovel);
    });
  });

  group('readingZoneSiteEntries 听书区', () {
    test('核心听书站全集（含 4 个成人站），分组正确', () {
      final entries = readingZoneSiteEntries(ReadingZone.audio, const [], 0);
      final ids = idsOf(entries);
      expect(ids.first, readingZoneMergedSiteId);
      for (final id in [
        'tingyou', 'hsvoice31', 'hysxs', 'ximalaya', 'hongguo', 'shuyinfm',
        'tingshuwang', 'lrts', 'bilibili', 'yuntu', 'bookan', 'asmrmoon',
        'asmrhoney',
      ]) {
        expect(ids, contains(id), reason: '听书核心站 $id 应在听书区站表');
      }
      expect(ids.length, 1 + 13);
      SiteGridGroup groupOf(String id) =>
          entries.firstWhere((entry) => entry.id == id).group;
      expect(groupOf('ximalaya'), SiteGridGroup.audio);
      expect(groupOf('tingshuwang'), SiteGridGroup.audio);
      expect(groupOf('hsvoice31'), SiteGridGroup.adultAudio);
      expect(groupOf('hysxs'), SiteGridGroup.adultAudio);
      expect(groupOf('asmrmoon'), SiteGridGroup.adultAudio);
      expect(groupOf('asmrhoney'), SiteGridGroup.adultAudio);
    });

    test('小说核心站不串入听书表；music 导入源归听书', () {
      final entries = readingZoneSiteEntries(ReadingZone.audio, [
        entry(id: 'my-music', type: 'music'),
        entry(id: 'my-novel', type: 'novel'),
      ], 0);
      final ids = idsOf(entries);
      expect(ids, contains('my-music'));
      expect(ids, isNot(contains('my-novel')));
      expect(ids, isNot(contains('aabook')));
      expect(ids, isNot(contains('yinse')));
    });
  });

  group('成人分档锁（与影视区同一把锁）', () {
    test('锁生效 + 修为 0：高档成人核心站不进表，低档与普通站照常', () {
      cultivationAdultTierGateDisabledForTesting = false;
      final novelIds = idsOf(
        readingZoneSiteEntries(ReadingZone.novel, const [], 0),
      );
      expect(novelIds, contains('aabook'));
      expect(novelIds, contains('1000novel')); // 第 1 档，门槛 0
      expect(novelIds, isNot(contains('yinse'))); // 第 2 档，门槛 3000
      final audioIds = idsOf(
        readingZoneSiteEntries(ReadingZone.audio, const [], 0),
      );
      expect(audioIds, contains('ximalaya'));
      expect(audioIds, contains('tingshuwang')); // 新补普通站恒可见
      // hsvoice31/hysxs 现居第 3 档（门槛 8000；2026-12-02 名单
      // 31→38 站后由第 4 档降档，名单相对公式的固有结果）。
      expect(audioIds, isNot(contains('hsvoice31')));
      expect(audioIds, isNot(contains('hysxs')));
      expect(audioIds, isNot(contains('asmrmoon'))); // 第 4 档
      expect(audioIds, isNot(contains('asmrhoney'))); // 第 4 档
    });

    test('锁生效 + 修为拉满：成人核心站全数回表', () {
      cultivationAdultTierGateDisabledForTesting = false;
      final audioIds = idsOf(
        readingZoneSiteEntries(ReadingZone.audio, const [], 15000),
      );
      expect(audioIds, contains('hsvoice31'));
      expect(audioIds, contains('hysxs'));
      expect(audioIds, contains('asmrmoon'));
      expect(audioIds, contains('asmrhoney'));
    });

    test('导入成人源不受境界控制：锁生效 + 修为 0 也在表', () {
      cultivationAdultTierGateDisabledForTesting = false;
      final entries = readingZoneSiteEntries(ReadingZone.novel, [
        entry(id: 'imp-adult', name: '🔞导入成人书', type: 'novel'),
      ], 0);
      expect(idsOf(entries), contains('imp-adult'));
    });
  });

  group('站源管理开关与去重', () {
    test('被关掉的核心站不进表（注入判定）', () {
      final entries = readingZoneSiteEntries(
        ReadingZone.novel,
        const [],
        0,
        isBuiltinEnabled: (id) => id != 'aabook',
      );
      final ids = idsOf(entries);
      expect(ids, isNot(contains('aabook')));
      expect(ids, contains('ylxs'));
    });

    test('登记行与核心站撞 id 只出一行（核心优先）', () {
      final entries = readingZoneSiteEntries(ReadingZone.novel, [
        entry(id: 'aabook', type: 'novel'),
      ], 0);
      expect(idsOf(entries).where((id) => id == 'aabook').length, 1);
      expect(
        entries.firstWhere((e) => e.id == 'aabook').zone,
        SiteGridZone.builtin,
      );
    });
  });

  group('当前源持久化', () {
    test('一区一把、互不干扰；选多源合并等价清键', () async {
      await saveReadingZoneSiteId(ReadingZone.novel, 'yinse');
      await saveReadingZoneSiteId(ReadingZone.audio, 'hsvoice31');
      expect(await savedReadingZoneSiteId(ReadingZone.novel), 'yinse');
      expect(await savedReadingZoneSiteId(ReadingZone.audio), 'hsvoice31');

      await saveReadingZoneSiteId(ReadingZone.novel, readingZoneMergedSiteId);
      expect(await savedReadingZoneSiteId(ReadingZone.novel), isNull);
      expect(await savedReadingZoneSiteId(ReadingZone.audio), 'hsvoice31');

      await saveReadingZoneSiteId(ReadingZone.audio, null);
      expect(await savedReadingZoneSiteId(ReadingZone.audio), isNull);
    });

    test('没存过时回 null（默认合并态）', () async {
      expect(await savedReadingZoneSiteId(ReadingZone.novel), isNull);
      expect(await savedReadingZoneSiteId(ReadingZone.audio), isNull);
    });

    test('核心站表与组表口径一致：组表只用登记类型判区', () {
      // 防回归：组表的小说核心站集合必须恰好等于登记类型为 novel
      // 的核心站集合，不多不少。
      final expected = {
        for (final id in coreReadingSiteIds)
          if (coreReadingKinds[id] == 'novel') id,
      };
      final entries = readingZoneSiteEntries(ReadingZone.novel, const [], 0);
      final builtinIds = {
        for (final entry in entries)
          if (entry.zone == SiteGridZone.builtin &&
              entry.id != readingZoneMergedSiteId)
            entry.id,
      };
      expect(builtinIds, expected);
    });
  });
}
