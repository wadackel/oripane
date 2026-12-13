/**
 * The half-folded layout: when the phone stands half folded with the crease across, like a laptop,
 * the stream takes the part above the crease and a trackpad the part below. What counts as that
 * posture, and how long it must hold before the layout follows it.
 */
package dev.wadackel.oripane

import androidx.window.layout.DisplayFeature
import androidx.window.layout.FoldingFeature

/**
 * The crease across the window, from [top] to [bottom] in the window's pixels: the stream ends above
 * it, the trackpad starts below it. It holds for a window [windowHeight] pixels tall only: a turn
 * reaches the layout before the posture that follows it has settled.
 */
data class Crease(val top: Int, val bottom: Int, val windowHeight: Int)

/**
 * The crease of a fold standing half open across the window, as a laptop's lid, or null. A book
 * held half open (the crease running down) and a phone opened flat keep the full screen, as does a
 * crease that leaves no room on either side of it.
 */
fun halfFoldedCrease(features: List<DisplayFeature>, windowHeight: Int): Crease? =
    features.filterIsInstance<FoldingFeature>()
        .firstOrNull { it.state == FoldingFeature.State.HALF_OPENED && it.orientation == FoldingFeature.Orientation.HORIZONTAL }
        ?.bounds
        ?.takeIf { it.top > 0 && it.bottom < windowHeight }
        ?.let { Crease(it.top, it.bottom, windowHeight) }

/**
 * How long a posture holds before the layout follows it, either way. A phone held in the hand
 * bends a little and passes through half open on its way flat; the layout must not flip for that.
 */
const val POSTURE_SETTLE_MS = 600L
