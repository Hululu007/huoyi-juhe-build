import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// whos.tv 取页层（一键爬取专用）。
///
/// whos.tv 直连被 Cloudflare 挡，全部页面经 validator.nu 取源码
/// （2026-11-21 起实证的唯一路线，规格见 mjv_whos_crawl 的
/// HANDOVER 第十一节）：GET validator.nu/?doc=<URL 编码目标页>
/// &showsource=yes&out=json，取返回 JSON 的 source.code。
///
/// 铁律：取页失败回 null，调用方拿到 null **绝不许写完成标记**，
/// 该页留待下轮/下次续跑——全线断点不丢页靠这一条。
abstract class WhosSourceFetcher {
  /// 取 [targetUrl] 的页面源码；失败（重试耗尽/源码长度不达标）
  /// 回 null。[minLength] 是本数据面的源码长度门槛（列表页
  /// 10000、其余页 5000，照现行脚本口径）。
  Future<String?> fetch(String targetUrl, {required int minLength});
}

/// 取页失败原因分类（给界面翻中文提示用）。
enum WhosFetchFailureKind {
  /// 一次都没连上/超时：多半是本机没网或没梯子。
  network,

  /// validator 回了非 200（502 是常态：validator 端或出口问题）。
  badStatus,

  /// 回了 200 但源码为空/过短：被盾或页面异常。
  shielded,
}

class WhosFetchFailure {
  const WhosFetchFailure(this.kind, this.detail);

  final WhosFetchFailureKind kind;
  final String detail;
}

/// validator.nu 实现：iPhone UA、单次超时 90 秒、最多 3 次、
/// 失败间隔 2+i*3 秒（照现行脚本 fetch_source/fetch_url）。
class ValidatorWhosFetcher implements WhosSourceFetcher {
  ValidatorWhosFetcher({
    http.Client? client,
    Future<void> Function(Duration)? sleep,
    this.timeout = const Duration(seconds: 90),
    this.tries = 3,
  }) : _client = client ?? http.Client(),
       _sleep = sleep ?? Future.delayed;

  static const userAgent =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 '
      'Mobile/15E148 Safari/604.1';

  static const validatorBase = 'https://validator.nu/';

  final http.Client _client;
  final Future<void> Function(Duration) _sleep;
  final Duration timeout;
  final int tries;

  /// 最近一次取页失败的原因（成功后清零）。服务层据此在连续
  /// 失败时给中文提示，单个页失败不打扰。
  WhosFetchFailure? lastFailure;

  /// 每次尝试失败时的日志钩子（重试过程如实打进爬取日志：
  /// 第几次、什么错、等几秒重试——不许静默重试）。
  void Function(String message)? onAttemptLog;

  /// 拼 validator 请求地址（doc 参数全编码，照 quote(safe='')）。
  static String validatorUrlFor(String targetUrl) {
    return '$validatorBase?doc=${Uri.encodeComponent(targetUrl)}'
        '&showsource=yes&out=json';
  }

  @override
  Future<String?> fetch(String targetUrl, {required int minLength}) async {
    final url = Uri.parse(validatorUrlFor(targetUrl));
    for (var i = 0; i < tries; i++) {
      try {
        final resp = await _client
            .get(url, headers: {'User-Agent': userAgent})
            .timeout(timeout);
        if (resp.statusCode == 200) {
          final code = _extractSourceCode(resp.body);
          if (code != null && code.length >= minLength) {
            lastFailure = null;
            return code;
          }
          lastFailure = WhosFetchFailure(
            WhosFetchFailureKind.shielded,
            '源码为空或过短（${code?.length ?? 0} 字节）',
          );
        } else {
          lastFailure = WhosFetchFailure(
            WhosFetchFailureKind.badStatus,
            'validator 回 HTTP ${resp.statusCode}',
          );
        }
      } catch (e) {
        lastFailure = WhosFetchFailure(
          WhosFetchFailureKind.network,
          e.toString().split('\n').first,
        );
      }
      if (i + 1 < tries) {
        onAttemptLog?.call(
          '取页第 ${i + 1} 次失败（${lastFailure?.detail ?? '未知原因'}），'
          '${2 + i * 3} 秒后重试：$targetUrl',
        );
        await _sleep(Duration(seconds: 2 + i * 3));
      }
    }
    return null;
  }

  /// validator JSON 里取 source.code；结构不对回 null。
  static String? _extractSourceCode(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map) return null;
      final source = decoded['source'];
      if (source is! Map) return null;
      final code = source['code'];
      return code is String ? code : null;
    } catch (_) {
      return null;
    }
  }
}
