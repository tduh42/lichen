package com.tduhamel.lichen.ui

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.asin
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

/*
 * Markers that overlap on the Map stack, then spread (MP-8, `local/briefs/map-stacks.md`): one
 * rule on screen boxes, with no map in it, the same on iOS (`local/briefs/map-stacks/rule.md`).
 * The map projects its markers, asks it, and draws what it says; the JVM tests' stand-in too.
 */

/** Which marker wins a stack's top and a label, highest first. */
internal object MarkerPriority {
    const val SOS = 6
    const val STOP = 5
    const val YOU = 4
    const val PERSON = 3
    const val PLACE = 2
    const val HEARD = 1
    const val NODE = 0
}

/**
 * The zoom past which the map does not go to part a stack: street level, where `fit` stops too.
 * Markers whose icons would still overlap there are at about the same place (a repeater and a
 * room server on one rooftop; the demo's refuge and its board, 39 m apart, 23 dp at this zoom):
 * a tap spreads them in place instead of zooming. Members further apart are parted by zooming.
 */
internal const val SAME_PLACE_ZOOM = 15.0

/** At most this many members on a spread stack's first ring; a second ring takes the rest. */
internal const val RING_FIRST = 8

/** A marker as the rule sees it, in screen pixels: its [icon]'s box and its [label]'s size (none:
 * no label). [at]: its position's or advert's time (seconds), the most recent first among equals;
 * [alone]: an SOS, you, or a stop of the route shown, never in a stack; [faded]: not on the route
 * shown. */
internal data class StackMarker(
    val id: String,
    val priority: Int,
    val at: Long,
    val name: String,
    val icon: Rect,
    val label: Size?,
    val alone: Boolean,
    val faded: Boolean,
)

/** Where a label goes around its icon, tried in this order. */
internal enum class LabelSpot { BELOW, ABOVE, RIGHT, LEFT }

/** A leg of the route shown, as drawn on screen from [a] to [b]; [pad], half its stroke plus 1:
 * labels keep off it where they can (rule.md, Amendment 2). */
internal data class Segment(val a: Offset, val b: Offset, val pad: Float) {
    /** Whether the leg, [pad] wide on each side, reaches into [r]. */
    fun meets(r: Rect): Boolean {
        if (crosses(r)) return true
        val corners = listOf(r.topLeft, r.topRight, r.bottomLeft, r.bottomRight)
        val near = minOf(distance(a, r), distance(b, r), corners.minOf { distance(it, a, b) })
        return near < pad
    }

    /** Whether the leg itself passes through [r] (Liang–Barsky). */
    private fun crosses(r: Rect): Boolean {
        var t0 = 0f
        var t1 = 1f
        val dx = b.x - a.x
        val dy = b.y - a.y
        for ((p, q) in listOf(-dx to a.x - r.left, dx to r.right - a.x, -dy to a.y - r.top, dy to r.bottom - a.y)) {
            if (p == 0f) {
                if (q < 0f) return false
            } else {
                val t = q / p
                if (p < 0f) t0 = max(t0, t) else t1 = min(t1, t)
                if (t0 > t1) return false
            }
        }
        return true
    }
}

/** From [p] to the nearest point of [r] (0 inside). */
private fun distance(p: Offset, r: Rect): Float {
    val dx = max(max(r.left - p.x, 0f), p.x - r.right)
    val dy = max(max(r.top - p.y, 0f), p.y - r.bottom)
    return Offset(dx, dy).getDistance()
}

/** From [p] to the segment [a]–[b]. */
private fun distance(p: Offset, a: Offset, b: Offset): Float {
    val ab = b - a
    val len = ab.x * ab.x + ab.y * ab.y
    val t = if (len == 0f) 0f else (((p.x - a.x) * ab.x + (p.y - a.y) * ab.y) / len).coerceIn(0f, 1f)
    return (p - (a + ab * t)).getDistance()
}

/** A label placed: its spot and its box on screen. */
internal data class PlacedLabel(val spot: LabelSpot, val rect: Rect)

