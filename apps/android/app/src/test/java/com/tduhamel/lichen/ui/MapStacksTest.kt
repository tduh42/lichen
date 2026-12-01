package com.tduhamel.lichen.ui

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * MP-8: markers that overlap on the Map stack, then spread. The rule on screen boxes, with the
 * fixtures both apps share (`local/briefs/map-stacks/rule.md`): icons 40 × 40 centred on the
 * point, a label 80 × 16 at 2 from its icon (below: its top 22 under the point), a stack's label
 * 24 wider.
 */
class MapStacksTest {
    private fun marker(
        id: String,
        priority: Int,
        x: Float,
        y: Float,
        label: Boolean = true,
        alone: Boolean = false,
        faded: Boolean = false,
        at: Long = 0,
    ) = StackMarker(
        id = id,
        priority = priority,
        at = at,
        name = id,
        icon = Rect(x - 20f, y - 20f, x + 20f, y + 20f),
        label = if (label) Size(80f, 16f) else null,
        alone = alone,
        faded = faded,
    )

    private val f1 = listOf(marker("A", 3, 100f, 100f), marker("B", 1, 110f, 100f))
    private val f2 = listOf(marker("A", 1, 200f, 200f), marker("B", 0, 200f, 200f))
    private val f3 = listOf(marker("A", 3, 100f, 100f), marker("B", 1, 150f, 100f))
    private val f4 = listOf(
        marker("S", MarkerPriority.SOS, 100f, 100f, alone = true),
        marker("M", MarkerPriority.YOU, 105f, 100f, label = false, alone = true),
        marker("N", 1, 102f, 100f),
    )
    private val f5 = listOf(marker("A", 1, 100f, 100f), marker("B", 1, 105f, 100f, faded = true), marker("C", 3, 108f, 100f, faded = true))
    /** F9: a node 45 to the right of a person and 45 below, icons apart. */
    private val f9 = listOf(marker("P", 3, 100f, 100f), marker("N", 1, 145f, 145f))

    /** F10: a stack (A on B) with our blue dot (no label) under its label's place. */
    private val f10 = listOf(
        marker("A", 3, 100f, 100f),
        marker("B", 1, 105f, 100f),
        marker("M", MarkerPriority.YOU, 100f, 145f, label = false, alone = true),
    )

    private val f6 = listOf(
        marker("S", MarkerPriority.STOP, 100f, 100f, alone = true),
        marker("N", 1, 100f, 100f),
        marker("P", 3, 104f, 100f),
    )

    private fun layout(markers: List<StackMarker>, spread: String? = null, avoid: List<Rect> = emptyList(), lines: List<Segment> = emptyList()) =
        layoutStacks(markers, { SUFFIX }, spread, target = 48f, gap = GAP, avoid = avoid, lines = lines)

    /** A leg from (x1, y1) to (x2, y2), with no stroke: widened by 1. */
    private fun leg(x1: Float, y1: Float, x2: Float, y2: Float) = Segment(Offset(x1, y1), Offset(x2, y2), 1f)

    private fun stacks(markers: List<StackMarker>) = layout(markers).stacks

    private fun labelled(markers: List<StackMarker>) = layout(markers).labelled

    private fun spot(markers: List<StackMarker>, id: String) = layout(markers).labels[id]?.spot

    /** F1. */
    @Test
    fun MP_8_twoMarkersTenApartStackTheHigherOnTop() {
        assertEquals(listOf(listOf("A", "B")), stacks(f1))
        assertEquals(setOf("A"), labelled(f1))
    }

    /** F2. */
    @Test
    fun MP_8_theSameCoordinatesStack() {
        assertEquals(listOf(listOf("A", "B")), stacks(f2))
        assertEquals(setOf("A"), labelled(f2))
    }

    /** F3. */
    @Test
    fun MP_8_labelsThatCollideTakeTheNextSpot() {
        assertEquals(emptyList<List<String>>(), stacks(f3))
        // B's label below would meet A's: it goes above.
        assertEquals(setOf("A", "B"), labelled(f3))
        assertEquals(LabelSpot.BELOW, spot(f3, "A"))
        assertEquals(LabelSpot.ABOVE, spot(f3, "B"))
    }

    /** F4. */
    @Test
    fun MP_8_anSosAndYouNeverStack() {
        assertEquals(emptyList<List<String>>(), stacks(f4))
        assertEquals(setOf("S"), labelled(f4))
        // Each drawn on its own.
        assertEquals(setOf("S", "M", "N"), layout(f4).groups.map { it.single() }.toSet())
    }

    /** F5. */
    @Test
    fun MP_8_fadedStacksOnlyWithFaded() {
        assertEquals(listOf(listOf("C", "B")), stacks(f5))
        assertEquals(setOf("A"), labelled(f5))
    }

