// Copyright 2026 The Zinc Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

package org.chromium.chrome.browser.zinc.core;

import static org.junit.Assert.assertEquals;
import static org.junit.Assert.assertNull;

import org.junit.Test;
import org.junit.runner.RunWith;
import org.junit.runners.BlockJUnit4ClassRunner;

import java.util.Arrays;
import java.util.Collections;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Set;

/** Unit tests for {@link ZincFeatureSwitches}. */
@RunWith(BlockJUnit4ClassRunner.class)
public class ZincFeatureSwitchesTest {
    /** Choices A on, B off, C on, in that order. */
    private static Map<String, Boolean> abc() {
        Map<String, Boolean> choices = new LinkedHashMap<>();
        choices.put("A", true);
        choices.put("B", false);
        choices.put("C", true);
        return choices;
    }

    @Test
    public void testNoSwitchesYet() {
        ZincFeatureSwitches.Result result = ZincFeatureSwitches.merge(null, null, abc());
        assertEquals("A,C", result.enableFeatures);
        assertEquals("B", result.disableFeatures);
        assertEquals(Arrays.asList("A", "B", "C"), result.appliedFeatures);
    }

    @Test
    public void testAppendsToExistingValues() {
        ZincFeatureSwitches.Result result = ZincFeatureSwitches.merge("X,Y", "Z", abc());
        assertEquals("X,Y,A,C", result.enableFeatures);
        assertEquals("Z,B", result.disableFeatures);
        assertEquals(Arrays.asList("A", "B", "C"), result.appliedFeatures);
    }

    @Test
    public void testFeatureNamedByHandWins() {
        // A is disabled by hand although Zinc wants it on; B is enabled by hand.
        ZincFeatureSwitches.Result result = ZincFeatureSwitches.merge("B", "A", abc());
        assertEquals("B,C", result.enableFeatures);
        assertNull(result.disableFeatures);
        assertEquals(Collections.singletonList("C"), result.appliedFeatures);
    }

    @Test
    public void testNothingToChange() {
        ZincFeatureSwitches.Result result = ZincFeatureSwitches.merge("A,C", "B", abc());
        assertNull(result.enableFeatures);
        assertNull(result.disableFeatures);
        assertEquals(Collections.emptyList(), result.appliedFeatures);
    }

    @Test
    public void testEmptyValuesAreReplaced() {
        ZincFeatureSwitches.Result result = ZincFeatureSwitches.merge("", " ", abc());
        assertEquals("A,C", result.enableFeatures);
        assertEquals("B", result.disableFeatures);
    }

    @Test
    public void testNoChoices() {
        ZincFeatureSwitches.Result result =
                ZincFeatureSwitches.merge("X", "Y", new LinkedHashMap<>());
        assertNull(result.enableFeatures);
        assertNull(result.disableFeatures);
        assertEquals(Collections.emptyList(), result.appliedFeatures);
    }

    @Test
    public void testFeatureNamesIgnoreTrialsParamsAndStars() {
        Set<String> names = new HashSet<>();
        ZincFeatureSwitches.addFeatureNames(
                " A<Trial.Group , *B,C:p1/v1/p2/v2,D<Trial:p/v,,E ", names);
        assertEquals(new HashSet<>(Arrays.asList("A", "B", "C", "D", "E")), names);
    }

    @Test
    public void testTrialSuffixDoesNotHideAChoice() {
        // "AB<Trial" names AB, not A.
        ZincFeatureSwitches.Result result = ZincFeatureSwitches.merge("AB<Trial", null, abc());
        assertEquals("AB<Trial,A,C", result.enableFeatures);
        assertEquals(Arrays.asList("A", "B", "C"), result.appliedFeatures);
    }
}
