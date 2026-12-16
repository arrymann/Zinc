// Copyright 2026 The Zinc Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

package org.chromium.chrome.browser.zinc;

import android.content.ComponentName;
import android.content.Context;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;

import org.chromium.base.ApplicationState;
import org.chromium.base.ApplicationStatus;
import org.chromium.base.ContextUtils;
import org.chromium.base.PackageManagerUtils;
import org.chromium.base.ThreadUtils;
import org.chromium.base.task.PostTask;
import org.chromium.base.task.TaskTraits;
import org.chromium.build.annotations.NullMarked;

/**
 * Keeps Zinc in the lists of apps that other apps show for opening a web link, such as the GitHub
 * app's for an Actions artifact.
 *
 * <p>Android leaves every browser but the default one out of those lists. The activity-alias
 * {@link #ALIAS} in AndroidManifest.xml takes web links in a way that Android does not count as a
 * browser, so Zinc is listed next to the default browser. When Zinc is the default browser, or no
 * browser is, Android lists Zinc itself, so the alias is turned off then rather than list Zinc
 * twice. The default browser can change in Android's settings while Zinc runs, so Zinc checks again
 * whenever it comes back to the foreground.
 */
@NullMarked
public final class ZincOpenWith {
    /** The activity-alias in AndroidManifest.xml. */
    static final String ALIAS = "org.chromium.chrome.browser.zinc.ZincOpenWithAlias";

    private static boolean sListening;

    private ZincOpenWith() {}

    /** Updates the alias now, and again whenever Zinc comes back to the foreground. */
    public static void startUpdating() {
        ThreadUtils.assertOnUiThread();
        if (!sListening) {
            sListening = true;
            ApplicationStatus.registerApplicationStateListener(
                    newState -> {
                        if (newState == ApplicationState.HAS_RUNNING_ACTIVITIES) update();
                    });
        }
        update();
    }

    private static void update() {
        PostTask.postTask(TaskTraits.BEST_EFFORT_MAY_BLOCK, ZincOpenWith::updateNow);
    }

    private static void updateNow() {
        Context context = ContextUtils.getApplicationContext();
        PackageManager packageManager = context.getPackageManager();
        ComponentName alias = new ComponentName(context, ALIAS);
        // The default state is the manifest's, which has the alias on.
        int newState =
                isOtherBrowserDefault(context)
                        ? PackageManager.COMPONENT_ENABLED_STATE_DEFAULT
                        : PackageManager.COMPONENT_ENABLED_STATE_DISABLED;
        try {
            if (packageManager.getComponentEnabledSetting(alias) != newState) {
                packageManager.setComponentEnabledSetting(
                        alias, newState, PackageManager.DONT_KILL_APP);
            }
        } catch (IllegalArgumentException e) {
            // The alias is missing from some test APKs.
        }
    }

    /**
     * Whether another app is the default browser. As in DefaultBrowserInfo: when no browser is the
     * default, Android resolves a web link to its chooser, which matched no intent filter.
     */
    private static boolean isOtherBrowserDefault(Context context) {
        ResolveInfo info = PackageManagerUtils.resolveDefaultWebBrowserActivity();
        return info != null
                && info.match != 0
                && info.activityInfo != null
                && !context.getPackageName().equals(info.activityInfo.packageName);
    }
}
