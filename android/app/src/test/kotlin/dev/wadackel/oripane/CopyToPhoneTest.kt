package dev.wadackel.oripane

import com.google.common.truth.Truth.assertThat
import org.junit.Test

class CopyToPhoneTest {
    @Test
    fun anAnswerNobodyAskedForIsDropped() {
        val r = ClipboardRequests()
        assertThat(r.answered()).isFalse()
        r.asked()
        r.asked()
        assertThat(r.answered()).isTrue()
        assertThat(r.answered()).isTrue()
        assertThat(r.answered()).isFalse()
        // The count never goes below nothing waiting, so a run of unasked answers cannot bank one.
        r.asked()
        assertThat(r.answered()).isTrue()
    }

    @Test
    fun theMessageGivesTheTextOrTheReason() {
        assertThat(ClipboardReply.of("a", null)).isEqualTo(ClipboardReply.Text("a"))
        assertThat(ClipboardReply.of(null, "concealed")).isEqualTo(ClipboardReply.Refused("concealed"))
        assertThat(ClipboardReply.of(null, null)).isEqualTo(ClipboardReply.Refused(""))
    }

    @Test
    fun thePreviewIsTheStartOnOneLine() {
        assertThat(clipboardPreview("  https://example.com  ")).isEqualTo("https://example.com")
        assertThat(clipboardPreview("first line\n\n\tsecond")).isEqualTo("first line second")
        assertThat(clipboardPreview("a".repeat(41))).isEqualTo("a".repeat(40) + "…")
        assertThat(clipboardPreview("a".repeat(40))).isEqualTo("a".repeat(40))
    }

    @Test
    fun thePreviewNeverSplitsACharacterInTwo() {
        val faces = "😀".repeat(41)
        assertThat(clipboardPreview(faces)).isEqualTo("😀".repeat(40) + "…")
        // An e and its combining acute accent are one character.
        val accented = "e\u0301".repeat(41)
        assertThat(clipboardPreview(accented)).isEqualTo("e\u0301".repeat(40) + "…")
    }

    @Test
    fun eachRefusalSaysWhyAndATextShowsItsStart() {
        assertThat(clipboardNote(ClipboardReply.Text("hello"))).isEqualTo(ClipboardNote("Copied", "hello"))
        assertThat(clipboardNote(ClipboardReply.Refused("concealed")).title).contains("password")
        assertThat(clipboardNote(ClipboardReply.Refused("not_text")).title).contains("isn't text")
        assertThat(clipboardNote(ClipboardReply.Refused("too_large")).title).contains("too long")
        assertThat(clipboardNote(ClipboardReply.Refused("empty")).title).contains("empty")
        assertThat(clipboardNote(ClipboardReply.Refused("denied")).title).contains("didn't hand")
        assertThat(clipboardNote(ClipboardReply.Refused("busy")).title).contains("kept changing")
        assertThat(clipboardNote(ClipboardReply.Refused("later")).title).isEqualTo("Not copied")
    }
}
