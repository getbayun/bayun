package com.getbayun.app

import android.app.Application
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.annotation.Keep
import androidx.work.Configuration
import com.github.dart_lang.jni_flutter.JniFlutterPlugin
import com.it_nomads.fluttersecurestorage.FlutterSecureStoragePlugin
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugins.sharedpreferences.SharedPreferencesPlugin

class BayunApplication : Application(), Configuration.Provider {
    // By default only 20 tasks reach the system. The looks for new chapters fill them all, and progress never goes out.
    // Android allows no more than 50 here.
    override val workManagerConfiguration = Configuration.Builder().setMaxSchedulerLimit(50).build()

    override fun onCreate() {
        super.onCreate()
        ThisDevice.app = this
        // Its class loads the library that Dart calls Kotlin with. Without a screen nothing else would.
        Class.forName("com.github.dart_lang.jni.JniPlugin")
    }
}

/** What Dart has to know about the device. Called by `downloads_device.dart`. */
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

    /** The name of a `DeviceNetwork` in Dart. */
    @Keep
    @JvmStatic
    fun network(): String {
        val networks = app.getSystemService(ConnectivityManager::class.java)
        val now = networks.getNetworkCapabilities(networks.activeNetwork)
        return when {
            now == null -> "none"
            now.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
            else -> "other"
        }
    }
}

/**
 * Gives the token to work in the background. background_downloader calls Dart before every task in
 * an engine without plugins, so that code adds those that it needs (ADR-0097, ADR-0098).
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
        // The folder of the database comes from it.
        if (!plugins.has(JniFlutterPlugin::class.java)) plugins.add(JniFlutterPlugin())
    }
}
