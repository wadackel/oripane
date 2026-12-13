/**
 * The building blocks every page shown while not connected shares: its layout and header, its
 * buttons, the grey surfaces that group rows, and the rows themselves, with the label-and-value
 * layout that the stream's menu and radial menu tag use too. `docs/design.md` says which part a
 * setting or an action takes.
 */
package dev.wadackel.oripane

import androidx.annotation.DrawableRes
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.calculateEndPadding
import androidx.compose.foundation.layout.calculateStartPadding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.Placeable
import androidx.compose.ui.layout.layoutId
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlin.math.roundToInt

private val surfaceShape = RoundedCornerShape(Radius.surface)

/**
 * A screen of one column, at most 560 dp wide and centred. The window draws edge to edge, so the
 * column keeps clear of the system bars itself.
 */
@Composable
internal fun Page(title: String?, onBack: (() -> Unit)?, content: @Composable ColumnScope.() -> Unit) {
    Box(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing), contentAlignment = Alignment.TopCenter) {
        Column(Modifier.widthIn(max = 560.dp).fillMaxWidth().verticalScroll(rememberScrollState()).padding(start = Space.m, end = Space.m, bottom = 32.dp)) {
            if (title != null) PageHeader(title, onBack, Modifier.offset(x = -(Sizes.primary - Sizes.secondary) / 2 - (Space.m - Space.s)))
            content()
        }
    }
}

/** A page's 56 dp header: a round back button when there is somewhere to go back to, the title, and [actions] at the end. */
@Composable
internal fun PageHeader(title: String, onBack: (() -> Unit)?, modifier: Modifier = Modifier, actions: @Composable RowScope.() -> Unit = {}) {
    Row(modifier.fillMaxWidth().height(56.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(Space.xs)) {
        if (onBack != null) RoundButton(R.drawable.ic_back, "Back", onClick = onBack)
        Text(title, style = Type.title, color = Palette.text, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f).padding(start = 4.dp).semantics { heading() })
        actions()
    }
}

/**
 * A round icon button: grey and 36 dp for a secondary action (back, settings, details), or white
 * and 44 dp for the one primary action of a screen ([primary]).
 */
@Composable
internal fun RoundButton(
    @DrawableRes icon: Int,
    description: String?,
    modifier: Modifier = Modifier,
    primary: Boolean = false,
    background: Color = if (primary) Palette.lead else Palette.surface2,
    tint: Color = if (primary) Palette.onLead else Palette.icon,
    enabled: Boolean = true,
    onClick: () -> Unit,
) {
    val size = if (primary) Sizes.primary else Sizes.secondary
    // The 36 dp button keeps a 44 dp touch target around it.
    Box(modifier.size(Sizes.primary).clip(CircleShape).clickable(enabled = enabled, role = Role.Button, onClick = onClick), contentAlignment = Alignment.Center) {
        Box(Modifier.size(size).background(background, CircleShape), contentAlignment = Alignment.Center) {
            Icon(painterResource(icon), contentDescription = description, tint = tint.copy(alpha = if (enabled) 1f else 0.38f), modifier = Modifier.size(if (primary) 20.dp else 18.dp))
        }
    }
}

/** An icon-only button without a ground, with a 44 dp round touch target. */
@Composable
internal fun IconSpot(@DrawableRes icon: Int, description: String?, tint: Color = Palette.icon, enabled: Boolean = true, onClick: () -> Unit) {
    Box(Modifier.size(Sizes.primary).clip(CircleShape).clickable(enabled = enabled, onClick = onClick), contentAlignment = Alignment.Center) {
        Icon(painterResource(icon), contentDescription = description, tint = tint, modifier = Modifier.size(20.dp))
    }
}

/** The heading above a surface; a screen with a single surface has none. */
@Composable
internal fun SectionLabel(text: String) {
    Text(text, style = Type.heading, color = Palette.textMuted, modifier = Modifier.padding(start = 4.dp, top = Space.m, bottom = Space.xs).semantics { heading() })
}

