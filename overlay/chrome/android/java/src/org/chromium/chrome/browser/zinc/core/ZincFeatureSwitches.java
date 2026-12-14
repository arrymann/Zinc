// Copyright 2026 The Zinc Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

package org.chromium.chrome.browser.zinc.core;

import org.chromium.build.annotations.NullMarked;
import org.chromium.build.annotations.Nullable;

import java.util.ArrayList;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * Adds Zinc's feature choices to the values of the --enable-features and --disable-features
 * switches, which the native FeatureList reads once when the browser process starts.
 *
 * <p>A feature that either switch already names is left alone, so a value set by hand (for example
 * in the debug command-line file) wins over Settings. Plain Java, so that it is unit tested without
 * a Chromium checkout.
 */
@NullMarked
public final class ZincFeatureSwitches {
    /** The new switch values. */
    public static final class Result {
        /** The new value of --enable-features, or null if it does not change. */
        public final @Nullable String enableFeatures;

        /** The new value of --disable-features, or null if it does not change. */
        public final @Nullable String disableFeatures;

        /** The features whose state the new values set, in the order they were given. */
        public final List<String> appliedFeatures;

        Result(
                @Nullable String enableFeatures,
                @Nullable String disableFeatures,
                List<String> appliedFeatures) {
            this.enableFeatures = enableFeatures;
            this.disableFeatures = disableFeatures;
            this.appliedFeatures = appliedFeatures;
        }
    }

    private ZincFeatureSwitches() {}

    /**
     * Merges feature choices into the current switch values.
     *
     * @param enableFeatures The current value of --enable-features, or null if it is not set.
     * @param disableFeatures The current value of --disable-features, or null if it is not set.
     * @param choices Whether Zinc wants each feature on, by feature name. Iteration order is kept.
     */
    public static Result merge(
            @Nullable String enableFeatures,
            @Nullable String disableFeatures,
            Map<String, Boolean> choices) {
        Set<String> named = new HashSet<>();
        addFeatureNames(enableFeatures, named);
        addFeatureNames(disableFeatures, named);

        List<String> toEnable = new ArrayList<>();
        List<String> toDisable = new ArrayList<>();
        List<String> applied = new ArrayList<>();
        for (Map.Entry<String, Boolean> choice : choices.entrySet()) {
            String feature = choice.getKey();
            if (named.contains(feature)) continue;
            if (choice.getValue()) {
                toEnable.add(feature);
            } else {
                toDisable.add(feature);
            }
            applied.add(feature);
        }
        return new Result(
                append(enableFeatures, toEnable),
                append(disableFeatures, toDisable),
                Collections.unmodifiableList(applied));
    }

    /**
     * Adds the names of the features in a feature list switch value to {@code names}. An entry
     * may be written "*Name", "Name&lt;Trial.Group" or "Name:param/value"; only the name counts.
     */
    static void addFeatureNames(@Nullable String value, Set<String> names) {
        if (value == null) return;
        for (String entry : value.split(",", -1)) {
            String name = entry.trim();
            if (name.startsWith("*")) name = name.substring(1);
            int end = name.length();
            int trial = name.indexOf('<');
            if (trial >= 0) end = Math.min(end, trial);
            int params = name.indexOf(':');
            if (params >= 0) end = Math.min(end, params);
            name = name.substring(0, end).trim();
            if (!name.isEmpty()) names.add(name);
        }
    }

    private static @Nullable String append(@Nullable String value, List<String> features) {
        if (features.isEmpty()) return null;
        String added = String.join(",", features);
        return value == null || value.trim().isEmpty() ? added : value + "," + added;
    }
}
