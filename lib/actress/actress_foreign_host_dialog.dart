// 「更换播放源码链接」（2026-12-05 接手批 HANDOFF_FOREIGN_DB）。
//
// 用户令：这些库都是 who's 网站爬的，库里的播放域名会过期（实测
// 扶桑丽影族的 v-proxy.imgcaches.cc 已经 502，同一条链接把域名换成
// 在线库现用的 v.hersav.me 就 200 能播），所以数据库管理页要给一
// 键换域名：选库 → 填新域名 → 库内链接批量换 host。
//
// 只换 `://host/` 这一段，路径与参数一字不动；换之前把库里现用的
// 域名和条数摆出来，换完报实数（改了多少行、换了哪几家），可原样
// 换回。在线库（已导入的女优库/瘦身库）现用的域名作为默认值——那
// 就是最新播放链接域名。

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'actress_adapter_neon.dart';
import 'actress_foreign_db.dart';

/// 弹换域名窗。返回 true 表示确实改过库（调用方据此刷新状态）。
Future<bool> showForeignHostDialog(
  BuildContext context, {
  required String dbPath,
  required String libraryName,
  Future<String?> Function()? latestHostLoader,
}) async {
  final changed = await showDialog<bool>(
    context: context,
    builder: (_) => _ForeignHostDialog(
      dbPath: dbPath,
      libraryName: libraryName,
      latestHostLoader: latestHostLoader,
    ),
  );
  return changed ?? false;
}

class _ForeignHostDialog extends StatefulWidget {
  const _ForeignHostDialog({
    required this.dbPath,
    required this.libraryName,
    this.latestHostLoader,
  });

  final String dbPath;
  final String libraryName;
  final Future<String?> Function()? latestHostLoader;

  @override
  State<_ForeignHostDialog> createState() => _ForeignHostDialogState();
}

class _ForeignHostDialogState extends State<_ForeignHostDialog> {
  final TextEditingController _hostController = TextEditingController();
  List<ForeignHostStat> _hosts = const [];
  String? _latestHost;
  String? _formatLabel;
  bool _loading = true;
  bool _busy = false;
  String? _error;
  String? _result;
  bool _changed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _hostController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final hosts = await foreignPlayHosts(widget.dbPath);
      var label = '';
      // 顺带认一次格式名（只读结构，几毫秒）。
      try {
        final db = await _openCards();
        label = db;
      } catch (_) {
        label = '';
      }
      String? latest;
      final loader = widget.latestHostLoader;
      if (loader != null) {
        try {
          latest = await loader();
        } catch (_) {
          latest = null;
        }
      }
      if (!mounted) return;
      setState(() {
        _hosts = hosts;
        _formatLabel = label;
        _latestHost = latest;
        _loading = false;
        if (_hostController.text.trim().isEmpty && latest != null) {
          _hostController.text = latest;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '读不出这个库的播放域名：$e';
      });
    }
  }

  /// 认格式名用：开一次只读库读表结构。
  Future<String> _openCards() async {
    final probe = await probeForeignByPath(widget.dbPath);
    return probe?.label ?? '';
  }

  Future<void> _apply() async {
    final host = normalizeHost(_hostController.text);
    final invalid = validateHostInput(host);
    if (invalid != null) {
      setState(() => _error = invalid);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _result = null;
    });
    final outcome = await rewriteForeignPlayHost(widget.dbPath, toHost: host);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (outcome.ok) {
        _changed = true;
        _result =
            '已换 ${outcome.rowsChanged} 条：'
            '${outcome.fromHosts.isEmpty ? '（原本就是这个域名）' : outcome.fromHosts.join('、')}'
            ' → ${outcome.toHost}';
      } else {
        _error = outcome.error ?? '没有改到任何链接（库里可能本来就是这个域名）';
      }
    });
    if (outcome.ok) unawaited(_reloadHosts());
  }

  Future<void> _reloadHosts() async {
    try {
      final hosts = await foreignPlayHosts(widget.dbPath);
      if (!mounted) return;
      setState(() => _hosts = hosts);
    } catch (_) {
      // 重列失败不挡结果展示。
    }
  }

  @override
  Widget build(BuildContext context) {
    final exists = File(widget.dbPath).existsSync();
    return AlertDialog(
      backgroundColor: Neon.surface,
      title: const Text(
        '更换播放源码链接',
        style: TextStyle(color: Neon.text, fontSize: 16),
      ),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.libraryName,
              style: const TextStyle(color: Neon.cyan, fontSize: 12),
            ),
            if (_formatLabel != null && _formatLabel!.isNotEmpty)
              Text(
                '格式：$_formatLabel',
                style: const TextStyle(color: Neon.textDim, fontSize: 11),
              ),
            const SizedBox(height: 8),
            const Text(
              '只换链接里的域名，路径和参数不动。换的是这个库文件本身。',
              style: TextStyle(color: Neon.textDim, fontSize: 11),
            ),
            const SizedBox(height: 10),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 10),
                child: LinearProgressIndicator(minHeight: 2),
              )
            else if (!exists)
              const Text(
                '这个库文件找不到了',
                style: TextStyle(color: Colors.redAccent, fontSize: 12),
              )
            else ...[
              const Text(
                '库里现用的域名',
                style: TextStyle(color: Neon.text, fontSize: 12),
              ),
              const SizedBox(height: 4),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 108),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final stat in _hosts)
                        Text(
                          '${stat.host}　${stat.count} 条',
                          style: const TextStyle(
                            color: Neon.textDim,
                            fontSize: 11,
                          ),
                        ),
                      if (_hosts.isEmpty)
                        const Text(
                          '这个库里没有带域名的播放链接',
                          style: TextStyle(color: Neon.textDim, fontSize: 11),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _hostController,
                style: const TextStyle(color: Neon.text, fontSize: 13),
                decoration: InputDecoration(
                  isDense: true,
                  labelText: '新域名',
                  hintText: '例如 v.hersav.me',
                  labelStyle: const TextStyle(color: Neon.textDim, fontSize: 12),
                  hintStyle: const TextStyle(color: Neon.textDim, fontSize: 12),
                  border: const OutlineInputBorder(),
                ),
              ),
              if (_latestHost != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    '在线库现在用的是 $_latestHost（已填好）',
                    style: const TextStyle(color: Neon.textDim, fontSize: 11),
                  ),
                ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _error!,
                    style: const TextStyle(
                      color: Colors.redAccent,
                      fontSize: 12,
                    ),
                  ),
                ),
              if (_result != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _result!,
                    style: const TextStyle(color: Neon.cyan, fontSize: 12),
                  ),
                ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(_changed),
          child: const Text('关闭'),
        ),
        FilledButton(
          onPressed: _busy || _loading || !exists ? null : () => unawaited(_apply()),
          child: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('批量替换'),
        ),
      ],
    );
  }
}
