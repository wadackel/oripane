package dev.wadackel.oripane

import android.graphics.Rect
import androidx.window.layout.FoldingFeature
import com.google.common.truth.Truth.assertThat
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class HalfFoldedTest {
    private class Fold(
        override val state: FoldingFeature.State,
        override val orientation: FoldingFeature.Orientation,
        override val bounds: Rect,
    ) : FoldingFeature {
        override val isSeparating = false
        override val occlusionType = FoldingFeature.OcclusionType.NONE
    }

    private val across = Rect(0, 883, 2208, 884)

    @Test
    fun aFoldHalfOpenWithTheCreaseAcrossSplitsAtTheCrease() {
        val f = Fold(FoldingFeature.State.HALF_OPENED, FoldingFeature.Orientation.HORIZONTAL, across)
        assertThat(halfFoldedCrease(listOf(f), 1768)).isEqualTo(Crease(883, 884, 1768))
    }

    @Test
    fun openedFlatOrHeldAsABookKeepsTheFullScreen() {
        assertThat(halfFoldedCrease(listOf(Fold(FoldingFeature.State.FLAT, FoldingFeature.Orientation.HORIZONTAL, across)), 1768)).isNull()
        val book = Fold(FoldingFeature.State.HALF_OPENED, FoldingFeature.Orientation.VERTICAL, Rect(883, 0, 884, 2208))
        assertThat(halfFoldedCrease(listOf(book), 2208)).isNull()
        assertThat(halfFoldedCrease(emptyList(), 1768)).isNull()
    }

    @Test
    fun aCreaseAtTheWindowsEdgeLeavesNoHalfAndKeepsTheFullScreen() {
        val top = Fold(FoldingFeature.State.HALF_OPENED, FoldingFeature.Orientation.HORIZONTAL, Rect(0, 0, 2208, 1))
        val bottom = Fold(FoldingFeature.State.HALF_OPENED, FoldingFeature.Orientation.HORIZONTAL, Rect(0, 1767, 2208, 1768))
        assertThat(halfFoldedCrease(listOf(top), 1768)).isNull()
        assertThat(halfFoldedCrease(listOf(bottom), 1768)).isNull()
    }
}