/** A grey surface that groups what is on it. */
@Composable
internal fun Card(modifier: Modifier = Modifier, color: Color = Palette.surface1, content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth().clip(surfaceShape).background(color).then(modifier), content = content)
}

/** A sentence that explains what the controls below or above it cannot say themselves. */
@Composable
internal fun Help(text: String, modifier: Modifier = Modifier) {
    Text(text, fontFamily = Inter, fontSize = 12.5.sp, lineHeight = 18.sp, color = Palette.textMuted, modifier = modifier.padding(horizontal = 4.dp))
}

@Composable
private fun RowScope.ButtonLabel(text: String, @DrawableRes icon: Int?, color: Color) {
    if (icon != null) {
        Icon(painterResource(icon), contentDescription = null, tint = color, modifier = Modifier.size(18.dp))
        Spacer(Modifier.width(Space.xs))
    }
    Text(text, style = Type.label, color = color)
}

@Composable
private fun PillButton(text: String, @DrawableRes icon: Int?, ground: Color, color: Color, enabled: Boolean, modifier: Modifier, onClick: () -> Unit) {
    Row(
        modifier
            .height(Sizes.primary)
            .clip(CircleShape)
            .background(if (enabled) ground else Palette.surface2)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .padding(horizontal = 20.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.Center,
    ) { ButtonLabel(text, icon, if (enabled) color else Palette.textFaint) }
}

/** The page's one primary action as words, white and as wide as the column; on a page with a form it is the action the form exists for. */
@Composable
internal fun PrimaryButton(text: String, @DrawableRes icon: Int? = null, enabled: Boolean = true, onClick: () -> Unit) {
    PillButton(text, icon, Palette.lead, Palette.onLead, enabled, Modifier.fillMaxWidth(), onClick)
}

/** A grey pill: an action beside or below the primary one. */
@Composable
internal fun SecondaryButton(text: String, @DrawableRes icon: Int? = null, modifier: Modifier = Modifier, enabled: Boolean = true, onClick: () -> Unit) {
    PillButton(text, icon, Palette.surface2, Palette.text, enabled, modifier, onClick)
}

/** Something that cannot be undone: a surface of its own at the end of the page, red words, and a confirmation on press. */
@Composable
internal fun DangerButton(text: String, @DrawableRes icon: Int = R.drawable.ic_delete, onClick: () -> Unit) {
    Card {
        Row(
            Modifier.fillMaxWidth().heightIn(min = Sizes.rowMin).clickable(role = Role.Button, onClick = onClick).padding(horizontal = Space.m),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Icon(painterResource(icon), contentDescription = null, tint = Palette.danger, modifier = Modifier.size(20.dp))
            Text(text, style = Type.label, color = Palette.danger)
        }
    }
}

@Composable
internal fun Tag(text: String, background: Color = Palette.surface2) {
    Text(
        text,
        fontFamily = Inter,
        fontSize = 11.sp,
        lineHeight = 16.sp,
        color = Palette.textMuted,
        modifier = Modifier.clip(RoundedCornerShape(6.dp)).background(background).padding(horizontal = 7.dp, vertical = 1.dp),
    )
}

/** A 1 px line across the top of what follows, between two rows of one surface. */
internal fun Modifier.rowDivider(show: Boolean) = if (!show) this else drawBehind { drawLine(Palette.divider, Offset(0f, 0f), Offset(size.width, 0f), 1.dp.toPx()) }

/**
 * A surface of rows with a faint line between them. Each row gets the surface's padding and applies
 * it itself: a row that is one control puts it inside its click area, so the press reaches the
 * surface's edges.
 */
@Composable
internal fun SettingsCard(rows: List<@Composable (PaddingValues) -> Unit>, color: Color = Palette.surface1) {
    Card(Modifier.padding(vertical = 4.dp), color = color) {
        rows.forEachIndexed { i, row ->
            Box(Modifier.rowDivider(i > 0)) { row(rowPadding) }
        }
    }
}

internal val rowPadding = PaddingValues(horizontal = Space.m, vertical = Space.xs)

/** A row's icon at its start: 20 dp in the icon grey. */
@Composable
internal fun RowIcon(@DrawableRes icon: Int, tint: Color = Palette.icon) {
    Icon(painterResource(icon), contentDescription = null, tint = tint, modifier = Modifier.size(20.dp))
}

@Composable
internal fun Chevron(tint: Color = Palette.textFaint, size: Dp = 16.dp) {
    Icon(painterResource(R.drawable.ic_chevron), contentDescription = null, tint = tint, modifier = Modifier.size(size))
}


/** How far a chosen index row's ring stands in from the row's edges. */
private val RING_INSET = 4.dp

private fun PaddingValues.narrowedBy(inset: Dp, direction: LayoutDirection) = PaddingValues(
    start = (calculateStartPadding(direction) - inset).coerceAtLeast(0.dp),
    top = calculateTopPadding(),
    end = (calculateEndPadding(direction) - inset).coerceAtLeast(0.dp),
    bottom = calculateBottomPadding(),
)

/**
 * A row that opens a page or a list of choices, showing the current [value] when it has one, or a
 * [sub] line under the label (the index of Settings). [selected] rings it: the pane beside it shows it.
 */
@Composable
internal fun LinkRow(
    text: String,
    contentPadding: PaddingValues,
    value: String? = null,
    @DrawableRes icon: Int? = null,
    sub: String? = null,
    selected: Boolean = false,
    onClick: () -> Unit,
) {
    val ring = if (selected) Modifier.padding(horizontal = RING_INSET).clip(RoundedCornerShape(Radius.inner)).background(Color.White.copy(alpha = 0.06f)).border(1.5.dp, Palette.lead, RoundedCornerShape(Radius.inner)) else Modifier
    // The ring stands in from the row's edges; its content gives those dp back, so the chosen row's
    // icon and text start where the other rows' do instead of jumping with every choice.
    val padding = if (selected) contentPadding.narrowedBy(RING_INSET, LocalLayoutDirection.current) else contentPadding
    // The label wraps on a narrow screen rather than the value: the value is what the row is read for.
    // Uncapped, a long value (a custom shortcut's name) left the label a few letters a line, so
    // past half the room the value is cut short instead.
    LabelValueRow(Modifier.fillMaxWidth().then(ring).clickable(onClick = onClick).padding(padding).heightIn(min = Sizes.rowMin - 16.dp), valueShare = 0.5f) {
        if (icon != null) RowIcon(icon)
        Column(Modifier.rowLabel(widestWord(text, Type.label))) {
            Text(text, style = Type.label, color = Palette.text)
            if (sub != null) Text(sub, style = Type.note, color = Palette.textMuted, modifier = Modifier.padding(top = 2.dp))
        }
        if (value != null) Text(value, style = Type.value, color = Palette.textMuted, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.rowValue())
        Chevron()
    }
}

/** Marks a [LabelValueRow]'s label, with the width of its widest word when [rowLabel] was given its text. */
private data class RowLabel(val widestWord: Int)

private object RowValue

/**
 * The part of a [LabelValueRow] that takes the width the others leave, as `weight(1f)` does in a
 * [Row]. [widestWord] is its text's widest word ([widestWord]): the line breaker keeps "Two-finger"
 * whole, while the label's own minimum width would let it break after the hyphen.
 */
internal fun Modifier.rowLabel(widestWord: Int = 0) = layoutId(RowLabel(widestWord))

/** The value a [LabelValueRow] shows beside its label, or under it when they do not fit side by side. */
internal fun Modifier.rowValue() = layoutId(RowValue)

/** The width of [text]'s widest word set in [style], a word running from space to space. */
@Composable
internal fun widestWord(text: String, style: TextStyle): Int {
    val measurer = rememberTextMeasurer()
    return remember(text, style, measurer) { text.split(' ').maxOf { measurer.measure(it, style, softWrap = false, maxLines = 1).size.width } }
}

/**
 * A row of parts [gap] apart and centred across, laid out as a [Row] would with the [rowLabel] part
 * weighted ([fillLabel] as `weight`'s `fill`): a label, its [rowValue] at most [valueShare] of the
 * width left before it, and fixed parts around them (an icon, a chevron, a check). When the label's
 * widest word would not fit beside the value, as at the largest font and display sizes, the value
 * goes under the label instead, [stackedGap] below it, and may take the label's width: a word is
 * never split to keep the two on one line.
 */
@Composable
internal fun LabelValueRow(
    modifier: Modifier = Modifier,
    gap: Dp = 14.dp,
    valueShare: Float = 1f,
    fillLabel: Boolean = true,
    stackedGap: Dp = 0.dp,
    content: @Composable () -> Unit,
) {
    Layout(content, modifier) { parts, constraints ->
        val space = gap.roundToPx()
        val drop = stackedGap.roundToPx()
        val width = constraints.maxWidth
        val bounded = constraints.hasBoundedWidth
        val labelIndex = parts.indexOfFirst { it.layoutId is RowLabel }
        val valueIndex = parts.indexOfFirst { it.layoutId === RowValue }
        val label = parts.getOrNull(labelIndex)
        val value = parts.getOrNull(valueIndex)
        val placeables = arrayOfNulls<Placeable>(parts.size)
        // Each fixed part takes what is left after the fixed parts before it, as a Row measures them.
        var fixed = 0
        var beforeValue = 0
        parts.forEachIndexed { i, part ->
            if (i == valueIndex) beforeValue = fixed
            if (i == labelIndex || i == valueIndex) return@forEachIndexed
            val room = if (bounded) (width - fixed).coerceAtLeast(0) else Constraints.Infinity
            val p = part.measure(Constraints(maxWidth = room, maxHeight = constraints.maxHeight))
            placeables[i] = p
            fixed += p.width + space
        }
        val cap = ((width - beforeValue) * valueShare).roundToInt().coerceAtLeast(0)
        // The fixed parts each brought a gap and the value brings one: n parts, n - 1 gaps.
        val besideValue = value?.let { minOf(it.maxIntrinsicWidth(constraints.maxHeight), cap) + space } ?: 0
        val word = label?.let { maxOf(it.minIntrinsicWidth(constraints.maxHeight), (it.layoutId as RowLabel).widestWord) } ?: 0
        val stacked = bounded && label != null && value != null && word > width - fixed - besideValue
        if (value != null) {
            val max = if (!bounded) Constraints.Infinity else if (stacked) width - fixed else cap
            placeables[valueIndex] = value.measure(Constraints(maxWidth = max.coerceAtLeast(0), maxHeight = constraints.maxHeight))
        }
        if (label != null) {
            val w = (width - fixed - if (stacked || value == null) 0 else placeables[valueIndex]!!.width + space).coerceAtLeast(0)
            // Unbounded, as under a horizontal scroll, the label takes its own width as a Row's weighted part does.
            val c = if (bounded) Constraints(minWidth = if (fillLabel) w else 0, maxWidth = w, maxHeight = constraints.maxHeight) else Constraints(maxHeight = constraints.maxHeight)
            placeables[labelIndex] = label.measure(c)
        }
        val under = if (stacked) placeables[valueIndex]!! else null
        // A stacked label and value are one part: as wide as the wider, as tall as both.
        val shown = parts.indices.filter { !(stacked && it == valueIndex) }
        val widths = shown.map { i -> if (i == labelIndex && under != null) maxOf(placeables[i]!!.width, under.width) else placeables[i]!!.width }
        val heights = shown.map { i -> placeables[i]!!.height + if (i == labelIndex && under != null) drop + under.height else 0 }
        val height = (heights.maxOrNull() ?: 0).coerceIn(constraints.minHeight, constraints.maxHeight)
        val total = widths.sum() + space * (shown.size - 1).coerceAtLeast(0)
        layout(total.coerceIn(constraints.minWidth, constraints.maxWidth), height) {
            var x = 0
            shown.forEachIndexed { n, i ->
                val y = Alignment.CenterVertically.align(heights[n], height)
                placeables[i]!!.placeRelative(x, y)
                if (i == labelIndex && under != null) under.placeRelative(x, y + placeables[i]!!.height + drop)
                x += widths[n] + space
            }
        }
    }
}