    /** F6. */
    @Test
    fun MP_8_aRouteStopIsNeverCovered() {
        assertEquals(listOf(listOf("P", "N")), stacks(f6))
        assertEquals(setOf("S"), labelled(f6))
        // Drawn above the stack under it.
        assertEquals("S", layout(f6).groups.first().single())
    }

    /** F9. */
    @Test
    fun MP_8_aLabelNeverCoversALowerMarkersIcon() {
        assertEquals(emptyList<List<String>>(), stacks(f9))
        // The person's label below would cover the node's icon: above. The node keeps its own.
        assertEquals(LabelSpot.ABOVE, spot(f9, "P"))
        assertEquals(LabelSpot.BELOW, spot(f9, "N"))
        assertNoLabelCoversAnIcon(f9)
    }

    /** F10. */
    @Test
    fun MP_8_aStacksLabelMovesClearOfTheBlueDot() {
        assertEquals(listOf(listOf("A", "B")), stacks(f10))
        // Below, it would cover our blue dot: it moves (above), it does not hide.
        assertTrue(spot(f10, "A") in setOf(LabelSpot.ABOVE, LabelSpot.RIGHT))
        assertEquals(setOf("A"), labelled(f10))
        assertNoLabelCoversAnIcon(f10)
    }

    @Test
    fun MP_8_aLabelKeepsClearOfTheMapsControlsAndHidesWhenNoSpotIsFree() {
        val one = listOf(marker("A", 3, 100f, 100f))
        // A bar across the map under it: above.
        assertEquals(LabelSpot.ABOVE, layout(one, avoid = listOf(Rect(0f, 115f, 400f, 200f))).labels["A"]?.spot)
        // Below and above taken: right, then left.
        val band = listOf(Rect(0f, 115f, 400f, 200f), Rect(0f, 0f, 400f, 85f))
        assertEquals(LabelSpot.RIGHT, layout(one, avoid = band).labels["A"]?.spot)
        assertEquals(LabelSpot.LEFT, layout(one, avoid = band + Rect(115f, 0f, 400f, 200f)).labels["A"]?.spot)
        // Nowhere: it gives way.
        assertEquals(emptySet<String>(), layout(one, avoid = band + Rect(115f, 0f, 400f, 200f) + Rect(0f, 0f, 85f, 200f)).labelled)
    }

    /** F11: a route's leg under where the label would go. */
    private val f11 = listOf(marker("A", 3, 100f, 100f)) to listOf(leg(0f, 130f, 200f, 130f))

    /** F12: legs across every spot. */
    private val f12 = listOf(marker("A", 3, 100f, 100f)) to listOf(
        leg(0f, 130f, 200f, 130f),
        leg(0f, 70f, 200f, 70f),
        leg(50f, 0f, 50f, 200f),
        leg(150f, 0f, 150f, 200f),
    )

    /** F13: below crosses the leg, above is under N's icon. */
    private val f13 = listOf(marker("A", 3, 100f, 100f), marker("N", 1, 100f, 55f)) to listOf(leg(0f, 130f, 200f, 130f))

    private fun spot(f: Pair<List<StackMarker>, List<Segment>>, id: String) = layout(f.first, lines = f.second).labels[id]?.spot

    /** F11. */
    @Test
    fun MP_8_aLabelKeepsOffTheRoutesLine() {
        assertEquals(LabelSpot.ABOVE, spot(f11, "A"))
    }

    /** F12. */
    @Test
    fun MP_8_aLabelNeverHidesBecauseOfALine() {
        // Every spot crosses a line: the first spot free of everything else, below.
        assertEquals(LabelSpot.BELOW, spot(f12, "A"))
    }

    /** F13. */
    @Test
    fun MP_8_aLineCountsAfterTheIconsInTheSameSpotOrder() {
        assertEquals(LabelSpot.RIGHT, spot(f13, "A"))
        assertEquals(LabelSpot.ABOVE, spot(f13, "N"))
    }

    /** F14. */
    @Test
    fun MP_8_theOrderOfMarkersAndLegsDoesNotChangeTheLabels() {
        for (f in listOf(f11, f12, f13)) {
            val expected = layout(f.first, lines = f.second).labels
            for (seed in listOf(3L, 5L, 9L)) {
                val r = java.util.Random(seed)
                assertEquals(expected, layout(f.first.reversed(), lines = f.second.reversed()).labels)
                assertEquals(expected, layout(f.first.shuffled(r), lines = f.second.shuffled(r)).labels)
            }
        }
    }

