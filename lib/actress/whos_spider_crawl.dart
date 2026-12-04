import '../services/drama_site_content.dart';
import 'whos_crawl_settings.dart';
import 'whos_crawl_store.dart';
import 'whos_library_builder.dart';

/// 蜘蛛客户端解析口：按站 id 拿该站的蜘蛛层客户端。
/// 生产实现＝[SourceRegistry.clientFor]（pyImport 走
/// PySiteContentClient／PyBridge 宿主、jarImport 走
/// JarSiteContentClient／JarBridge 宿主，其余有面的登记
/// 各走自己的客户端）；拿不到（站被删/停用、引擎文件不在）
/// 回 null，爬取层据此中文拦下，**不许回退裸 HTTP 抓站**。
typedef WhosSpiderClientResolver =
    Future<DramaSiteContentClient?> Function(String siteId);

/// 蜘蛛站落库合并器（2026-12-04 引擎补令）：把蜘蛛暂存
/// （spider_videos.jsonl）并进同一个女优库 .db 的 videos
/// 表，与 whos 合并器（[WhosLibraryMerger]）同库不同路：
/// whos 那路的来源/分类是写死的 whos 口径，蜘蛛站必须
/// 如实记自己的来源——vod_id 拼「站id:站内id」防跨站
/// 撞键、vod_play_from 记站 id、type_name 记站自己的
/// 分类名；对键口径与 whos 路一致（同值跳过、异值更新、
/// 新值追加、没爬到的不动）。
class WhosSpiderLibraryMerger {
  WhosSpiderLibraryMerger({required this.executorFactory});

  final WhosDbExecutorFactory executorFactory;

  static String _q(String value) => "'${value.replaceAll("'", "''")}'";

  Future<WhosMergeResult> merge({
    required WhosCrawlStore store,
    required String saveDir,
  }) async {
    final dbPath = WhosSavePath.dbPathOf(saveDir);
    final rows =
        <String, ({String siteId, String categoryName, String title, String pic, String playUrl})>{};
    await for (final row in store.streamSpiderVideos()) {
      final record = row.record;
      if (row.siteId.isEmpty || record.code.isEmpty) continue;
      final vodId = '${row.siteId}:${record.code}';
      rows.putIfAbsent(
        vodId,
        () => (
          siteId: row.siteId,
          categoryName: row.categoryName,
          title: record.title,
          pic: record.pic,
          playUrl: record.m3u8,
        ),
      );
    }
    if (rows.isEmpty) {
      return WhosMergeResult(ok: true, dbPath: dbPath);
    }
    WhosDbExecutor? executor;
    try {
      executor = await executorFactory(dbPath);
      await executor.executeBatch(WhosLibraryMerger.standardDdl);
      final existing = <String, Map<String, Object?>>{};
      for (final row in await executor.query(
        'SELECT vod_id, title, pic_url, m3u8_url FROM videos',
      )) {
        existing['${row['vod_id']}'] = row;
      }
      var added = 0, updated = 0, skipped = 0;
      final batch = <String>[];
      final nowIso = DateTime.now().toIso8601String();
      for (final entry in rows.entries) {
        final vodId = entry.key;
        final row = entry.value;
        final playUrl = row.playUrl.isEmpty ? '' : '正片\$${row.playUrl}';
        final old = existing[vodId];
        if (old != null &&
            '${old['title']}' == row.title &&
            '${old['pic_url']}' == row.pic &&
            '${old['m3u8_url']}' == row.playUrl) {
          skipped++;
          continue;
        }
        if (old == null) {
          added++;
        } else {
          updated++;
        }
        batch.add(
          'INSERT OR REPLACE INTO videos (vod_id, title, pic_url, '
          'm3u8_url, vod_remarks, vod_pubdate, vod_area, vod_year, '
          'vod_content, vod_play_from, vod_play_url, type_name, '
          'created_at) VALUES '
          '(${_q(vodId)}, ${_q(row.title)}, ${_q(row.pic)}, '
          '${_q(row.playUrl)}, ${_q('')}, ${_q('')}, ${_q('')}, '
          '${_q('')}, ${_q('')}, ${_q(row.siteId)}, ${_q(playUrl)}, '
          '${_q(row.categoryName)}, ${_q(nowIso)})',
        );
        batch.add(
          'DELETE FROM video_play_urls WHERE vod_id = ${_q(vodId)} '
          'AND play_from = ${_q(row.siteId)}',
        );
        if (row.playUrl.isNotEmpty) {
          batch.add(
            'INSERT OR IGNORE INTO video_play_urls (vod_id, play_url, '
            'play_from) VALUES (${_q(vodId)}, ${_q(row.playUrl)}, '
            '${_q(row.siteId)})',
          );
        }
        batch.add(
          'INSERT OR REPLACE INTO video_category (vod_id, main_category) '
          'VALUES (${_q(vodId)}, ${_q(row.categoryName)})',
        );
      }
      if (batch.isNotEmpty) await executor.executeBatch(batch);
      return WhosMergeResult(
        ok: true,
        dbPath: dbPath,
        videosAdded: added,
        videosUpdated: updated,
        videosSkipped: skipped,
      );
    } catch (error) {
      return WhosMergeResult(
        ok: false,
        dbPath: dbPath,
        error:
            '蜘蛛站落库失败：${error.toString().split('\n').first}。'
            '取到的数据还在工作区，下次爬取会重试落库。',
      );
    } finally {
      await executor?.close();
    }
  }
}
