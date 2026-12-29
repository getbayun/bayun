// SPDX-License-Identifier: MPL-2.0

package com.getbayun.installer

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageInstaller
import android.content.pm.PackageInstaller.SessionParams
import android.os.Build
import androidx.core.content.ContextCompat
import androidx.core.content.IntentCompat
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import kotlin.concurrent.thread

/** Why the new version isn't installed. [code] is a name from `InstallProblem` in Dart. */
class Problem(
    val code: String,
    val message: String?,
)

/** Gives a new version of this app to Android. */
class Installer(
    private val context: Context,
) {
    private val installer = context.packageManager.packageInstaller

    /**
     * Installs [apk] when it has the right [size] and [sha256], and deletes the file.
     *
     * Android can update an app that it got from this app without a question. HyperOS refuses that, also
     * without a question, so then the second try asks for one.
     *
     * Android closes the app when it installs the new version, so [onEnd] usually gets only a problem.
     */
    fun install(
        apk: File,
        size: Long,
        sha256: String,
        onEnd: (Problem?) -> Unit,
    ) {
        val canSkipQuestion = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S
        start(apk, size, sha256, canSkipQuestion) { problem, wasAsked ->
            if (canSkipQuestion && !wasAsked && problem?.code == "unknown") {
                // The answer comes on the main thread, and copying would stop the screen.
                thread {
                    start(apk, size, sha256, canSkipQuestion = false) { second, _ ->
                        apk.delete()
                        onEnd(second)
                    }
                }
            } else {
                apk.delete()
                onEnd(problem)
            }
        }
    }

    /** Gives [apk] to Android once. [onEnd] also gets whether Android asked the person. */
    private fun start(
        apk: File,
        size: Long,
        sha256: String,
        canSkipQuestion: Boolean,
        onEnd: (Problem?, Boolean) -> Unit,
    ) {
        var session: PackageInstaller.Session? = null
        try {
            val id = installer.createSession(params(size, canSkipQuestion))
            session = installer.openSession(id)
            if (copy(apk, session, size) != sha256.lowercase()) {
                session.abandon()
                onEnd(Problem("damaged", "The checksum or the size is different"), false)
                return
            }
            session.commit(answerTo(id, onEnd).intentSender)
        } catch (error: IOException) {
            session?.abandon()
            // Android says it only in the text of the error.
            val isFull = error.message.orEmpty().contains("space", ignoreCase = true)
            onEnd(Problem(if (isFull) "noSpace" else "unknown", error.message), false)
        } catch (error: SecurityException) {
            session?.abandon()
            onEnd(Problem("blocked", error.message), false)
        } finally {
            session?.close()
        }
    }

    private fun params(
        size: Long,
        canSkipQuestion: Boolean,
    ) = SessionParams(SessionParams.MODE_FULL_INSTALL).apply {
        setAppPackageName(context.packageName)
        setSize(size)
        // Android decides whether it can really skip the question.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            setRequireUserAction(
                if (canSkipQuestion) {
                    SessionParams.USER_ACTION_NOT_REQUIRED
                } else {
                    SessionParams.USER_ACTION_REQUIRED
                },
            )
        }
    }

    /** Copies [apk] to [session] and returns the SHA-256 of what Android got. Empty when the size is different. */
    private fun copy(
        apk: File,
        session: PackageInstaller.Session,
        size: Long,
    ): String {
        if (apk.length() != size) return ""
        val digest = MessageDigest.getInstance("SHA-256")
        apk.inputStream().use { input ->
            session.openWrite("bayun.apk", 0, size).use { output ->
                val buffer = ByteArray(BUFFER)
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    digest.update(buffer, 0, count)
                    output.write(buffer, 0, count)
                }
                session.fsync(output)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    /** Waits for what Android says about the session [id]. */
    private fun answerTo(
        id: Int,
        onEnd: (Problem?, Boolean) -> Unit,
    ): PendingIntent {
        val action = "${context.packageName}.INSTALL_$id"
        val receiver =
            object : BroadcastReceiver() {
                private var wasAsked = false

                override fun onReceive(
                    context: Context,
                    intent: Intent,
                ) {
                    val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
                    if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
                        wasAsked = true
                        ask(intent)
                        return
                    }
                    context.unregisterReceiver(this)
                    onEnd(problem(status, intent, wasAsked), wasAsked)
                }
            }
        ContextCompat.registerReceiver(
            context,
            receiver,
            IntentFilter(action),
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        // Android adds its answer to the intent, so it has to be mutable.
        val mutable = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0
        val intent = Intent(action).setPackage(context.packageName)
        return PendingIntent.getBroadcast(context, id, intent, PendingIntent.FLAG_UPDATE_CURRENT or mutable)
    }

    /** Opens the question of Android. */
    private fun ask(answer: Intent) {
        val question = IntentCompat.getParcelableExtra(answer, Intent.EXTRA_INTENT, Intent::class.java) ?: return
        context.startActivity(question.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    private fun problem(
        status: Int,
        answer: Intent,
        wasAsked: Boolean,
    ): Problem? {
        // The name is in Android 16.1, newer than the SDK that Flutter builds with.
        val isUnregistered =
            answer.extras?.keySet().orEmpty().any { "DEVELOPER_VERIFICATION_FAILURE_REASON" in it }
        val code =
            when {
                status == PackageInstaller.STATUS_SUCCESS -> return null
                isUnregistered -> "blocked"
                // Without a question it wasn't the person who said no.
                status == PackageInstaller.STATUS_FAILURE_ABORTED && wasAsked -> "cancelled"
                status == PackageInstaller.STATUS_FAILURE_BLOCKED -> "blocked"
                status == PackageInstaller.STATUS_FAILURE_CONFLICT -> "otherKey"
                status == PackageInstaller.STATUS_FAILURE_STORAGE -> "noSpace"
                status == PackageInstaller.STATUS_FAILURE_INVALID -> "damaged"
                else -> "unknown"
            }
        return Problem(code, "$status: ${answer.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)}")
    }

    private companion object {
        const val BUFFER = 1 shl 16
    }
}
