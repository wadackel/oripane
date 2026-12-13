/**
 * The half-folded layout: when the phone stands half folded with the crease across, like a laptop,
 * the stream takes the part above the crease and a trackpad or the keyboard the part below. What
 * counts as that posture, how long it must hold before the layout follows it, how the screen splits
 * at it, and the switch between the trackpad and the keyboard.
 */
package dev.wadackel.oripane

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.layout
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.IntOffset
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

/**
 * Where the video and the parts over it go in the stream screen's box: all of it, or the part
 * above [fold]'s crease.
 */
fun BoxScope.videoArea(fold: Crease?): Modifier =
    if (fold == null) Modifier.fillMaxSize() else Modifier.align(Alignment.TopStart).pixelRows(0, fold.top)

/** The switch's words for what it brings up, the keyboard or the trackpad, as TalkBack reads them. */
const val TO_KEYBOARD = "Switch to keyboard"
const val TO_TRACKPAD = "Switch to trackpad"

/**
 * The part of the stream screen below [fold]'s crease, [height] pixels being the whole screen's.
 * With the trackpad: its surface drawn on the ground, a little in from the crease and the edges,
 * [touch] over the whole half, and in the surface's top corner the switch to the keyboard
 * ([onKeyboard]), off while not [enabled], as the menu's Show keyboard is while reconnecting. The
 * surface takes no touches; [touch] does. With the [keyboard]: the ground alone, which the system
 * keyboard and the key row cover from the screen's foot as far as they reach; the switch back is
 * the row's last key.
 */
@Composable
fun BoxScope.TrackpadHalf(fold: Crease, height: Int, keyboard: Boolean, onKeyboard: () -> Unit, enabled: Boolean = true, touch: @Composable () -> Unit) {
    Box(Modifier.align(Alignment.TopStart).pixelRows(fold.bottom, height - fold.bottom).background(Palette.bg)) {
        if (keyboard) return@Box
        Box(
            Modifier.fillMaxSize()
                .padding(start = Space.l, top = Space.m, end = Space.l, bottom = Space.l)
                .clip(RoundedCornerShape(Radius.surface))
                .background(Palette.surface1),
        )
        touch()
        // Over the touches, which it takes from the trackpad where it sits; its 36 dp circle 12 dp in from the surface's corner.
        RoundButton(R.drawable.ic_keyboard, TO_KEYBOARD, Modifier.align(Alignment.TopEnd).padding(top = Space.m + Space.xs, end = Space.l + Space.xs), enabled = enabled, onClick = onKeyboard)
    }
}

/**
 * Exactly [height] pixels tall, the parent's width, [top] pixels down from the top of a Box when
 * aligned to it. In pixels rather than dp, as the crease is measured, so the halves meet it exactly.
 */
private fun Modifier.pixelRows(top: Int, height: Int) = offset { IntOffset(0, top) }.layout { m, c ->
    val p = m.measure(Constraints.fixed(c.maxWidth, height))
    layout(p.width, p.height) { p.place(0, 0) }
}
