// Copyright 2026 The Zinc Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

package org.chromium.chrome.browser.zinc;

import android.content.Context;
import android.os.Bundle;

import androidx.appcompat.app.AlertDialog;
import androidx.preference.Preference;
import androidx.preference.PreferenceScreen;

import org.chromium.base.DeviceInfo;
import org.chromium.base.supplier.MonotonicObservableSupplier;
import org.chromium.base.supplier.ObservableSuppliers;
import org.chromium.base.supplier.SettableMonotonicObservableSupplier;
import org.chromium.build.annotations.NullMarked;
import org.chromium.build.annotations.Nullable;
import org.chromium.chrome.R;
import org.chromium.chrome.browser.lifetime.ApplicationLifetime;
import org.chromium.chrome.browser.preferences.Pref;
import org.chromium.chrome.browser.settings.ChromeBaseSettingsFragment;
import org.chromium.chrome.browser.settings.ChromeManagedPreferenceDelegate;
import org.chromium.components.browser_ui.settings.ChromeSwitchPreference;
import org.chromium.components.browser_ui.settings.SettingsUtils;
import org.chromium.components.prefs.PrefService;
import org.chromium.components.user_prefs.UserPrefs;

/**
 * Settings > Performance: options that make Zinc and new tabs open faster. See {@link
 * ZincPerformancePrefs}. Except for the Discover feed, the options take effect when Zinc restarts,
 * which the page offers to do.
 */
@NullMarked
public class ZincPerformanceSettings extends ChromeBaseSettingsFragment {
    static final String PREF_FASTER_STARTUP = "zinc_faster_startup";
    static final String PREF_LIGHTER_TAB_RESTORE = "zinc_lighter_tab_restore";
    static final String PREF_OPEN_TO_NEW_TAB = "zinc_open_to_new_tab";
    static final String PREF_PRECONNECT_NEW_TABS = "zinc_preconnect_new_tabs";
    static final String PREF_DISCOVER_FEED = "zinc_discover_feed";
    static final String PREF_RESTART = "zinc_restart";

    private final SettableMonotonicObservableSupplier<String> mPageTitle =
            ObservableSuppliers.createMonotonic();
    private @Nullable AlertDialog mDialog;

    @Override
    public void onCreatePreferences(@Nullable Bundle savedInstanceState, @Nullable String rootKey) {
        SettingsUtils.addPreferencesFromResource(this, R.xml.zinc_performance_preferences);
        mPageTitle.set(getTitle(getContext()));

        bindFeatureOption(
                PREF_FASTER_STARTUP, ZincPerformancePrefs.FeatureOption.FASTER_STARTUP);
        bindFeatureOption(
                PREF_LIGHTER_TAB_RESTORE, ZincPerformancePrefs.FeatureOption.LIGHTER_TAB_RESTORE);
        bindFeatureOption(
                PREF_PRECONNECT_NEW_TABS, ZincPerformancePrefs.FeatureOption.PRECONNECT_NEW_TABS);

        PreferenceScreen screen = getPreferenceScreen();
        ChromeSwitchPreference openToNewTab = findPreference(PREF_OPEN_TO_NEW_TAB);
        ChromeSwitchPreference discoverFeed = findPreference(PREF_DISCOVER_FEED);
        if (DeviceInfo.isDesktop()) {
            // On desktop-class devices Chrome neither shows a New Tab page at startup nor has the
            // Discover feed.
            screen.removePreference(openToNewTab);
            screen.removePreference(discoverFeed);
        } else {
            openToNewTab.setChecked(ZincPerformancePrefs.isOpenToNewTabEnabled());
            openToNewTab.setOnPreferenceChangeListener(
                    (pref, newValue) -> {
                        ZincPerformancePrefs.setOpenToNewTabEnabled((boolean) newValue);
                        return true;
                    });
            setUpDiscoverFeed(discoverFeed);
        }

        findPreference(PREF_RESTART)
                .setOnPreferenceClickListener(
                        pref -> {
                            confirmRestart();
                            return true;
                        });
    }

    @Override
    public void onDestroy() {
        if (mDialog != null) {
            mDialog.dismiss();
            mDialog = null;
        }
        super.onDestroy();
    }

    @Override
    public MonotonicObservableSupplier<String> getPageTitle() {
        return mPageTitle;
    }

    @Override
    public @AnimationType int getAnimationType() {
        return AnimationType.PROPERTY;
    }

    @Override
    public @Nullable String getMainMenuKey() {
        return "zinc_performance";
    }

    public static String getTitle(Context context) {
        return context.getString(R.string.zinc_performance_settings_title);
    }

    private void bindFeatureOption(
            String key, @ZincPerformancePrefs.FeatureOption int featureOption) {
        ChromeSwitchPreference pref = findPreference(key);
        pref.setChecked(ZincPerformancePrefs.isEnabled(featureOption));
        pref.setOnPreferenceChangeListener(
                (p, newValue) -> {
                    ZincPerformancePrefs.setEnabled(featureOption, (boolean) newValue);
                    return true;
                });
    }

    /**
     * The Discover feed is switched by the profile pref that the enterprise policy for it also
     * sets, and the New Tab page follows that pref right away.
     */
    private void setUpDiscoverFeed(ChromeSwitchPreference feedPref) {
        PrefService prefService = UserPrefs.get(getProfile());
        feedPref.setManagedPreferenceDelegate(
                new ChromeManagedPreferenceDelegate(getProfile()) {
                    @Override
                    public boolean isPreferenceControlledByPolicy(Preference preference) {
                        return prefService.isManagedPreference(Pref.ENABLE_SNIPPETS);
                    }
                });
        feedPref.setChecked(prefService.getBoolean(Pref.ENABLE_SNIPPETS));
        feedPref.setOnPreferenceChangeListener(
                (pref, newValue) -> {
                    prefService.setBoolean(Pref.ENABLE_SNIPPETS, (boolean) newValue);
                    return true;
                });
    }

    private void confirmRestart() {
        if (mDialog != null) mDialog.dismiss();
        mDialog =
                new AlertDialog.Builder(getContext(), R.style.ThemeOverlay_BrowserUI_AlertDialog)
                        .setTitle(R.string.zinc_performance_restart_dialog_title)
                        .setMessage(R.string.zinc_performance_restart_dialog_message)
                        .setPositiveButton(
                                R.string.zinc_performance_restart_button,
                                (dialog, which) ->
                                        ApplicationLifetime.terminate(/* restart= */ true))
                        .setNegativeButton(android.R.string.cancel, null)
                        .create();
        mDialog.show();
    }
}
