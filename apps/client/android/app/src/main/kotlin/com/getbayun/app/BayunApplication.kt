package com.getbayun.app

import android.app.Application
import androidx.annotation.Keep
import com.it_nomads.fluttersecurestorage.FlutterSecureStoragePlugin
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugins.sharedpreferences.SharedPreferencesPlugin

class BayunApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        // Its class loads the library that Dart calls Kotlin with. Without a screen nothing else would.
        Class.forName("com.github.dart_lang.jni.JniPlugin")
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
