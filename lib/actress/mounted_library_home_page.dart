// 本地数据库页（2026-12-04 三端同功能补齐）：演员库入口行
// 「排行榜」旁的「本地数据库」入口点开的独立页——列全部已
// 挂载 .db＋逐份打开状态（三态，口径与档案层
// mounted_open_profile.dart 一字不改），点能开的进现行挂载
// 浏览页。与数据库管理页的挂载区读同一本账（同一个
// MountedLibraryStore 登记＋同一个 MountedOpenProfileStore
// 档案，判定共用 resolveMountedOpenState、文案共用
// mountedOpenStateLabel 单点），两处状态不许漂移；管理页
// 挂载区保留不拆（取消挂载、MYTV/db 自动挂载仍在那边）。
// 账目划界同挂载库定版：不进女优名单、不进排行榜、不进
// 导入库搜索。
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../widgets/series_detail/moyi_detail_theme.dart';
import 'actress_adapter_repository.dart';
import 'actress_adapter_store.dart';
import 'actress_av_style.dart';
import 'actress_db_manage_page.dart';
import 'mounted_library.dart';
import 'mounted_library_page.dart';
import 'mounted_open_profile.dart';

class MountedLibraryHomePage extends StatefulWidget {
  const MountedLibraryHomePage({
    super.key,
    required this.repository,
    required this.store,
    this.mountStore,
    this.mountProfileStore,
  });

  final AppRepository repository;
  final LocalStore store;

  // —— 测试接缝（与数据库管理页同路数：缺省新建实例读同一
  // 份落盘账，不另立状态）——
  final MountedLibraryStore? mountStore;
  final MountedOpenProfileStore? mountProfileStore;

  @override
  State<MountedLibraryHomePage> createState() =>
      _MountedLibraryHomePageState();
}

class _MountedLibraryHomePageState extends State<MountedLibraryHomePage> {
  MountedLibraryStore get _mountStore =>
      widget.mountStore ?? MountedLibraryStore();
  MountedOpenProfileStore get _mountProfileStore =>
      widget.mountProfileStore ?? MountedOpenProfileStore();

  List<MountedLibraryEntry> _entries = const [];
  Map<String, MountedOpenState> _states = const {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  /// 与管理页 _refreshMounts 同路数：同一本登记账逐份过同
  /// 一个判定函数，状态天然一致。
  Future<void> _refresh() async {
    try {
      final entries = await _mountStore.load();
      final states = <String, MountedOpenState>{};
      for (final entry in entries) {
        states[entry.path] = await resolveMountedOpenState(
          entry.path,
          store: _mountProfileStore,
        );
      }
      if (!mounted) return;
      setState(() {
        _entries = entries;
        _states = states;
        _loading = false;
      });
    } catch (_) {
      // 登记读不到按没有处理，不挡本页。
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  /// 点开一份挂载库：与管理页 _openMounted 同口径——文件找
  /// 不到了不进页，弹中文提示、清档案、刷三态；文件在则进
  /// 浏览页，回来重刷（打开后档案落盘，状态可能已变「已打
  /// 开过」）。
  Future<void> _openEntry(MountedLibraryEntry entry) async {
    if (!File(entry.path).existsSync()) {
      unawaited(_mountProfileStore.remove(entry.path));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('文件找不到了 · 已回到未打开状态：${entry.name}'),
        ),
      );
      unawaited(_refresh());
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MountedLibraryPage(
          entry: entry,
          repository: widget.repository,
          store: widget.store,
        ),
      ),
    );
    if (!mounted) return;
    unawaited(_refresh());
  }

  /// 添加数据库：跳现行数据库管理页走同一套挂载流（选文
  /// 件/自动挂载都在那边），回来重刷列表。
  Future<void> _openDbManage() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ActressDbManagePage(
          repository: widget.repository,
          store: widget.store,
        ),
      ),
    );
    if (!mounted) return;
    unawaited(_refresh());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // 页面自绘底色（演员库面魔蚁深色口径），不靠默认容器色。
      backgroundColor: AvStyle.bg,
      appBar: AppBar(
        backgroundColor: AvStyle.bg,
        foregroundColor: AvStyle.text,
        elevation: 0,
        title: const Text('本地数据库'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
              children: [
                const Text(
                  '另外挂的 .db 数据库都在这里：只按分类看标题、封面，'
                  '点开能播；和女优库分开，不进女优名单与搜索。',
                  style: TextStyle(color: AvStyle.dim, fontSize: 12),
                ),
                const SizedBox(height: 12),
                if (_entries.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 18),
                    child: Text(
                      '还没有挂载的数据库，点下面「添加数据库」选一份 .db 文件挂进来。',
                      key: ValueKey('localdb-empty'),
                      style: TextStyle(color: AvStyle.dim, fontSize: 13),
                    ),
                  ),
                for (final entry in _entries) ...[
                  _entryCard(entry),
                  const SizedBox(height: 10),
                ],
                const SizedBox(height: 4),
                OutlinedButton(
                  key: const ValueKey('localdb-add'),
                  onPressed: () => unawaited(_openDbManage()),
                  child: const Text('添加数据库'),
                ),
              ],
            ),
    );
  }

  Widget _entryCard(MountedLibraryEntry entry) {
    final state = _states[entry.path];
    return Container(
      decoration: moyiCardDecoration(radius: 12),
      child: InkWell(
        key: ValueKey('localdb-entry-${entry.path}'),
        onTap: () => unawaited(_openEntry(entry)),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${entry.name}${_sizeText(entry.sizeBytes)}',
                style: const TextStyle(color: AvStyle.text, fontSize: 13),
              ),
              if (state != null) ...[
                const SizedBox(height: 3),
                Text(
                  mountedOpenStateLabel(state),
                  key: ValueKey('mount-state-${entry.path}'),
                  style: const TextStyle(color: AvStyle.dim, fontSize: 11),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  /// 与管理页挂载区同款大小文案。
  static String _sizeText(int bytes) {
    if (bytes <= 0) return '';
    final mb = bytes / (1024 * 1024);
    return '（${mb.toStringAsFixed(mb >= 100 ? 0 : 1)} MB）';
  }
}