    /** F7. */
    @Test
    fun MP_8_theInputOrderDoesNotChangeTheResult() {
        for (f in listOf(f1, f2, f3, f4, f5, f6, f9, f10)) {
            val expected = layout(f)
            for (order in listOf(f.reversed(), f.shuffled(java.util.Random(7)), f.shuffled(java.util.Random(11)))) {
                val got = layout(order)
                assertEquals(expected.groups, got.groups)
                assertEquals(expected.labels, got.labels)
            }
        }
    }

    @Test
    fun MP_8_tiesGoToTheMostRecentThenTheName() {
        val older = marker("hub", 1, 100f, 100f, at = 10)
        val newer = marker("board", 1, 104f, 100f, at = 20)
        assertEquals(listOf(listOf("board", "hub")), stacks(listOf(older, newer)))
        val same = listOf(marker("hub", 1, 100f, 100f), marker("Refuge board", 1, 104f, 100f))
        assertEquals(listOf(listOf("hub", "Refuge board")), stacks(same))
    }

    /** F8. */
    @Test
    fun MP_8_aSpreadRingKeepsItsTargetsApartAndStartsASecondRingPastEight() {
        val t = 48f
        val three = spreadOffsets(3, t)
        assertEquals(3, three.size)
        three.forEach { assertEquals(48f, it.getDistance(), 0.5f) }
        // The first at 12 o'clock.
        assertEquals(0f, three[0].x, 0.01f)
        assertTrue(three[0].y < 0f)
        assertApart(three, t)
        val ten = spreadOffsets(10, t)
        assertEquals(10, ten.size)
        ten.take(8).forEach { assertEquals(62.7f, it.getDistance(), 0.1f) }
        ten.drop(8).forEach { assertEquals(110.7f, it.getDistance(), 0.1f) }
        assertApart(ten, t)
        // Many: every one a whole target.
        assertApart(spreadOffsets(30, t), t)
    }

    @Test
    fun MP_8_aSpreadStackLabelsItsMembersWhereTheyNowAre() {
        val same = listOf(marker("A", 3, 200f, 200f), marker("B", 1, 200f, 200f), marker("C", 1, 200f, 200f))
        val l = layout(same, spread = "A")
        assertEquals(setOf("A", "B", "C"), l.offsets.keys)
        // Around the stack's centre, apart; each keeps its label where the ring leaves room.
        assertApart(l.offsets.values.toList(), 48f)
        assertTrue(l.labelled.contains("A"))
    }

    /** G1 to G5. */
    @Test
    fun MP_8_aTapZoomsWhenThatPartsThemElseSpreads() {
        val icon = 40f
        assertEquals(StackTap.SPREAD, stackTap(listOf(Offset(0f, 0f), Offset(10f, 0f)), zoom = 15.0, icon = icon))
        assertEquals(StackTap.ZOOM, stackTap(listOf(Offset(0f, 0f), Offset(10f, 0f)), zoom = 10.0, icon = icon))
        assertEquals(StackTap.ZOOM, stackTap(listOf(Offset(0f, 0f), Offset(0f, 0f), Offset(10f, 0f)), zoom = 10.0, icon = icon))
        // The demo's board and refuge, 39 m apart: about 23 dp at zoom 15, so they spread.
        assertEquals(StackTap.SPREAD, stackTap(listOf(Offset(0f, 0f), Offset(23f / 32f, 0f)), zoom = 10.0, icon = icon))
        // Members that each overlap the top but not each other, and a diagonal one: zoom 15 parts
        // none from the top, so they spread (a zoom capped there would change nothing).
        assertEquals(StackTap.SPREAD, stackTap(listOf(Offset(0f, 0f), Offset(-30f, 0f), Offset(30f, 0f)), zoom = 15.0, icon = icon))
        assertEquals(StackTap.SPREAD, stackTap(listOf(Offset(0f, 0f), Offset(35f, 35f)), zoom = 15.0, icon = icon))
        // Closer than street level: nothing left to zoom.
        assertEquals(StackTap.SPREAD, stackTap(listOf(Offset(0f, 0f), Offset(30f, 0f)), zoom = 17.0, icon = icon))
    }

    /** Every label placed covers no other drawn marker's icon (members of a stack are not drawn). */
    private fun assertNoLabelCoversAnIcon(f: List<StackMarker>) {
        val l = layout(f)
        val drawn = l.groups.map { g -> f.first { it.id == g.first() } }
        for ((id, placed) in l.labels) {
            for (m in drawn) if (m.id != id) assertTrue("$id's label over $m", !placed.rect.overlaps(m.icon))
        }
    }

    private fun assertApart(points: List<Offset>, t: Float) {
        for (i in points.indices) for (j in points.indices) {
            if (i < j) assertTrue("${points[i]} and ${points[j]}", (points[i] - points[j]).getDistance() >= t - 0.01f)
        }
    }

    private companion object {
        const val SUFFIX = 24f
        const val GAP = 2f
    }
}
