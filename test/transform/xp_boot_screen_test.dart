import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/pages/transform/xp_boot_screen.dart';

/// XP 开机屏（S3）：门控判定真值表＋屏面形态（标识/加载条/
/// 出错分支）。只在变身包激活的冷启出现、超时必撤。
void main() {
  group('门控判定 shouldShowXpBoot', () {
    bool show({
      bool packActive = true,
      bool armed = true,
      bool gatesPending = true,
      bool minElapsed = false,
      bool maxElapsed = false,
    }) => shouldShowXpBoot(
      packActive: packActive,
      armed: armed,
      gatesPending: gatesPending,
      minDisplayElapsed: minElapsed,
      maxDisplayElapsed: maxElapsed,
    );

    test('未变身/未武装恒不显示（未变身零变化、运行中变身不弹）', () {
      expect(show(packActive: false), isFalse);
      expect(show(armed: false), isFalse);
      expect(show(packActive: false, armed: false), isFalse);
    });

    test('启动门未过：显示（哪怕最短时长已满）', () {
      expect(show(gatesPending: true, minElapsed: true), isTrue);
      expect(show(gatesPending: true, minElapsed: false), isTrue);
    });

    test('门全过但最短时长未满：继续显示防闪烁', () {
      expect(show(gatesPending: false, minElapsed: false), isTrue);
    });

    test('门全过且最短时长已满：撤屏', () {
      expect(show(gatesPending: false, minElapsed: true), isFalse);
    });

    test('最长时长到点：无论门与最短时长一律撤屏（不拖冷启）', () {
      expect(show(gatesPending: true, maxElapsed: true), isFalse);
      expect(show(gatesPending: false, minElapsed: false, maxElapsed: true),
          isFalse);
    });
  });

  testWidgets('加载分支：包名＋XP 字样＋分段加载条＋正在启动', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: XpBootScreen(appName: '火蚁')),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('xp-boot-app-name')), findsOneWidget);
    expect(find.text('火蚁'), findsOneWidget);
    expect(find.byKey(const ValueKey('xp-boot-xp-mark')), findsOneWidget);
    expect(find.byKey(const ValueKey('xp-boot-load-bar')), findsOneWidget);
    expect(find.text('正在启动…'), findsOneWidget);
    // 黑底是开机屏自己的画布（自绘背景，不靠容器默认色）。
    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(scaffold.backgroundColor, Colors.black);
  });

  testWidgets('出错分支：不转加载条，显示中文原因＋重新打开', (tester) async {
    var retried = false;
    await tester.pumpWidget(
      MaterialApp(
        home: XpBootScreen(
          appName: '火蚁',
          error: '本地数据暂时无法打开',
          onRetry: () => retried = true,
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('xp-boot-error')), findsOneWidget);
    expect(find.text('本地数据暂时无法打开'), findsOneWidget);
    expect(find.byKey(const ValueKey('xp-boot-load-bar')), findsNothing);
    await tester.tap(find.text('重新打开'));
    expect(retried, isTrue);
  });
}
