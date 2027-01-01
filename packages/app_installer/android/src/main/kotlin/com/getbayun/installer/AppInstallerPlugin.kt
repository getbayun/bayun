// SPDX-License-Identifier: MPL-2.0

package com.getbayun.installer

import android.app.Application
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/** Connects [Installer] with `app_installer.dart`. */
class AppInstallerPlugin :
    FlutterPlugin,
    MethodChannel.MethodCallHandler {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private lateinit var context: Context
    private lateinit var channel: MethodChannel
    private lateinit var installer: Installer
    private val screen = Screen()

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        // The engine starts before its activity is shown, so this doesn't miss anything.
        (context as Application).registerActivityLifecycleCallbacks(screen)
        installer = Installer(context, screen)
        channel = MethodChannel(binding.binaryMessenger, "com.getbayun/installer")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        worker.shutdown()
        (context as Application).unregisterActivityLifecycleCallbacks(screen)
    }

    override fun onMethodCall(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        when (call.method) {
            "installed" -> result.success(installed())
            "install" -> install(call, result)
            "cancel" -> {
                installer.cancel()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun installed(): Map<String, Any?> {
        val info = context.packageManager.getPackageInfo(context.packageName, 0)
        val code =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                info.longVersionCode
            } else {
                @Suppress("DEPRECATION")
                info.versionCode.toLong()
            }
        return mapOf(
            "version" to info.versionName,
            "versionCode" to code,
            "processors" to Build.SUPPORTED_ABIS.toList(),
        )
    }

    private fun install(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val apk = File(call.argument<String>("path")!!)
        val size = call.argument<Number>("size")!!.toLong()
        val sha256 = call.argument<String>("sha256")!!
        // Copying tens of megabytes would stop the screen.
        worker.execute {
            installer.install(apk, size, sha256) { problem ->
                main.post {
                    if (problem == null) result.success(null) else result.error(problem.code, problem.message, null)
                }
            }
        }
    }
}
