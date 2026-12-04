// 本地数据库页验收（按 12.21 现行版式重写，2026-12-04 v4 推进批）：
//
// 现行版式（lib/actress/actress_local_db_page.dart 实码）：
// - 顶栏无标题（2026-12-03 用户令），右上角只有一颗菜单（键
//   local-db-menu）：添加挂载库 / 数据库管理（副行显主库文件名
//   与大小）/ 取消挂载当前库 / 切换到其他库。
// - 空态键 local-db-empty：文案「还没有挂载库」＋两个按钮
//   （local-db-mount-add 添加、local-db-manage 进管理页）。
// - 有挂载库时进页直接内嵌 MountedLibraryBrowser（键
//   local-db-browser-<路径>）按分类浏览；多库时顶部出切换条
//   （ChoiceChip 列库名）。
//
// 写真 IO 的纪律（段四异常 2 定案）：页面 _refresh 与浏览器开库
// 都走真实 dart:io，testWidgets 假时钟下 pumpAndSettle 永不
// settle（加载转圈是无限动画）。本文件一律用 runAsync 给真实
// 时间窗＋有限次 pump，正文区不裸 await 真实 IO、不使用
// pumpAndSettle。
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fqapp/actress/actress_adapter_store.dart';
import 'package:fqapp/actress/actress_local_db_page.dart';
import 'package:fqapp/actress/mounted_library.dart';
import 'package:path/path.dart' as path;

import 'actress_fixtures.dart';

