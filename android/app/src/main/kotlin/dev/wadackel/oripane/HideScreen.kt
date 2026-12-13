/**
 * Hiding the Mac's screen, on the phone's side: where the Mac says hiding stands, and the toast
 * that says a key or a click at the Mac locked it.
 */
package dev.wadackel.oripane

import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/**
 * The Mac's `hide_state`: whether its screen is hidden, and whether it can be (it cannot without
 * the Accessibility permission that lets it notice someone at the Mac). A Mac that never sends one
 * cannot hide its screen, and the menu has no row for it.
 */
data class HideState(val on: Boolean, val available: Boolean)

/** How long the toast stays: the Mac's lock screen under it says nothing about why. */
const val LOCKED_TOAST_MS = 6000L

const val LOCKED_AT_MAC = "Locked by a key or a click at the Mac"

/** The Mac locked because someone at it pressed a key or clicked, shown once to the phone that connects next. */
@Composable
fun LockedToast(modifier: Modifier = Modifier) {
    ToastPlate(
        mark = { Icon(painterResource(R.drawable.ic_lock), contentDescription = null, tint = Palette.onLead, modifier = Modifier.size(16.dp)) },
        modifier = modifier.padding(horizontal = Space.m),
    ) {
        Text(LOCKED_AT_MAC, color = Palette.text, fontSize = 13.sp, lineHeight = lineFor(13.sp), fontWeight = FontWeight.SemiBold)
    }
}
