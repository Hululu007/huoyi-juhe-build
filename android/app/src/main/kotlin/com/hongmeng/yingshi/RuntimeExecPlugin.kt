package com.hongmeng.yingshi

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import org.json.JSONObject

/**
 * 独立进程执行桥（juhe/runtime_exec）：跑从插件包解压出来的本地
 * 可执行文件，首个消费者是市场装的 DS Python 运行时（musl 独立
 * 进程解释器，见 lib/services/fxp/ds_python_runtime.dart）。
 *
 * 执行策略与 Bytevc2VerifyPlugin 的 runFfmpeg 同源：
 * 1. 先直跑目标文件（setExecutable 过的可执行位 + exec）；
 * 2. ProcessBuilder.start() 抛 IOException（权限/SELinux 拒）才
 *    退到 `/system/bin/linker64 + 包自带加载器 + 目标文件`（DS
 *    运行时包的加载器是 ld-musl，binaries.android 声明的那个）；
 * 3. 再不行试加载器直跑（ld-musl 本身是可执行格式的加载器）；
 * 4. 非零退出是结果不是重试理由，原样回退出码与输出。
 *
 * 通道方法：
 * - run {program, args, loader, env, cwd, stdin, timeoutMs}
 *   -> JSON {exitCode, stdout, stderr}（字符串回主线程）
 * - markExecutable {paths} -> JSON {ok}
 */
class RuntimeExecPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var channel: MethodChannel
    private lateinit var context: Context
    private val worker =
        Executors.newCachedThreadPool { runnable ->
            Thread(runnable, "runtime-exec")
        }
    private val main = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, CHANNEL)
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        worker.shutdownNow()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "run" -> run(call, result)
            "markExecutable" -> {
                val paths = call.argument<List<String>>("paths") ?: emptyList()
                var ok = true
                for (path in paths) {
                    val file = File(path)
                    if (!file.exists() || !file.setExecutable(true, false)) {
                        // 单个失败不整单翻：linker 退路不依赖可执行位。
                        if (!file.exists()) ok = false
                    }
                }
                result.success(JSONObject().put("ok", ok).toString())
            }
            else -> result.notImplemented()
        }
    }

    private fun run(call: MethodCall, result: MethodChannel.Result) {
        val program = call.argument<String>("program")
        if (program.isNullOrEmpty()) {
            result.error("BAD_ARGUMENT", "run needs a program path", null)
            return
        }
        val args = call.argument<List<String>>("args") ?: emptyList()
        val loader = call.argument<String>("loader") ?: ""
        val env = call.argument<Map<String, String>>("env") ?: emptyMap()
        val cwd = call.argument<String>("cwd")
        val stdinText = call.argument<String>("stdin")
        val timeoutMs = call.argument<Number>("timeoutMs")?.toLong()
            ?: DEFAULT_TIMEOUT_MS
        worker.execute {
            val outcome = try {
                runWithFallback(program, args, loader, env, cwd, stdinText, timeoutMs)
            } catch (error: Exception) {
                RunOutcome(-1, "", error.message ?: error.toString())
            }
            main.post { result.success(outcome.toJson()) }
        }
    }

    private data class RunOutcome(val exitCode: Int, val stdout: String, val stderr: String) {
        fun toJson(): String = JSONObject()
            .put("exitCode", exitCode)
            .put("stdout", stdout)
            .put("stderr", stderr)
            .toString()
    }

    private fun runWithFallback(
        program: String,
        args: List<String>,
        loader: String,
        env: Map<String, String>,
        cwd: String?,
        stdinText: String?,
        timeoutMs: Long,
    ): RunOutcome {
        val target = File(program)
        // 解压落盘的文件默认没有可执行位，先补上（失败不挡：还有
        // linker 退路）。
        if (target.exists()) target.setExecutable(true, false)
        val direct = listOf(program) + args
        try {
            return runCaptured(direct, env, cwd, stdinText, timeoutMs)
        } catch (error: IOException) {
            val loaderFile = File(loader)
            if (loader.isEmpty() || !loaderFile.exists()) throw error
            loaderFile.setExecutable(true, false)
            val linker = File("/system/bin/linker64").takeIf { it.exists() }
                ?: File("/system/bin/linker").takeIf { it.exists() }
            if (linker != null) {
                try {
                    return runCaptured(
                        listOf(linker.absolutePath, loader, program) + args,
                        env, cwd, stdinText, timeoutMs,
                    )
                } catch (_: IOException) {
                    // 继续试加载器直跑。
                }
            }
            return runCaptured(listOf(loader, program) + args, env, cwd, stdinText, timeoutMs)
        }
    }

    /** 跑一条命令，stdout/stderr 分开收（各截到上限），stdin 写完即关。 */
    private fun runCaptured(
        command: List<String>,
        env: Map<String, String>,
        cwd: String?,
        stdinText: String?,
        timeoutMs: Long,
    ): RunOutcome {
        val builder = ProcessBuilder(command)
        if (!cwd.isNullOrEmpty()) builder.directory(File(cwd))
        val environment = builder.environment()
        for ((key, value) in env) environment[key] = value
        val process = builder.start()
        val stdout = StringBuilder()
        val stderr = StringBuilder()
        val outReader = pump(process.inputStream.bufferedReader(), stdout, "stdout")
        val errReader = pump(process.errorStream.bufferedReader(), stderr, "stderr")
        var interrupted = false
        try {
            if (stdinText != null) {
                try {
                    process.outputStream.bufferedWriter().use { writer ->
                        writer.write(stdinText)
                    }
                } catch (_: IOException) {
                    // 进程提前退出时写 stdin 会断管，结果以退出码为准。
                }
            } else {
                try {
                    process.outputStream.close()
                } catch (_: IOException) {
                }
            }
            if (!process.waitFor(timeoutMs, TimeUnit.MILLISECONDS)) {
                process.destroyForcibly()
                throw IllegalStateException("运行超时（${timeoutMs}ms），已终止")
            }
            outReader.join(CLEANUP_TIMEOUT_MS)
            errReader.join(CLEANUP_TIMEOUT_MS)
            return RunOutcome(
                process.exitValue(),
                synchronized(stdout) { stdout.toString() },
                synchronized(stderr) { stderr.toString() },
            )
        } catch (error: InterruptedException) {
            interrupted = true
            throw error
        } finally {
            process.destroyForcibly()
            try {
                process.waitFor(CLEANUP_TIMEOUT_MS, TimeUnit.MILLISECONDS)
            } catch (_: InterruptedException) {
                interrupted = true
            }
            if (interrupted) Thread.currentThread().interrupt()
        }
    }

    private fun pump(
        reader: java.io.BufferedReader,
        sink: StringBuilder,
        name: String,
    ): Thread {
        val thread = Thread({
            try {
                reader.use { buffered ->
                    val buffer = CharArray(2048)
                    while (true) {
                        val count = buffered.read(buffer)
                        if (count < 0) break
                        synchronized(sink) {
                            val kept = minOf(count, MAX_OUTPUT_CHARS - sink.length)
                            if (kept > 0) sink.append(buffer, 0, kept)
                        }
                    }
                }
            } catch (_: IOException) {
                // 进程被杀/关管会打断读，结果以退出码为准。
            }
        }, "runtime-exec-$name")
        thread.isDaemon = true
        thread.start()
        return thread
    }

    companion object {
        private const val CHANNEL = "juhe/runtime_exec"
        private const val DEFAULT_TIMEOUT_MS = 120_000L
        private const val CLEANUP_TIMEOUT_MS = 2_000L
        private const val MAX_OUTPUT_CHARS = 512 * 1024
    }
}