/**
 * What to draw: [groups], top first in each, highest first (a single marker, or a stack of two or
 * more of which only the top is drawn, with "+N"); [labels], the labels that show and where (a
 * stack's top's followed by "+N"); [offsets], for the stack spread, each member's place on its
 * ring from the stack's centre.
 */
internal class StackLayout(val groups: List<List<String>>, val labels: Map<String, PlacedLabel>, val offsets: Map<String, Offset>) {
    val stacks: List<List<String>> get() = groups.filter { it.size > 1 }
    val labelled: Set<String> get() = labels.keys
}

/** A label of [size] at each spot around [icon], [gap] from it: below and above centred, right
 * and left vertically centred. */
internal fun labelSpots(icon: Rect, size: Size, gap: Float): List<PlacedLabel> {
    val cx = icon.center.x
    val cy = icon.center.y
    val w = size.width
    val h = size.height
    return listOf(
        PlacedLabel(LabelSpot.BELOW, Rect(cx - w / 2, icon.bottom + gap, cx + w / 2, icon.bottom + gap + h)),
        PlacedLabel(LabelSpot.ABOVE, Rect(cx - w / 2, icon.top - gap - h, cx + w / 2, icon.top - gap)),
        PlacedLabel(LabelSpot.RIGHT, Rect(icon.right + gap, cy - h / 2, icon.right + gap + w, cy + h / 2)),
        PlacedLabel(LabelSpot.LEFT, Rect(icon.left - gap - w, cy - h / 2, icon.left - gap, cy + h / 2)),
    )
}

/** What a tap on a stack does. */
internal enum class StackTap { ZOOM, SPREAD }

/** Highest first; ties to the most recent, then the name, then the id: never the input order. */
private val ranked = compareByDescending<StackMarker> { it.priority }
    .thenByDescending { it.at }
    .thenBy { it.name.lowercase() }
    .thenBy { it.id }

/** For labels: a faded marker below every full one. */
private val labelRank = compareBy<StackMarker> { it.faded }.then(ranked)

/**
 * The rule. Stacks, greedily from the highest: a marker joins the first stack whose top's icon its
 * own overlaps, if both are full or both faded; SOS, you and a route's stops never join or start
 * one. A stack's top is drawn [deck] bigger above and to the right (the edges behind it, its "+N"),
 * its label [suffix] (of its count beyond the top) wider. [spread], a stack's top: its members on
 * rings of [target] spacing around the stack's centre. Labels: see [placeLabels], [gap] from their
 * icon, clear of [avoid] (the map's controls).
 */
internal fun layoutStacks(
    markers: List<StackMarker>,
    suffix: (Int) -> Float,
    spread: String? = null,
    target: Float = 48f,
    gap: Float = 0f,
    deck: Float = 0f,
    avoid: List<Rect> = emptyList(),
    lines: List<Segment> = emptyList(),
): StackLayout {
    val sorted = markers.distinctBy { it.id }.sortedWith(ranked)
    val groups = mutableListOf<MutableList<StackMarker>>()
    for (m in sorted) {
        val joins = if (m.alone) null else groups.firstOrNull { g ->
            val top = g.first()
            !top.alone && top.faded == m.faded && top.icon.overlaps(m.icon)
        }
        if (joins != null) joins += m else groups += mutableListOf(m)
    }
    // What is drawn where: a stack's top (bigger with its deck and "+N", its label wider for
    // "+N"), or, spread, its members.
    var offsets = emptyMap<String, Offset>()
    val drawn = mutableListOf<Drawn>()
    for (g in groups) {
        val top = g.first()
        if (g.size > 1 && top.id == spread) {
            val centre = g.fold(Offset.Zero) { s, m -> s + m.icon.center } / g.size.toFloat()
            val ring = spreadOffsets(g.size, target)
            offsets = g.mapIndexed { i, m -> m.id to ring[i] }.toMap()
            g.forEachIndexed { i, m ->
                val icon = m.icon.translate(centre + ring[i] - m.icon.center)
                drawn += Drawn(m.copy(icon = icon), icon, inRing = true)
            }
        } else if (g.size > 1) {
            val m = top.copy(label = top.label?.let { Size(it.width + suffix(g.size - 1), it.height) })
            drawn += Drawn(m, Rect(top.icon.left, top.icon.top - deck, top.icon.right + deck, top.icon.bottom), inRing = false)
        } else {
            drawn += Drawn(top, top.icon, inRing = false)
        }
    }
    return StackLayout(groups.map { g -> g.map { it.id } }, placeLabels(drawn, gap, avoid, lines), offsets)
}

