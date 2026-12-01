import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/services/cultivation.dart';
import 'package:fqapp/services/source_registry.dart';
import 'package:fqapp/services/zone_source_gate.dart';

/// 源分区定版（2026-12-01）的决策级测试：
/// - 切换列表只在「有得切」时弹：可切换源数 0 / 只有当前一个 → 不弹；
/// - 首页头像按当前分类分流：影视切影视站、短剧/推荐/漫剧切短剧站，
///   漫画/网盘不弹（旧实现在小说/听书分类下点头像误弹短剧站表，
///   是混列根源，本测试钉住不再回退）。
/// 2026-12-02 补：小说 / 听书两区有了自己的切换面（用户重申「各
/// 区域的源都可以切换」），头像分流改钉小说→小说源、听书→听书源；
/// 阅读区判据（归区、成人分档可见性）在本文件一并钉住。
void main() {
  group('shouldOpenZoneSourcePicker', () {
    test('源数为 0 不弹', () {
      expect(shouldOpenZoneSourcePicker(0), isFalse);
    });

    test('只有当前在用这一个不弹', () {
      expect(shouldOpenZoneSourcePicker(1), isFalse);
    });

    test('两个起才弹', () {
      expect(shouldOpenZoneSourcePicker(2), isTrue);
      expect(shouldOpenZoneSourcePicker(17), isTrue);
    });

    test('负数按无源处理不弹', () {
      expect(shouldOpenZoneSourcePicker(-1), isFalse);
    });
  });

  group('homeAvatarSiteActionForTabLabel', () {
    test('影视分类切影视站', () {
      expect(
        homeAvatarSiteActionForTabLabel('影视'),
        HomeAvatarSiteAction.film,
      );
    });

    test('短剧分类切短剧站', () {
      expect(
        homeAvatarSiteActionForTabLabel('短剧'),
        HomeAvatarSiteAction.drama,
      );
    });

    test('推荐与漫剧的内容源就是短剧站，沿用短剧切换面', () {
      expect(
        homeAvatarSiteActionForTabLabel('推荐'),
        HomeAvatarSiteAction.drama,
      );
      expect(
        homeAvatarSiteActionForTabLabel('漫剧'),
        HomeAvatarSiteAction.drama,
      );
    });

    test('小说切小说源、听书切听书源（各区切各区的源）', () {
      expect(
        homeAvatarSiteActionForTabLabel('小说'),
        HomeAvatarSiteAction.novel,
      );
      expect(
        homeAvatarSiteActionForTabLabel('听书'),
        HomeAvatarSiteAction.audio,
      );
    });

    test('漫画/网盘不弹', () {
      expect(
        homeAvatarSiteActionForTabLabel('漫画'),
        HomeAvatarSiteAction.none,
      );
      expect(
        homeAvatarSiteActionForTabLabel('网盘'),
        HomeAvatarSiteAction.none,
      );
    });

    test('null 与未知标签不弹', () {
      expect(homeAvatarSiteActionForTabLabel(null), HomeAvatarSiteAction.none);
      expect(
        homeAvatarSiteActionForTabLabel('不存在的分类'),
        HomeAvatarSiteAction.none,
      );
      expect(homeAvatarSiteActionForTabLabel(''), HomeAvatarSiteAction.none);
    });
  });

  group('readingZoneAcceptsContentType', () {
    test('小说区只收 novel', () {
      expect(
        readingZoneAcceptsContentType(ReadingZone.novel, ContentType.novel),
        isTrue,
      );
      for (final type in [
        ContentType.audio,
        ContentType.music,
        ContentType.comic,
        ContentType.video,
        ContentType.mixed,
      ]) {
        expect(
          readingZoneAcceptsContentType(ReadingZone.novel, type),
          isFalse,
          reason: '$type 不该进小说区',
        );
      }
    });

    test('听书区收 audio 与 music，不收其余', () {
      expect(
        readingZoneAcceptsContentType(ReadingZone.audio, ContentType.audio),
        isTrue,
      );
      expect(
        readingZoneAcceptsContentType(ReadingZone.audio, ContentType.music),
        isTrue,
      );
      for (final type in [
        ContentType.novel,
        ContentType.comic,
        ContentType.video,
        ContentType.mixed,
      ]) {
        expect(
          readingZoneAcceptsContentType(ReadingZone.audio, type),
          isFalse,
          reason: '$type 不该进听书区',
        );
      }
    });
  });

  group('readingZoneAcceptsEntry', () {
    SourceEntry entry({
      required String id,
      SourceKind kind = SourceKind.legadoImport,
      String type = 'novel',
      bool enabled = true,
      Map<String, dynamic> extra = const {},
    }) => SourceEntry(
      id: id,
      name: id,
      kind: kind,
      enabled: enabled,
      extra: {'contentType': type, ...extra},
    );

    test('本区类型 + 引擎可消费 kind 进名单', () {
      expect(
        readingZoneAcceptsEntry(ReadingZone.novel, entry(id: 'a')),
        isTrue,
      );
      expect(
        readingZoneAcceptsEntry(
          ReadingZone.novel,
          entry(id: 'b', kind: SourceKind.pyImport),
        ),
        isTrue,
      );
      expect(
        readingZoneAcceptsEntry(
          ReadingZone.audio,
          entry(id: 'c', kind: SourceKind.jarImport, type: 'audio'),
        ),
        isTrue,
      );
      expect(
        readingZoneAcceptsEntry(
          ReadingZone.audio,
          entry(id: 'd', kind: SourceKind.legadoImport, type: 'music'),
        ),
        isTrue,
      );
    });

    test('跨区类型不串入', () {
      expect(
        readingZoneAcceptsEntry(
          ReadingZone.novel,
          entry(id: 'a', type: 'audio'),
        ),
        isFalse,
      );
      expect(
        readingZoneAcceptsEntry(
          ReadingZone.audio,
          entry(id: 'b', type: 'novel'),
        ),
        isFalse,
      );
      expect(
        readingZoneAcceptsEntry(
          ReadingZone.novel,
          entry(id: 'c', type: 'mixed'),
        ),
        isFalse,
      );
      expect(
        readingZoneAcceptsEntry(
          ReadingZone.audio,
          entry(id: 'd', type: 'video'),
        ),
        isFalse,
      );
    });

    test('禁用条目与不可消费 kind 不进名单', () {
      expect(
        readingZoneAcceptsEntry(
          ReadingZone.novel,
          entry(id: 'a', enabled: false),
        ),
        isFalse,
      );
      expect(
        readingZoneAcceptsEntry(
          ReadingZone.novel,
          entry(id: 'b', kind: SourceKind.customMaccms),
        ),
        isFalse,
      );
      expect(
        readingZoneAcceptsEntry(
          ReadingZone.novel,
          entry(id: 'c', kind: SourceKind.cloudDrive),
        ),
        isFalse,
      );
    });
  });

  group('readingZoneIsAdultEntry', () {
    test('isAdult 标记与 🔞 前缀都认，无标记不认', () {
      expect(
        readingZoneIsAdultEntry(
          const SourceEntry(
            id: 'a',
            name: '普通书源',
            kind: SourceKind.legadoImport,
            extra: {'contentType': 'novel', 'isAdult': true},
          ),
        ),
        isTrue,
      );
      expect(
        readingZoneIsAdultEntry(
          const SourceEntry(
            id: 'b',
            name: '🔞有声小说',
            kind: SourceKind.legadoImport,
            extra: {'contentType': 'audio'},
          ),
        ),
        isTrue,
      );
      expect(
        readingZoneIsAdultEntry(
          const SourceEntry(
            id: 'c',
            name: '普通书源',
            kind: SourceKind.legadoImport,
            extra: {'contentType': 'novel'},
          ),
        ),
        isFalse,
      );
    });
  });

  group('coreReadingSiteInZone', () {
    test('按核心登记类型归区，跨区不串', () {
      expect(coreReadingSiteInZone('aabook', ReadingZone.novel), isTrue);
      expect(coreReadingSiteInZone('yinse', ReadingZone.novel), isTrue);
      expect(coreReadingSiteInZone('hsvoice31', ReadingZone.audio), isTrue);
      expect(coreReadingSiteInZone('ximalaya', ReadingZone.audio), isTrue);
      expect(coreReadingSiteInZone('aabook', ReadingZone.audio), isFalse);
      expect(coreReadingSiteInZone('ximalaya', ReadingZone.novel), isFalse);
      // 漫画站不进小说 / 听书任何一区。
      expect(coreReadingSiteInZone('kuaikan', ReadingZone.novel), isFalse);
      expect(coreReadingSiteInZone('kuaikan', ReadingZone.audio), isFalse);
      expect(coreReadingSiteInZone('no-such-site', ReadingZone.novel), isFalse);
    });
  });

  group('coreReadingSiteVisibleInZone（成人分档，与影视区同一把锁）', () {
    late bool wasDisabled;

    setUp(() {
      wasDisabled = cultivationAdultTierGateDisabledForTesting;
    });

    tearDown(() {
      cultivationAdultTierGateDisabledForTesting = wasDisabled;
    });

    test('非成人核心站恒可见（锁开、修为 0）', () {
      cultivationAdultTierGateDisabledForTesting = false;
      expect(coreReadingSiteVisibleInZone('aabook', 0), isTrue);
      expect(coreReadingSiteVisibleInZone('ximalaya', 0), isTrue);
      expect(coreReadingSiteVisibleInZone('tingyou', 0), isTrue);
    });

    test('锁生效时成人站按登记下标分档：低档先开、高档后开', () {
      cultivationAdultTierGateDisabledForTesting = false;
      // 1000novel 在登记表下标 0 → 第 1 档（门槛 0），修为 0 可见。
      expect(coreReadingSiteVisibleInZone('1000novel', 0), isTrue);
      // yinse 下标 13 → 第 2 档（门槛 3000）：0 不可见、3000 可见。
      expect(coreReadingSiteVisibleInZone('yinse', 0), isFalse);
      expect(coreReadingSiteVisibleInZone('yinse', 3000), isTrue);
      // hsvoice31 下标 26 → 第 3 档（门槛 8000）：2026-12-02
      // 听书补齐后名单 31→38 站，其档位由第 4 档降为第 3 档
      // （名单相对公式的固有结果，锁与门槛未动）。
      expect(coreReadingSiteVisibleInZone('hsvoice31', 0), isFalse);
      expect(coreReadingSiteVisibleInZone('hsvoice31', 8000), isTrue);
      expect(coreReadingSiteVisibleInZone('hsvoice31', 15000), isTrue);
      expect(coreReadingSiteVisibleInZone('hysxs', 8000), isTrue);
      expect(coreReadingSiteVisibleInZone('hysxs', 15000), isTrue);
      // 新补成人听书站 asmrmoon/asmrhoney 下标 36/37 → 第 4 档
      // （门槛 15000）：8000 不可见、15000 可见。
      expect(coreReadingSiteVisibleInZone('asmrmoon', 8000), isFalse);
      expect(coreReadingSiteVisibleInZone('asmrmoon', 15000), isTrue);
      expect(coreReadingSiteVisibleInZone('asmrhoney', 8000), isFalse);
      expect(coreReadingSiteVisibleInZone('asmrhoney', 15000), isTrue);
      // 新补普通听书站恒可见。
      expect(coreReadingSiteVisibleInZone('tingshuwang', 0), isTrue);
      expect(coreReadingSiteVisibleInZone('lrts', 0), isTrue);
      expect(coreReadingSiteVisibleInZone('bilibili', 0), isTrue);
      expect(coreReadingSiteVisibleInZone('yuntu', 0), isTrue);
      expect(coreReadingSiteVisibleInZone('bookan', 0), isTrue);
    });

    test('锁临时关闭时全部成人站可见（现行口径，不硬藏）', () {
      cultivationAdultTierGateDisabledForTesting = true;
      expect(coreReadingSiteVisibleInZone('yinse', 0), isTrue);
      expect(coreReadingSiteVisibleInZone('hsvoice31', 0), isTrue);
      expect(coreReadingSiteVisibleInZone('hysxs', 0), isTrue);
    });
  });
}
