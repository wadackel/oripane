/**
 * The Mac controls page's contents: its sections and rows, built from the radial menu's items for
 * the Mac, which the radial menu's list of items follows too.
 */
package dev.wadackel.oripane

/**
 * A row of the Mac page: one item under its own name, or a few side by side after [label]. The page
 * holds the radial menu's items for the Mac: its actions, and Copy to phone.
 */
data class MacRow(val label: String?, val items: List<RadialItem>) {
    init {
        require(items.size == 1 || label != null) { "a row of several items needs a label" }
    }
}

data class MacSection(val title: String, val rows: List<MacRow>)

private fun one(a: MacAction) = MacRow(null, listOf(item(a)))

private fun row(label: String, vararg a: MacAction) = MacRow(label, a.map(::item))

private fun item(a: MacAction) = RadialItem.of(a.key)!!

/** The Mac page: every [MacAction] once, grouped, with the pairs pressed together on one row; then Copy to phone. */
val macMenuSections = listOf(
    MacSection(
        "Screen",
        listOf(
            one(MacAction.MISSION_CONTROL),
            one(MacAction.APP_EXPOSE),
            row("Space", MacAction.SPACE_LEFT, MacAction.SPACE_RIGHT),
            one(MacAction.SHOW_DESKTOP),
            one(MacAction.APPS),
        ),
    ),
    MacSection("Apps", listOf(one(MacAction.LAUNCHER), one(MacAction.PREVIOUS_APP), one(MacAction.SCREENSHOT))),
    MacSection(
        "Media",
        listOf(
            row("Volume", MacAction.VOLUME_DOWN, MacAction.VOLUME_UP),
            row("Brightness", MacAction.BRIGHTNESS_DOWN, MacAction.BRIGHTNESS_UP),
            one(MacAction.MUTE),
            row("Music", MacAction.PREVIOUS_TRACK, MacAction.PLAY_PAUSE, MacAction.NEXT_TRACK),
        ),
    ),
    // Beside Lock screen rather than in a section of its own, which would hold one row (docs/design.md).
    MacSection("Other", listOf(MacRow(null, listOf(RadialItem.COPY_TO_PHONE)), one(MacAction.LOCK_SCREEN))),
)
