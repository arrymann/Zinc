// Copyright 2026 The Zinc Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

package org.chromium.chrome.browser.zinc;

import androidx.annotation.IntDef;

import org.chromium.base.CommandLine;
import org.chromium.build.annotations.NullMarked;
import org.chromium.build.annotations.Nullable;
import org.chromium.chrome.browser.flags.ChromeFeatureList;
import org.chromium.chrome.browser.preferences.ChromePreferenceKeys;
import org.chromium.chrome.browser.preferences.ChromeSharedPreferences;
import org.chromium.chrome.browser.zinc.core.ZincFeatureSwitches;
import org.chromium.components.cached_flags.CachedFlagsSharedPreferences;

import java.lang.annotation.Retention;
import java.lang.annotation.RetentionPolicy;
import java.util.Collections;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Set;

/**
 * The choices on Settings > Performance.
 *
 * <p>They are stored in Chrome's app-level SharedPreferences rather than the profile's PrefService
 * because they are needed before the native library starts: {@link #applyToCommandLine} turns the
 * feature options into --enable-features and --disable-features switches when the browser process
 * starts. A change therefore takes effect the next time Zinc starts.
 */
@NullMarked
public final class ZincPerformancePrefs {
    /** The options that turn a Chromium feature on or off. All of them are on by default. */
    @IntDef({
        FeatureOption.FASTER_STARTUP,
        FeatureOption.LIGHTER_TAB_RESTORE,
        FeatureOption.PRECONNECT_NEW_TABS
    })
    @Retention(RetentionPolicy.SOURCE)
    public @interface FeatureOption {
        /** AndroidStartupImprovements: set up rarely used tools after the first page shows. */
        int FASTER_STARTUP = 0;

        /** ClankStartupTabOptimizations: do less work for each tab restored at startup. */
        int LIGHTER_TAB_RESTORE = 1;

        /** PreconnectOnTabCreation: connect to a new tab's site while the tab is created. */
        int PRECONNECT_NEW_TABS = 2;

        int NUM_ENTRIES = 3;
    }

    // Indexed by FeatureOption.
    private static final String[] PREF_KEYS = {
        ChromePreferenceKeys.ZINC_FASTER_STARTUP,
        ChromePreferenceKeys.ZINC_LIGHTER_TAB_RESTORE,
        ChromePreferenceKeys.ZINC_PRECONNECT_NEW_TABS,
    };
    private static final String[] FEATURES = {
        ChromeFeatureList.ANDROID_STARTUP_IMPROVEMENTS,
        ChromeFeatureList.CLANK_STARTUP_TAB_OPTIMIZATIONS,
        ChromeFeatureList.PRECONNECT_ON_TAB_CREATION,
    };
    // Whether Java code reads the feature through a CachedFlag (see ChromeFeatureList), whose value
    // is read from SharedPreferences before the native library starts.
    private static final boolean[] IS_CACHED_FLAG = {true, true, false};

    private static final String ENABLE_FEATURES_SWITCH = "enable-features";
    private static final String DISABLE_FEATURES_SWITCH = "disable-features";

    /** The features whose state this process set from Settings in {@link #applyToCommandLine}. */
    private static Set<String> sAppliedFeatures = Collections.emptySet();

    private ZincPerformancePrefs() {}

    /** Returns whether a feature option is on. */
    public static boolean isEnabled(@FeatureOption int option) {
        return ChromeSharedPreferences.getInstance().readBoolean(PREF_KEYS[option], true);
    }

    /** Turns a feature option on or off. It takes effect the next time Zinc starts. */
    public static void setEnabled(@FeatureOption int option, boolean enabled) {
        ChromeSharedPreferences.getInstance().writeBoolean(PREF_KEYS[option], enabled);

        // Java code reads a CachedFlag before the native library starts, from a value that Chrome
        // stores at the end of each startup. Store the new value now, so that the next start reads
        // the same value as the switch gives the native library. A feature named on the command
        // line by hand keeps its value there, and Chrome caches that one.
        String feature = FEATURES[option];
        if (IS_CACHED_FLAG[option] && sAppliedFeatures.contains(feature)) {
            CachedFlagsSharedPreferences.getInstance()
                    .writeBoolean(
                            CachedFlagsSharedPreferences.FLAGS_CACHED.createKey(feature), enabled);
        }
    }

    /**
     * Returns whether Zinc shows a New Tab page instead of the last active tab when it is opened
     * from the launcher. Off by default.
     */
    public static boolean isOpenToNewTabEnabled() {
        return ChromeSharedPreferences.getInstance()
                .readBoolean(ChromePreferenceKeys.ZINC_OPEN_TO_NEW_TAB, false);
    }

    /** Sets {@link #isOpenToNewTabEnabled}. It takes effect the next time Zinc starts. */
    public static void setOpenToNewTabEnabled(boolean enabled) {
        ChromeSharedPreferences.getInstance()
                .writeBoolean(ChromePreferenceKeys.ZINC_OPEN_TO_NEW_TAB, enabled);
    }

    /**
     * Adds a switch for every feature option to the command line. Called once, when the browser
     * process starts and before the native library reads the command line.
     */
    public static void applyToCommandLine() {
        CommandLine commandLine = CommandLine.getInstance();
        Map<String, Boolean> choices = new LinkedHashMap<>();
        for (int option = 0; option < FeatureOption.NUM_ENTRIES; option++) {
            choices.put(FEATURES[option], isEnabled(option));
        }
        ZincFeatureSwitches.Result result =
                ZincFeatureSwitches.merge(
                        commandLine.getSwitchValue(ENABLE_FEATURES_SWITCH),
                        commandLine.getSwitchValue(DISABLE_FEATURES_SWITCH),
                        choices);
        setSwitch(commandLine, ENABLE_FEATURES_SWITCH, result.enableFeatures);
        setSwitch(commandLine, DISABLE_FEATURES_SWITCH, result.disableFeatures);
        sAppliedFeatures = Collections.unmodifiableSet(new HashSet<>(result.appliedFeatures));
    }

    private static void setSwitch(CommandLine commandLine, String name, @Nullable String value) {
        if (value == null) return;
        // Replace the switch rather than add a second copy of it.
        commandLine.removeSwitch(name);
        commandLine.appendSwitchWithValue(name, value);
    }
}
