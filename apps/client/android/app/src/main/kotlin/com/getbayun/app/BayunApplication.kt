package com.getbayun.app

import android.app.Application
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.annotation.Keep
import com.it_nomads.fluttersecurestorage.FlutterSecureStoragePlugin
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugins.sharedpreferences.SharedPreferencesPlugin

class BayunApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        ThisDevice.app = this
        // Its class loads the library that Dart calls Kotlin with. Without a screen nothing else would.
        Class.forName("com.github.dart_lang.jni.JniPlugin")
    }
}

/** For the help about devices that stop apps in the background. Called from Dart by `downloads_device.dart`. */
@Keep
object ThisDevice {
    internal lateinit var app: Context

    @Keep
    @JvmStatic
    fun maker(): String = Build.MANUFACTURER

    /** Opens the page of this app, where the battery settings are. */
    @Keep
    @JvmStatic
    fun openSettings() {
        val page = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", app.packageName, null))
        app.startActivity(page.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}

/**
 * Gives the token to downloads in the background. background_downloader calls Dart before every
 * download in an engine without plugins, so that code adds those that it needs (ADR-0097).
 */
@Keep
object BackgroundPlugins {
    /** Called from Dart by `downloads_device.dart`, on the main thread. */
    @Keep
    @JvmStatic
    fun attach(engineId: Long) {
        val plugins = FlutterEngine.engineForId(engineId)?.plugins ?: return
        if (!plugins.has(FlutterSecureStoragePlugin::class.java)) plugins.add(FlutterSecureStoragePlugin())
        if (!plugins.has(SharedPreferencesPlugin::class.java)) plugins.add(SharedPreferencesPlugin())
    }
}
