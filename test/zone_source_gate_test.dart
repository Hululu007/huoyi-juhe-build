import 'package:flutter_test/flutter_test.dart';

import 'package:fqapp/services/zone_source_gate.dart';

/// 源分区定版（2026-12-01）的决策级测试：
/// - 切换列表只在「有得切」时弹：可切换源数 0 / 只有当前一个 → 不弹；
/// - 首页头像按当前分类分流：影视切影视站、短剧/推荐/漫剧切短剧站，
///   小说/听书/漫画/网盘不弹（旧实现在小说/听书分类下点头像误弹
///   短剧站表，是混列根源，本测试钉住不再回退）。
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

    test('小说/听书不弹（本区无单站切换面，绝不误弹短剧表）', () {
      expect(
        homeAvatarSiteActionForTabLabel('小说'),
        HomeAvatarSiteAction.none,
      );
      expect(
        homeAvatarSiteActionForTabLabel('听书'),
        HomeAvatarSiteAction.none,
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
}
