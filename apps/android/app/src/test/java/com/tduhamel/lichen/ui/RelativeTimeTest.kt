package com.tduhamel.lichen.ui

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.tduhamel.lichen.R
import com.tduhamel.lichen.model.heardText
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.annotation.Config

/**
 * ST-9 (P-fr-min): a relative time never breaks between its figure and its unit ("il y a 2 min"
 * on the Nodes tab, "1 minute ago" on the map, a chart's "24 h ago", a chat's day), in English
 * and French: whatever the formatters give, no plain space between a figure and a word.
 */
@RunWith(AndroidJUnit4::class)
class RelativeTimeTest {
    private val context: Context get() = ApplicationProvider.getApplicationContext()

    /** What the formatters say for times from just now to 40 days ago. */
    private fun outputs(): List<String> {
        val res = context.resources
        val now = 1_796_000_000L
        val ages = listOf(0L, 30, 90, 120, 59 * 60, 2 * 3_600, 23 * 3_600, 2 * 86_400, 9 * 86_400, 40 * 86_400)
        return ages.flatMap { a ->
            val at = (now - a).toULong()
            // The Nodes tab, a node's page, "traced …"; the map's labels, SOS, Locate.
            listOf(heardText(res, at, now), agoText(at, res.getString(R.string.now), now * 1000))
        } +
            // A signal chart's start.
            listOf(res.getString(R.string.chart_since_24h), res.getString(R.string.chart_since_7d)) +
            // The chats' list, from yesterday on.
            listOf(1L, 3L, 40L).map { shortTime(context, System.currentTimeMillis() - it * 86_400_000) }
    }

    @Test
    fun ST_9_aRelativeTimeKeepsItsFigureWithItsUnit() = check("ago")

    @Test
    @Config(qualifiers = "+fr")
    fun ST_9_aRelativeTimeKeepsItsFigureWithItsUnit_fr() = check("il y a")

    private fun check(language: String) {
        val said = outputs()
        // In the language asked for: the formatters were read in it.
        assertTrue(said.toString(), said.count { it.contains(language) } >= 10)
        val apart = Regex("""\d[ \t]\p{L}""")
        val broken = said.filter { apart.containsMatchIn(it) }
        assertTrue("a figure apart from its unit: $broken", broken.isEmpty())
    }
}
