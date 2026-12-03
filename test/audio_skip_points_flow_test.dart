import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/models/chapter_media.dart';
import 'package:fqapp/models/media_item.dart';
import 'package:fqapp/pages/audio_page.dart';
import 'package:fqapp/services/audio_playback_choice.dart';
import 'package:fqapp/services/audio_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/controlled_player.dart';

/// 跳过片头/片尾全链：设置面（面板选值→面板回显→落盘）→ 生效层
/// （新章/续播落点判定、片尾切集、末章不乱跳、短章守卫）→ 两条来源链
/// （番茄官方 bookId 与第三方站源的 engine: bookId 共用同一播放器与
/// 同一判定层）。
///
/// 假播放器默认总时长 2 分钟（见 support/fakes.dart）。
Future<void> _flush(WidgetTester tester) async {
  await tester.pump();
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 16));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AudioPreferences.instance.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('fqapp/native_player'),
          (call) async => null,
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('fqapp/native_player'),
            null,
          ),
    );
  });

  Widget app(
    List<ControlledNativePlayer> players,
    ControlledReaderStore store, {
    String bookId = 'book',
    int startIndex = 0,
    int chapterCount = 3,
  }) {
    return MaterialApp(
      home: AudioPage(
        bookId: bookId,
        title: '测试听书',
        chapters: [
          for (var index = 1; index <= chapterCount; index++)
            Chapter(itemId: '$index', title: '第$index章', volumeName: '第一卷'),
        ],
        startIndex: startIndex,
        historyStore: store,
        sourceLoader: (id, {toneId}) async => AudioSource(
          itemId: id,
          url: 'https://example.invalid/$id.mp3',
          toneId: toneId ?? '0',
        ),
        voicesLoader: () async => const [],
        playerFactory: () {
          final player = ControlledNativePlayer();
          players.add(player);
          return player;
        },
      ),
    );
  }

  Future<void> mount(
    WidgetTester tester,
    List<ControlledNativePlayer> players,
    ControlledReaderStore store, {
    String bookId = 'book',
    int startIndex = 0,
    int chapterCount = 3,
  }) async {
    await tester.binding.setSurfaceSize(const Size(430, 932));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await _flush(tester);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(
      app(
        players,
        store,
        bookId: bookId,
        startIndex: startIndex,
        chapterCount: chapterCount,
      ),
    );
    await _flush(tester);
  }

  group('settings layer', () {
    testWidgets('picking intro seconds persists and the sheet row updates', (
      tester,
    ) async {
      final players = <ControlledNativePlayer>[];
      await mount(tester, players, ControlledReaderStore());
      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      expect(find.text('跳过片头'), findsOneWidget);
      expect(find.text('不跳过'), findsWidgets);
      await tester.tap(find.byKey(const Key('audio_skip_intro')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('15 秒').last);
      await tester.pumpAndSettle();
      final sp = await SharedPreferences.getInstance();
      expect(sp.getInt('audio_skip_intro_book'), 15);
      // 选完当场回显：面板还开着，行里必须已经是新值，
      // 否则用户看到的永远是「关闭」= 无法设置。
      expect(find.text('开章跳 15 秒'), findsOneWidget);
      // 片尾同样一条路。
      await tester.tap(find.byKey(const Key('audio_skip_outro')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('20 秒').last);
      await tester.pumpAndSettle();
      expect(sp.getInt('audio_skip_outro_book'), 20);
      expect(find.text('开章跳 15 秒'), findsOneWidget);
    });

    test('preferences round-trip survives a reload from disk', () async {
      final prefs = AudioPreferences.instance;
      await prefs.setSkipIntroSeconds('book', 15);
      await prefs.setSkipOutroSeconds('book', 20);
      prefs.resetForTest();
      expect(prefs.skipIntroSeconds('book'), 0);
      await prefs.ensureSkipPoints('book');
      expect(prefs.skipIntroSeconds('book'), 15);
      expect(prefs.skipOutroSeconds('book'), 20);
    });
  });

  group('effect layer', () {
    testWidgets('intro seek applies on a fresh chapter', (tester) async {
      SharedPreferences.setMockInitialValues({'audio_skip_intro_book': 15});
      final players = <ControlledNativePlayer>[];
      await mount(tester, players, ControlledReaderStore());
      expect(players.single.calls, contains('seek:15000ms'));
    });

    testWidgets('intro seek applies when resume lands inside the intro', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({'audio_skip_intro_book': 15});
      final store = ControlledReaderStore(
        entry: {
          'kind': 'audio',
          'chapterId': '1',
          'episode': 0,
          'position': 5.0,
        },
      );
      final players = <ControlledNativePlayer>[];
      await mount(tester, players, store);
      expect(players.single.calls, contains('seek:15000ms'));
    });

    testWidgets('intro seek never rewinds a resume past the intro', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({'audio_skip_intro_book': 15});
      final store = ControlledReaderStore(
        entry: {
          'kind': 'audio',
          'chapterId': '1',
          'episode': 0,
          'position': 60.0,
        },
      );
      final players = <ControlledNativePlayer>[];
      await mount(tester, players, store);
      expect(players.single.calls, isNot(contains('seek:15000ms')));
      expect(players.single.position, const Duration(seconds: 60));
    });

    testWidgets('outro advances to the next chapter', (tester) async {
      SharedPreferences.setMockInitialValues({'audio_skip_outro_book': 20});
      final players = <ControlledNativePlayer>[];
      await mount(tester, players, ControlledReaderStore());
      players.single.emitPosition(const Duration(seconds: 105));
      await _flush(tester);
      // 连播倒计时 3 秒，归零后开下一章。
      await tester.pump(const Duration(seconds: 4));
      await _flush(tester);
      expect(players, hasLength(2));
    });

    testWidgets('outro at the last chapter stops instead of advancing', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({'audio_skip_outro_book': 20});
      final players = <ControlledNativePlayer>[];
      await mount(
        tester,
        players,
        ControlledReaderStore(),
        startIndex: 2,
      );
      final player = players.single;
      player.emitPosition(const Duration(seconds: 105));
      await _flush(tester);
      await tester.pump(const Duration(seconds: 4));
      await _flush(tester);
      expect(players, hasLength(1));
      expect(player.isPlaying, isFalse);
    });

    test('outro longer than the chapter is an invalid setting', () {
      const points = AudioSkipPoints(outroSeconds: 180);
      // 总时长 2 分钟 < 片尾设定 3 分钟：任何位置都不许触发，
      // 否则短章第一个位置事件就把整章跳掉。
      expect(
        points.atOutro(const Duration(seconds: 1), const Duration(minutes: 2)),
        isFalse,
      );
      expect(
        points.atOutro(
          const Duration(seconds: 119),
          const Duration(minutes: 2),
        ),
        isFalse,
      );
    });
  });

  group('third-party (engine) chain', () {
    testWidgets('intro seek applies under the engine book id', (tester) async {
      SharedPreferences.setMockInitialValues({
        'audio_skip_intro_engine:site1:series1': 15,
      });
      final players = <ControlledNativePlayer>[];
      await mount(
        tester,
        players,
        ControlledReaderStore(),
        bookId: 'engine:site1:series1',
      );
      expect(players.single.calls, contains('seek:15000ms'));
    });

    testWidgets('settings sheet writes under the engine book id', (
      tester,
    ) async {
      final players = <ControlledNativePlayer>[];
      await mount(
        tester,
        players,
        ControlledReaderStore(),
        bookId: 'engine:site1:series1',
      );
      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('audio_skip_intro')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('30 秒').last);
      await tester.pumpAndSettle();
      final sp = await SharedPreferences.getInstance();
      expect(sp.getInt('audio_skip_intro_engine:site1:series1'), 30);
      expect(find.text('开章跳 30 秒'), findsOneWidget);
    });
  });
}