void main() {
  late Directory tmp;
  late LocalStore localStore;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('local_db_page_test');
    localStore = LocalStore();
  });

  tearDown(() async {
    localStore.dispose();
    try {
      await tmp.delete(recursive: true);
    } catch (_) {}
  });

  MountedLibraryStore mountStoreIn(Directory dir) =>
      MountedLibraryStore(directoryResolver: () async => dir);

  Widget wrap(Widget child) => MaterialApp(home: child);

  ActressLocalDbPage page({
    required MountedLibraryStore mountStore,
    Future<String> Function()? effectivePath,
    Future<int?> Function(String)? mainLibrarySize,
    Future<String?> Function()? mountFilePicker,
  }) {
    return ActressLocalDbPage(
      repository: FixtureRepository(),
      store: localStore,
      mountStore: mountStore,
      effectivePath: effectivePath ?? () async => '',
      mainLibrarySize: mainLibrarySize,
      openManagePage: () => const SizedBox.shrink(),
      mountFilePicker: mountFilePicker,
    );
  }

  /// 在真实时间窗里造一个占位 .db 文件（正文区禁裸 await IO）。
  Future<File> writeDb(
    WidgetTester tester,
    String name, {
    int bytes = 2 * 1024 * 1024,
  }) async {
    late File file;
    await tester.runAsync(() async {
      file = File(path.join(tmp.path, name));
      await file.writeAsBytes(List<int>.filled(bytes, 7));
    });
    return file;
  }

  /// 挂页并等真实 IO 落定：第一轮等页面 _refresh（登记读盘＋
  /// 主库路径），第二轮等内嵌浏览器开库（成功或落中文错误态）。
  Future<void> pumpPage(WidgetTester tester, Widget widget) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(wrap(widget));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump();
  }

  /// 点一颗会触发真实 IO 的控件（挂载/取消挂载/添加）：点完给
  /// 真实时间窗让异步链跑完，再 pump 落画。
  Future<void> tapWithIo(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 400)),
    );
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();
  }

  /// 打开右上角菜单（纯动画，有限次 pump，不 settle 死等）。
  Future<void> openMenu(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('local-db-menu')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
  }

  testWidgets('空态：没挂载库时给引导，不显标题与空列表', (tester) async {
    final store = mountStoreIn(Directory(path.join(tmp.path, 'reg')));
    await pumpPage(tester, page(mountStore: store));

    expect(find.byKey(const ValueKey('local-db-empty')), findsOneWidget);
    expect(find.text('还没有挂载库'), findsOneWidget);
    expect(find.textContaining('不搬数据，只登记路径直读'), findsOneWidget);
    expect(find.byKey(const ValueKey('local-db-mount-add')), findsOneWidget);
    expect(find.byKey(const ValueKey('local-db-manage')), findsOneWidget);
    expect(find.byKey(const ValueKey('local-db-menu')), findsOneWidget);
    // 顶栏按令不显示「本地数据库」标题；加载转圈已撤。
    expect(find.text('本地数据库'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('主库信息：菜单副行显主库文件名与大小', (tester) async {
    final main = await writeDb(tester, '女优库.db', bytes: 4 * 1024 * 1024);
    final store = mountStoreIn(Directory(path.join(tmp.path, 'reg')));
    await pumpPage(
      tester,
      page(
        mountStore: store,
        effectivePath: () async => main.path,
        mainLibrarySize: (p) async => 4 * 1024 * 1024,
      ),
    );

    // 主库信息不在页面正文，只在菜单「数据库管理」项的副行里。
    await openMenu(tester);
    expect(find.text('女优主库：女优库.db（4.0 MB）'), findsOneWidget);
  });

  testWidgets('挂载库：切换条列全部库，菜单取消挂载当前库真去登记', (
    tester,
  ) async {
    final store = mountStoreIn(Directory(path.join(tmp.path, 'reg')));
    final a = await writeDb(tester, '一号库.db', bytes: 1024 * 1024);
    final b = await writeDb(tester, '二号库.db', bytes: 3 * 1024 * 1024);
    await tester.runAsync(() async {
      await store.mount(a.path);
      await store.mount(b.path);
    });

    await pumpPage(tester, page(mountStore: store));

    // 多库出切换条，两个库名都在；默认看第一个库（浏览器按其
    // 路径挂键）。
    expect(find.text('一号库.db'), findsOneWidget);
    expect(find.text('二号库.db'), findsOneWidget);
    expect(
      find.byKey(ValueKey('local-db-browser-${a.path}')),
      findsOneWidget,
    );

    // 点切换条换到二号库，浏览器随之换键。
    await tester.tap(find.text('二号库.db'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump();
    expect(
      find.byKey(ValueKey('local-db-browser-${b.path}')),
      findsOneWidget,
    );

    // 换回一号库后走菜单取消挂载：去的是当前库（一号库）。
    await tester.tap(find.text('一号库.db'));
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump();
    await openMenu(tester);
    await tapWithIo(tester, find.text('取消挂载当前库'));

    expect(find.text('一号库.db'), findsNothing);
    expect(
      find.byKey(ValueKey('local-db-browser-${b.path}')),
      findsOneWidget,
    );
    final left = (await tester.runAsync(() => store.load()))!;
    expect(left.map((e) => e.name), ['二号库.db']);
  });

  testWidgets('添加挂载库：选 .db 就登记进页，选别的格式不登记', (
    tester,
  ) async {
    final store = mountStoreIn(Directory(path.join(tmp.path, 'reg')));
    final picked = await writeDb(tester, '新挂载.db', bytes: 1024 * 1024);
    var pickCalls = 0;

    await pumpPage(
      tester,
      page(
        mountStore: store,
        mountFilePicker: () async {
          pickCalls++;
          return pickCalls == 1 ? picked.path : '${picked.path}.txt';
        },
      ),
    );

    // 空态按钮添加：登记上、空态退场、浏览器按新库路径挂键。
    await tapWithIo(tester, find.byKey(const ValueKey('local-db-mount-add')));
    expect(find.byKey(const ValueKey('local-db-empty')), findsNothing);
    expect(
      find.byKey(ValueKey('local-db-browser-${picked.path}')),
      findsOneWidget,
    );
    final afterAdd = (await tester.runAsync(() => store.load()))!;
    expect(afterAdd.single.path, picked.path);

    // 第二次从菜单添加，选到非 .db：不登记、给中文提示。
    await openMenu(tester);
    await tapWithIo(tester, find.text('添加挂载库（选 .db 文件）'));
    final afterBadPick = (await tester.runAsync(() => store.load()))!;
    expect(afterBadPick.length, 1);
    // 提示条排在上一条「已挂载」提示后面（ScaffoldMessenger 队列，
    // 前条 4 秒才退），有限轮询等它上屏，不死等也不 settle。
    var toastShown = false;
    for (var i = 0; i < 12 && !toastShown; i++) {
      await tester.pump(const Duration(milliseconds: 500));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 400)),
      );
      await tester.pump();
      toastShown = find.textContaining('挂载只认 .db').evaluate().isNotEmpty;
    }
    expect(toastShown, isTrue, reason: '选非 .db 后应给中文提示');

    // 把提示条的计时走完，免留挂起计时器。
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(milliseconds: 500));
  });
}