/** A marker as drawn: [room], its icon's box with what a stack's top adds (its deck, "+N");
 * [inRing], a member of the stack spread. */
internal class Drawn(val marker: StackMarker, val room: Rect, val inRing: Boolean)

/**
 * Labels, from the highest marker drawn (a faded one after every full one). A marker drawn under
 * the icon of one placed before it (under an SOS, you or a stop; a faded one under a full one)
 * shows none. Else its label takes the first of its spots (below, above, right, left) that
 * covers no other marker's icon, no label already placed, none of [avoid] (the map's controls)
 * and none of the route's [lines]; with none, the first that covers none but the lines (a line
 * never hides a label); with none, it gives way, except on a spread ring, where it shows below.
 */
internal fun placeLabels(drawn: List<Drawn>, gap: Float, avoid: List<Rect>, lines: List<Segment> = emptyList()): Map<String, PlacedLabel> {
    val order = drawn.sortedWith(compareBy(labelRank) { it.marker })
    val placed = LinkedHashMap<String, PlacedLabel>()
    order.forEachIndexed { i, d ->
        val m = d.marker
        val size = m.label ?: return@forEachIndexed
        if (!d.inRing && order.subList(0, i).any { it.marker.icon.overlaps(m.icon) }) return@forEachIndexed
        val icons = drawn.filter { it.marker.id != m.id }.map { it.room }
        val spots = labelSpots(d.room, size, gap)
        val hard = spots.filter { s ->
            icons.none { it.overlaps(s.rect) } && placed.values.none { it.rect.overlaps(s.rect) } && avoid.none { it.overlaps(s.rect) }
        }
        val free = hard.firstOrNull { s -> lines.none { it.meets(s.rect) } } ?: hard.firstOrNull()
        (free ?: spots.first().takeIf { d.inRing })?.let { placed[m.id] = it }
    }
    return placed
}

/**
 * A spread stack's members around its centre, first at 12 o'clock, clockwise: [count] places at
 * least [target] apart (each a whole touch target), at most [RING_FIRST] on the first ring, the
 * rest on rings [target] further out, each holding what its length allows.
 */
internal fun spreadOffsets(count: Int, target: Float): List<Offset> {
    val out = mutableListOf<Offset>()
    var radius = 0f
    while (out.size < count) {
        val left = count - out.size
        val n: Int
        if (out.isEmpty()) {
            n = min(left, RING_FIRST)
            radius = max(target / (2 * sin(PI / max(n, 2)).toFloat()), target)
        } else {
            radius += target
            val fits = floor(PI / asin(min(1.0, target / (2.0 * radius)))).toInt()
            n = min(left, max(fits, 1))
            radius = max(radius, target / (2 * sin(PI / max(n, 2)).toFloat()))
        }
        for (i in 0 until n) {
            val a = -PI / 2 + 2 * PI * i / n
            out += Offset((radius * cos(a)).toFloat(), (radius * sin(a)).toFloat())
        }
    }
    return out
}

/**
 * A tap on a stack whose members' icons are [centres] (its top's first) at [zoom]: the map zooms
 * to them when [SAME_PLACE_ZOOM] would part at least one from the top (its icon clear of the
 * top's, `max(|dx|, |dy|) · 2^(15 − zoom) ≥ icon`), else they spread in place: zooming would not
 * part them (a pair still together after the zoom spreads on the next tap).
 */
internal fun stackTap(centres: List<Offset>, zoom: Double, icon: Float): StackTap {
    val top = centres.firstOrNull() ?: return StackTap.SPREAD
    val scale = 2.0.pow(SAME_PLACE_ZOOM - zoom).toFloat()
    val parts = centres.drop(1).any { max(abs(it.x - top.x), abs(it.y - top.y)) * scale >= icon }
    return if (parts) StackTap.ZOOM else StackTap.SPREAD
}
