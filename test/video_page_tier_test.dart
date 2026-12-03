import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/pages/video_page.dart';
import 'package:fqapp/services/cultivation.dart';

import 'embedded_test_entries.dart';

/// 影视页按境界过滤：成人站按修为分 4 档自动解锁，未解锁的站完全
/// 不在列表里出现（不灰掉、不占位、不露站名）；内嵌站的行 id 是种子
/// `seed_<id>` / jar `jar:zakatv:<key>`，查档位时归一化成核心站 id；
/// 库内未标成人的站不分档、原样保留（2026-11-28 起库内标成人的站
/// 已全量补进分档表，见 adult_gate_alignment_test）。
///
/// 2026-12-03 影视内置站摘除后：随包名单里不再有影视站，
/// embeddedTestEntries 搭出的条目全是阅读/听书行（不进影视统一
/// 表），影视区统一表恒为空——本文件的可见性断言改按空表口径，
/// 分档公式本身的断言在 adult_tier_embedded_test 不动。
void main() {
  /// 门禁开关：生产默认值 true（测试期临时关闭）会放行全部档位，
  /// 分档断言须先关掉，用完恢复。
  setUp(() {
    cultivationAdultTierGateDisabledForTesting = false;
  });
  tearDown(() {
    cultivationAdultTierGateDisabledForTesting = true;
  });

  /// 内嵌站测试条目（种子 + jar），与生产登记一致。
  final entries = embeddedTestEntries();

  test('影视区统一表为空：随包条目里不再有影视站', () {
    expect(unifiedVideoZoneSites(entries), isEmpty);
  });

  test('各修为档位下可见表恒为空（0 / 3000 / 15000）', () {
    for (final xp in [0, 3000, 15000]) {
      expect(
        visibleVideoZoneSites(entries, xp),
        isEmpty,
        reason: 'xp=$xp',
      );
    }
  });

  test('门禁开关开时修为 0 也为空（无站可放）', () {
    cultivationAdultTierGateDisabledForTesting = true;
    expect(visibleVideoZoneSites(entries, 0), isEmpty);
  });

  test('第 4 档末尾顺序：missav 在前、鉴黄师压最后', () {
    final tier4 = adultTierSiteIds(3, adultVideoSiteOrder);
    expect(tier4.indexOf('missav'), lessThan(tier4.indexOf('javrate')));
    expect(tier4.last, 'javrate');
  });
}
