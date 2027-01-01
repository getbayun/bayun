// SPDX-License-Identifier: MPL-2.0

package com.getbayun.installer

import android.app.Activity
import android.app.Application
import android.os.Bundle

/** Knows whether the person sees the app. Used only on the main thread. */
class Screen : Application.ActivityLifecycleCallbacks {
    private var shown: Activity? = null
    private var waiting: ((Activity) -> Unit)? = null

    /** Runs [action] now, or when the person comes back to the app. */
    fun whenShown(action: (Activity) -> Unit) {
        val activity = shown
        if (activity == null) waiting = action else action(activity)
    }

    /** Forgets what waits for the person. */
    fun forget() {
        waiting = null
    }

    override fun onActivityResumed(activity: Activity) {
        shown = activity
        val action = waiting ?: return
        waiting = null
        action(activity)
    }

    override fun onActivityPaused(activity: Activity) {
        if (shown === activity) shown = null
    }

    override fun onActivityCreated(
        activity: Activity,
        savedInstanceState: Bundle?,
    ) = Unit

    override fun onActivityStarted(activity: Activity) = Unit

    override fun onActivityStopped(activity: Activity) = Unit

    override fun onActivitySaveInstanceState(
        activity: Activity,
        outState: Bundle,
    ) = Unit

    override fun onActivityDestroyed(activity: Activity) = Unit
}
