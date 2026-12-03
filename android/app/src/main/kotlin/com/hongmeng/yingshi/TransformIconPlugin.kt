package com.hongmeng.yingshi

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * 变身包桌面图标桥（通道 fqapp/transform_icon）：图标走
 * activity-alias 正路——Manifest 里每个变身包一个别名（恰好一个
 * 启用），setLauncherIcon 按 Dart 给的登记表把目标别名启用、其余
 * 禁用，DONT_KILL_APP 不杀进程；回读校验启用中的别名确为目标才
 * 回 true。鸿蒙容器等环境拒掉组件状态变更时抛错，Dart 侧按中文
 * 原因处理（回滚或降级），不许假装切了。
 */
class TransformIconPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var channel: MethodChannel
    private var context: Context? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, "fqapp/transform_icon")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        context = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val ctx = context
        if (ctx == null) {
            result.error("no_context", "通道未附着到引擎", null)
            return
        }
        when (call.method) {
            "setLauncherIcon" -> {
                val alias = call.argument<String>("alias")
                val known = call.argument<List<String>>("knownAliases")
                if (alias == null || known == null || alias !in known) {
                    result.error("bad_alias", "未登记的图标别名", null)
                    return
                }
                try {
                    val pm = ctx.packageManager
                    for (suffix in known) {
                        val component = ComponentName(ctx, "${ctx.packageName}.$suffix")
                        val state = if (suffix == alias) {
                            PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                        } else {
                            PackageManager.COMPONENT_ENABLED_STATE_DISABLED
                        }
                        pm.setComponentEnabledSetting(
                            component,
                            state,
                            PackageManager.DONT_KILL_APP,
                        )
                    }
                    val readBack = pm.getComponentEnabledSetting(
                        ComponentName(ctx, "${ctx.packageName}.$alias"),
                    )
                    result.success(
                        readBack == PackageManager.COMPONENT_ENABLED_STATE_ENABLED ||
                            readBack == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT,
                    )
                } catch (error: Exception) {
                    result.error(
                        "icon_switch_failed",
                        error.javaClass.simpleName,
                        error.message,
                    )
                }
            }
            else -> result.notImplemented()
        }
    }
}
