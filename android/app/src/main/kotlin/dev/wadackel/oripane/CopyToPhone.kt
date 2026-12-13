/**
 * Copy to phone on the phone's side: the Mac's answer to `copy_to_phone`, the requests still
 * waiting for one, and the toast that says what came back.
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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.text.BreakIterator
import java.util.concurrent.atomic.AtomicInteger

/** The Mac's `clipboard` message: its text, or why it sent none. */
sealed interface ClipboardReply {
    data class Text(val text: String) : ClipboardReply

    /** [reason] as the Mac named it: `concealed`, `not_text`, `too_large`, `empty`, `denied` or `busy`. */
    data class Refused(val reason: String) : ClipboardReply

    companion object {
        /** The message's `text`, null when it has none, and its `refused`. */
        fun of(text: String?, refused: String?): ClipboardReply = if (text != null) Text(text) else Refused(refused.orEmpty())
    }
}

/**
 * The `copy_to_phone` requests the Mac has not answered yet. An answer with none waiting is
 * dropped: the phone's clipboard changes only when the owner asked. Any thread.
 */
class ClipboardRequests {
    private val waiting = AtomicInteger()

    fun asked() {
        waiting.incrementAndGet()
    }

    /** True when the answer that just came was asked for. */
    fun answered(): Boolean = waiting.getAndUpdate { maxOf(0, it - 1) } > 0
}

/** The toast's words: [title], then [detail], muted, on the same line and cut with "…" to fit. */
data class ClipboardNote(val title: String, val detail: String? = null)

fun clipboardNote(reply: ClipboardReply): ClipboardNote = when (reply) {
    is ClipboardReply.Text -> ClipboardNote("Copied", clipboardPreview(reply.text))
    is ClipboardReply.Refused -> ClipboardNote(
        when (reply.reason) {
            "concealed" -> "Not copied: it's marked as a password"
            "not_text" -> "Not copied: it isn't text"
            "too_large" -> "Not copied: the text is too long"
            "empty" -> "Not copied: the Mac's clipboard is empty"
            "denied" -> "Not copied: the Mac didn't hand the text over"
            "busy" -> "Not copied: the Mac's clipboard kept changing"
            else -> "Not copied"
        },
    )
}

/**
 * The first [max] characters of [text] on one line, each run of spaces and line breaks one space,
 * with "…" when there was more; the toast may cut it shorter. A character is what the reader sees
 * as one: an accent or an emoji joined from several is never cut apart.
 */
fun clipboardPreview(text: String, max: Int = 40): String {
    val line = text.trim().replace(Regex("\\s+"), " ")
    val breaks = BreakIterator.getCharacterInstance().apply { setText(line) }
    var end = 0
    repeat(max) {
        end = breaks.next()
        if (end == BreakIterator.DONE) return line
    }
    return if (end >= line.length) line else line.substring(0, end) + "…"
}

/** What Copy to phone brought, shown for a moment where the radial menu's toast shows. */
@Composable
fun ClipboardToast(reply: ClipboardReply, modifier: Modifier = Modifier) {
    val note = clipboardNote(reply)
    val icon = if (reply is ClipboardReply.Text) R.drawable.ic_copy_to_phone else R.drawable.ic_alert
    ToastPlate(
        mark = { Icon(painterResource(icon), contentDescription = null, tint = Palette.onLead, modifier = Modifier.size(16.dp)) },
        modifier = modifier.padding(horizontal = Space.m),
    ) {
        Text(note.title, color = Palette.text, fontSize = 13.sp, lineHeight = lineFor(13.sp), fontWeight = FontWeight.SemiBold)
        note.detail?.let {
            Text(it, color = Palette.textMuted, fontSize = 13.sp, lineHeight = lineFor(13.sp), maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
        }
    }
}
