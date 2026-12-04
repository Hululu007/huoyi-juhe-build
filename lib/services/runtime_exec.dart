import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 独立进程执行桥（原生 RuntimeExecPlugin，通道 `juhe/runtime_exec`）：
/// 跑从插件包解压出来的本地可执行文件（如 DS Python 运行时的
/// musl 解释器）。安卓侧的执行策略与 Bytevc2VerifyPlugin 同源：
/// 先直跑目标文件，ProcessBuilder.start() 抛 IOException（权限/
/// SELinux 拒）才退到 `/system/bin/linker64 + 加载器 + 目标文件`，
/// 非零退出是结果不是重试理由。
///
/// 桌面/测试不在本桥范围：非安卓平台直接返回不可用结果；单测用
/// [runForTest] 注入假执行。
class RuntimeExecResult {
  const RuntimeExecResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });

  /// 进程退出码；-1 = 没跑起来（桥不可用/启动失败，细节在 stderr）。
  final int exitCode;
  final String stdout;
  final String stderr;

  bool get ok => exitCode == 0;

  /// 给人看的一行摘要：成功取 stdout 首行，失败带退出码与 stderr
  /// 尾巴（截断，不露长堆栈）。
  String get summary {
    if (ok) {
      final first = stdout.trim().split('\n').firstOrNull ?? '';
      return first;
    }
    final tail = stderr.trim();
    final brief = tail.length > 200 ? '…${tail.substring(tail.length - 200)}' : tail;
    return '退出码 $exitCode${brief.isEmpty ? '' : '：$brief'}';
  }
}

class RuntimeExec {
  RuntimeExec._();

  static const MethodChannel _channel = MethodChannel('juhe/runtime_exec');

  /// 测试注入：非空时所有执行走它（参数与 [run] 同）。
  @visibleForTesting
  static Future<RuntimeExecResult> Function({
    required String program,
    required List<String> args,
    String loader,
    Map<String, String> env,
    String? cwd,
    String? stdinText,
    Duration timeout,
  })? runForTest;

  /// 跑一个解压出来的可执行文件。
  ///
  /// [program] 是目标文件绝对路径；[loader] 非空时作为退路加载器
  /// （DS 运行时包的 musl ld）。[env] 是要叠加进进程环境变量的键
  /// 值（在系统环境之上覆盖同名键）。[stdinText] 写完即关 stdin。
  static Future<RuntimeExecResult> run({
    required String program,
    required List<String> args,
    String loader = '',
    Map<String, String> env = const {},
    String? cwd,
    String? stdinText,
    Duration timeout = const Duration(seconds: 120),
  }) async {
    final hook = runForTest;
    if (hook != null) {
      return hook(
        program: program,
        args: args,
        loader: loader,
        env: env,
        cwd: cwd,
        stdinText: stdinText,
        timeout: timeout,
      );
    }
    if (!Platform.isAndroid) {
      return const RuntimeExecResult(
        exitCode: -1,
        stdout: '',
        stderr: '独立进程运行时只支持 Android',
      );
    }
    try {
      final raw = await _channel.invokeMethod<String>('run', {
        'program': program,
        'args': args,
        'loader': loader,
        'env': env,
        'cwd': cwd,
        'stdin': stdinText,
        'timeoutMs': timeout.inMilliseconds,
      });
      final decoded = jsonDecode(raw ?? '{}');
      if (decoded is Map) {
        return RuntimeExecResult(
          exitCode: (decoded['exitCode'] as num?)?.toInt() ?? -1,
          stdout: '${decoded['stdout'] ?? ''}',
          stderr: '${decoded['stderr'] ?? ''}',
        );
      }
      return const RuntimeExecResult(
        exitCode: -1,
        stdout: '',
        stderr: '执行桥返回异常',
      );
    } on PlatformException catch (error) {
      return RuntimeExecResult(
        exitCode: -1,
        stdout: '',
        stderr: error.message ?? '执行桥调用失败',
      );
    } catch (error) {
      return RuntimeExecResult(exitCode: -1, stdout: '', stderr: '$error');
    }
  }

  /// 给解压出来的文件加可执行位（安装后调；失败不致命——linker
  /// 退路不依赖它，所以只回 bool 不抛）。
  static Future<bool> markExecutable(List<String> paths) async {
    if (!Platform.isAndroid) return false;
    try {
      final raw = await _channel.invokeMethod<String>('markExecutable', {
        'paths': paths,
      });
      final decoded = jsonDecode(raw ?? '{}');
      return decoded is Map && decoded['ok'] == true;
    } catch (_) {
      return false;
    }
  }
}
