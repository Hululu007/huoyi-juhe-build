// 挂载库封面图组件（挂载库列表页在用）。
//
// 原「挂载库简易模式」详情页已按 2026-12-04 真机四报
// 件四定版废除：挂载库点卡改走影视区标准详情页
// （SeriesDetailPage），补全与播放逻辑迁入
// mounted_detail_support.dart（MountedDetailSupport＋
// openMountedLibraryDetail），本文件只留两页共用的封面
// 组件，不再有详情页本体。

import 'package:flutter/material.dart';

import 'javdb_image.dart';

/// 封面图（挂载库两页共用）：网络图＋占位；加载失败经
/// [onLoadError] 回报（详情页据此触发封面替换）。
class MountedCoverImage extends StatelessWidget {
  const MountedCoverImage({
    super.key,
    required this.url,
    this.onLoadError,
    this.iconSize = 30,
  });

  final String url;
  final VoidCallback? onLoadError;
  final double iconSize;

  Widget _placeholder(BuildContext context) => Container(
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    alignment: Alignment.center,
    child: Icon(
      Icons.movie_outlined,
      size: iconSize,
      color: Theme.of(context).colorScheme.outline,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return _placeholder(context);
    // JavDB 图床的字节带加密、普通网络图组件解不出：走字
    // 节通道组件（自带解密与占位）。其余图床走网络图，失
    // 败经回调回报（详情页据此换站点海报）。
    if (trimmed.contains('jdbstatic.com')) {
      return JavdbImage(url: trimmed);
    }
    return Image.network(
      trimmed,
      fit: BoxFit.cover,
      errorBuilder: (context, error, stack) {
        onLoadError?.call();
        return _placeholder(context);
      },
      loadingBuilder: (context, child, progress) =>
          progress == null ? child : _placeholder(context),
    );
  }
}

