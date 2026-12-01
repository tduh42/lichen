package com.tduhamel.lichen.ui

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.provider.Settings
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.core.graphics.createBitmap
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsPropertyKey
import androidx.compose.ui.semantics.SemanticsPropertyReceiver
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.IntOffset
import com.tduhamel.lichen.R
import com.tduhamel.lichen.model.MapPin
import kotlin.math.PI
import kotlin.math.atan
import kotlin.math.cos
import kotlin.math.ln
import kotlin.math.log2
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sinh
import kotlin.math.tan

/*
 * The map's markers as drawn once the stacks rule has run (MP-8, MapStacks.kt): the same frame
 * for MapLibre on a phone and for the JVM tests' stand-in, with one element per marker or stack
 * for TalkBack (MapLibre's own symbols are not read) and the tests.
 */

/** Its rank for a stack's top and for a label (MP-8). */
internal val MapItem.priority: Int
    get() = when {
        kind == MapItem.Kind.SOS -> MarkerPriority.SOS
        stop -> MarkerPriority.STOP
        kind == MapItem.Kind.ME -> MarkerPriority.YOU
        kind == MapItem.Kind.PEER -> MarkerPriority.PERSON
        kind == MapItem.Kind.PLACE -> MarkerPriority.PLACE
        heard -> MarkerPriority.HEARD
        else -> MarkerPriority.NODE
    }

/** An SOS, us, a stop of the route shown: never in a stack, never covered. */
internal val MapItem.alone: Boolean get() = kind == MapItem.Kind.SOS || kind == MapItem.Kind.ME || stop

/** A marker's size on screen, in px: its avatar, its icon's box (the avatar and its ring, 40 dp),
 * its label under it, which follows the text size up to 1.3 times (as the tab names do). */
internal class MarkerMetrics(val density: Float, fontScale: Float) {
    val textScale = fontScale.coerceAtMost(1.3f)
    val textSize = 11 * density * textScale
    val labelH = 16 * density * textScale
    val gap = 4 * density
    val padX = 6 * density

    /** A spread stack's spacing: each member a whole touch target. */
    val target = 48 * density
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        textSize = this@MarkerMetrics.textSize
        typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
    }
    private val widths = HashMap<String, Float>()

    fun avatar(item: MapItem) = (if (item.kind == MapItem.Kind.ME) 22 else 32) * density

    fun icon(item: MapItem) = avatar(item) + 8 * density

    fun labelWidth(text: String) = widths.getOrPut(text) { paint.measureText(text) } + 2 * padX

    fun iconRect(item: MapItem, p: Offset) = Rect(p, icon(item) / 2)

    fun labelSize(text: String) = Size(labelWidth(text), labelH)

    /** How much bigger a stack's top is above and to the right: the edges behind it, its "+N". */
    val deck = DECK_ROOM * density
}

@Composable
internal fun rememberMarkerMetrics(): MarkerMetrics {
    val d = LocalDensity.current
    return remember(d.density, d.fontScale) { MarkerMetrics(d.density, d.fontScale) }
}

/** One thing drawn: a marker alone, a stack's top (with "+N", [members] top first), or a member
 * of the stack spread, at [lat], [lon] ([at] on screen when the frame was made), its true place
 * [home]. [label]: the label it shows, a stack's with " +N"; null when it gives way; [labelAt],
 * its box from [at], at its [spot]. [z]: higher on top. */
internal class DrawnMarker(
    val item: MapItem,
    val members: List<MapItem>,
    val lat: Double,
    val lon: Double,
    val at: Offset,
    val home: Offset,
    val label: String?,
    val labelAt: Rect?,
    val spot: LabelSpot?,
    val spread: Boolean,
    val z: Int,
) {
    val more: Int get() = members.size - 1
}

private fun Rect.join(o: Rect) = Rect(min(left, o.left), min(top, o.top), max(right, o.right), max(bottom, o.bottom))

/** The markers as drawn for one camera; [spread], the stack spread (its top's id), if any. */
internal class MarkerFrame(val drawn: List<DrawnMarker>, val metrics: MarkerMetrics, val spread: String?) {
    /** Its icon (a stack's with its deck and "+N"), around [p]. */
    fun icon(d: DrawnMarker, p: Offset = d.at): Rect {
        val r = metrics.iconRect(d.item, p)
        return if (d.more > 0) Rect(r.left, r.top - metrics.deck, r.right + metrics.deck, r.bottom) else r
    }

    /** Its icon and its label, around [p]. */
    fun box(d: DrawnMarker, p: Offset = d.at): Rect {
        val l = d.labelAt ?: return icon(d, p)
        return icon(d, p).join(l.translate(p))
    }

    /** Where a finger reaches it: its icon, at least a touch target, and its label. */
    fun touch(d: DrawnMarker): Rect = Rect(d.at, max(metrics.icon(d.item), metrics.target) / 2).join(box(d))

    /** The boxes a route's chips keep clear of, for the camera now ([project]): each marker or
     * stack with its label; a spread ring as one. */
    fun boxes(project: (Double, Double) -> Offset): List<Rect> {
        val (ring, rest) = drawn.partition { it.spread }
        val out = rest.map { box(it, project(it.lat, it.lon)) }.toMutableList()
        if (ring.isNotEmpty()) out += ring.map { box(it, project(it.lat, it.lon)) }.reduce { a, b -> a.join(b) }
        return out
    }

    /** What a tap at [p] reaches: a spread member, else a stack or a node (the markers a tap
     * does something for), else the marker on top. */
    fun hit(p: Offset): DrawnMarker? {
        val under = drawn.filter { touch(it).contains(p) }.sortedByDescending { it.z }
        return under.firstOrNull { it.spread } ?: under.firstOrNull { it.more > 0 || it.item.kind == MapItem.Kind.NODE } ?: under.firstOrNull()
    }
}

/** The rule (MapStacks.kt) run on [items] where [project] puts them; [unproject], the way
 * back, for a spread member's place on its ring. */
internal fun markerFrame(
    items: List<MapItem>,
    metrics: MarkerMetrics,
    spread: String?,
    avoid: List<Rect>,
    route: MapRoute?,
    project: (Double, Double) -> Offset,
    unproject: (Offset) -> Pair<Double, Double>,
): MarkerFrame {
    val points = items.associate { it.id to project(it.lat, it.lon) }
    // The route's legs as drawn, its casing's width: labels keep off them where they can.
    val pad = (ROUTE_CASING / 2 + 1) * metrics.density
    val lines = route?.lines.orEmpty().map { Segment(project(it.from.first, it.from.second), project(it.to.first, it.to.second), pad) }
    val byId = items.associateBy { it.id }
    val markers = items.map {
        val p = points.getValue(it.id)
        StackMarker(
            it.id, it.priority, it.atS, it.name, metrics.iconRect(it, p),
            if (it.label.isEmpty()) null else metrics.labelSize(it.label), it.alone, it.dimmed,
        )
    }
    // A stack's label takes " +N" more; labels below start where the icon's box ends, as drawn.
    val layout = layoutStacks(
        markers, { n -> metrics.labelWidth(" +$n") - 2 * metrics.padX }, spread, metrics.target, gap = 0f, deck = metrics.deck, avoid = avoid,
        lines = lines,
    )
    val n = layout.groups.size
    val out = mutableListOf<DrawnMarker>()
    layout.groups.forEachIndexed { gi, ids ->
        val members = ids.map { byId.getValue(it) }
        val top = members.first()
        if (members.size > 1 && top.id == spread) {
            val centre = members.fold(Offset.Zero) { s, m -> s + points.getValue(m.id) } / members.size.toFloat()
            members.forEachIndexed { i, m ->
                val at = centre + (layout.offsets[m.id] ?: Offset.Zero)
                val (lat, lon) = unproject(at)
                val placed = layout.labels[m.id]
                out += DrawnMarker(
                    m, listOf(m), lat, lon, at, points.getValue(m.id), placed?.let { m.label }, placed?.rect?.translate(-at), placed?.spot,
                    spread = true, z = 2 * n + members.size - i,
                )
            }
        } else {
            val placed = layout.labels[top.id]
            val label = placed?.let { if (members.size > 1) "${top.label} +${members.size - 1}" else top.label }
            val p = points.getValue(top.id)
            out += DrawnMarker(top, members, top.lat, top.lon, p, p, label, placed?.rect?.translate(-p), placed?.spot, spread = false, z = n - gi)
        }
    }
    return MarkerFrame(out, metrics, spread.takeIf { out.any { it.spread } })
}

/** MapLibre's own controls on a [w] × [h] map: its credits at the bottom end, its compass at the
 * bottom start (shown when the map is turned): labels keep clear of them too. */
internal fun mapCorners(w: Float, h: Float, density: Float): List<Rect> {
    val c = CORNER * density
    return listOf(Rect(w - c, h - c, w, h), Rect(0f, h - c, c, h))
}

/** What a map's camera does for a tap on a stack. */
internal interface MarkerCamera {
    val zoom: Double

    fun project(lat: Double, lon: Double): Offset

    /** Fits [items] with the usual margins, no closer than [SAME_PLACE_ZOOM]; false when that
     * would not zoom in at all. */
    fun zoomTo(items: List<MapItem>): Boolean
}

/** A tap on the markers ([d], or the map's ground when null), with [spread] the stack spread:
 * the stack spread after it. A spread folds at any tap, a member's acting as a tap on that
 * marker does; a stack zooms to its members or spreads (`stackTap`); a marker alone is [onTap]'s. */
internal fun markerTap(d: DrawnMarker?, spread: String?, camera: MarkerCamera, metrics: MarkerMetrics, onTap: ((String) -> Unit)?): String? {
    if (spread != null && d != null && d.spread) {
        onTap?.invoke(d.item.id)
        return null
    }
    if (d == null) return null
    if (d.more == 0) {
        onTap?.invoke(d.item.id)
        return null
    }
    val centres = d.members.map { camera.project(it.lat, it.lon) }
    return when (stackTap(centres, camera.zoom, metrics.icon(d.item))) {
        StackTap.SPREAD -> d.item.id
        StackTap.ZOOM -> if (camera.zoomTo(d.members)) null else d.item.id
    }
}

/** The label a map marker shows ("" when it gives way), for the tests: TalkBack reads the
 * marker's name or stack either way. */
internal val MarkerLabel = SemanticsPropertyKey<String>("MarkerLabel")
internal var SemanticsPropertyReceiver.markerLabel by MarkerLabel

/** The names of what a map marker stands for, a stack's top first, for the tests. */
internal val MarkerNames = SemanticsPropertyKey<List<String>>("MarkerNames")
internal var SemanticsPropertyReceiver.markerNames by MarkerNames

/** Where a map marker is drawn, in the map's pixels, for the tests: its icon's centre and its
 * label's box (none when it gives way). */
internal data class MarkerGeometry(val at: Offset, val label: Rect?)

internal val MarkerPlace = SemanticsPropertyKey<MarkerGeometry>("MarkerPlace")
internal var SemanticsPropertyReceiver.markerPlace by MarkerPlace

/** Where a map marker's label shows around it, for the tests (absent when it gives way). */
internal val MarkerSpot = SemanticsPropertyKey<LabelSpot>("MarkerSpot")
internal var SemanticsPropertyReceiver.markerSpot by MarkerSpot

/**
 * One element per marker or stack as drawn, as big as a touch target: what TalkBack reads (a
 * stack: "Camille and 1 more: Refuge board", "Show them"; a faded one: "not on this route"). With
 * [touch] (the JVM stand-in, no map under it), they take taps too; on a phone MapLibre does, and
 * TalkBack's double tap comes through the element's action.
 */
@Composable
internal fun MarkerElements(frame: MarkerFrame, width: Float, height: Float, touch: Boolean, onMarker: (DrawnMarker) -> Unit) {
    val notOnRoute = stringResource(R.string.not_on_route)
    val showThem = stringResource(R.string.show_them)
    val density = LocalDensity.current
    for (d in frame.drawn.sortedWith(compareBy<DrawnMarker> { it.at.y }.thenBy { it.at.x })) {
        // Us and a place alone: nothing to read, as before.
        if (d.item.label.isEmpty() && d.more == 0) continue
        // Out of view: not read on a phone. The stand-in keeps them, its tests asking what the map
        // holds rather than what the camera shows.
        if (!touch && (d.at.x !in 0f..width || d.at.y !in 0f..height)) continue
        val said = if (d.more > 0) {
            pluralStringResource(R.plurals.stack_said, d.more, d.item.name, d.more, d.members.drop(1).joinToString(", ") { it.name })
        } else {
            d.item.label
        }
        // A tap does something for a stack, a spread member, a node (its route).
        val acts = d.more > 0 || d.spread || d.item.kind == MapItem.Kind.NODE
        val hint = if (d.more > 0) showThem else null
        val r = frame.touch(d)
        Box(
            Modifier
                .offset { IntOffset(r.left.roundToInt(), r.top.roundToInt()) }
                .size(with(density) { r.width.toDp() }, with(density) { r.height.toDp() })
                .then(if (acts && touch) Modifier.clickable(onClickLabel = hint, role = Role.Button) { onMarker(d) } else Modifier)
                .semantics(mergeDescendants = true) {
                    contentDescription = said
                    markerLabel = d.label.orEmpty()
                    markerNames = d.members.map { it.name }
                    d.spot?.let { markerSpot = it }
                    markerPlace = MarkerGeometry(d.at, d.labelAt?.translate(d.at))
                    if (d.item.dimmed) stateDescription = notOnRoute
                    if (acts && !touch) {
                        role = Role.Button
                        onClick(hint) {
                            onMarker(d)
                            true
                        }
                    }
                },
        )
    }
}

/** Animations on (Settings › Accessibility › Remove animations leaves them at 0). */
internal fun animationsOn(context: Context): Boolean =
    Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) != 0f

/** A stack spreading: short. */
internal const val SPREAD_MS = 180f

internal fun easeOut(t: Float) = 1 - (1 - t).pow(3)

/** The JVM stand-in's camera: MapLibre's Web Mercator (512 dp across at zoom 0), its centre in
 * 0…1 on both axes. */
internal data class FlatCamera(val x: Double, val y: Double, val zoom: Double) {
    private fun world(density: Float) = 512.0 * density * 2.0.pow(zoom)

    fun project(lat: Double, lon: Double, w: Float, h: Float, density: Float): Offset {
        val s = world(density)
        return Offset(((mercX(lon) - x) * s + w / 2).toFloat(), ((mercY(lat) - y) * s + h / 2).toFloat())
    }

    fun unproject(p: Offset, w: Float, h: Float, density: Float): Pair<Double, Double> {
        val s = world(density)
        return latOf(y + (p.y - h / 2) / s) to (x + (p.x - w / 2) / s) * 360 - 180
    }

    companion object {
        fun mercX(lon: Double) = (lon + 180) / 360

        fun mercY(lat: Double): Double {
            val phi = Math.toRadians(lat.coerceIn(-85.0, 85.0))
            return (1 - ln(tan(PI / 4 + phi / 2)) / PI) / 2
        }

        fun latOf(y: Double) = Math.toDegrees(atan(sinh(PI * (1 - 2 * y))))

        fun at(lat: Double, lon: Double, zoom: Double) = FlatCamera(mercX(lon), mercY(lat), zoom)

        /** The camera that shows [points] (lat, lon) inside [pad] (px: left, top, right,
         * bottom), no closer than [cap], as MapLibre's `getCameraForLatLngBounds`. */
        fun fit(points: List<Pair<Double, Double>>, pad: FloatArray, w: Float, h: Float, density: Float, cap: Double): FlatCamera {
            val xs = points.map { mercX(it.second) }
            val ys = points.map { mercY(it.first) }
            val aw = max(1f, w - pad[0] - pad[2])
            val ah = max(1f, h - pad[1] - pad[3])
            val base = 512.0 * density
            val dx = xs.max() - xs.min()
            val dy = ys.max() - ys.min()
            val zoom = minOf(if (dx > 0) log2(aw / (dx * base)) else cap, if (dy > 0) log2(ah / (dy * base)) else cap, cap)
            val s = base * 2.0.pow(zoom)
            return FlatCamera(
                (xs.min() + xs.max()) / 2 - (pad[0] + aw / 2 - w / 2) / s,
                (ys.min() + ys.max()) / 2 - (pad[1] + ah / 2 - h / 2) / s,
                zoom,
            )
        }
    }
}

/** As `fit` on the phone: people first (nodes only when nobody else is on the map), one alone
 * centred at street level at least, else everyone with their circles. */
private fun flatFitItems(all: List<MapItem>, overlay: MapOverlay?, current: FlatCamera, pad: FloatArray, w: Float, h: Float, density: Float): FlatCamera {
    val items = all.filter { it.kind != MapItem.Kind.NODE }.ifEmpty { all }
    val first = items.first()
    if (items.size == 1 && first.radius < 500 && overlay == null) return FlatCamera.at(first.lat, first.lon, max(current.zoom, 13.0))
    val points = items.flatMap { i ->
        val dlat = i.radius / 111_320
        val dlon = i.radius / (111_320 * max(0.01, cos(Math.toRadians(i.lat))))
        listOf(i.lat - dlat to i.lon - dlon, i.lat + dlat to i.lon + dlon)
    } + overlay?.ellipse95.orEmpty()
    return FlatCamera.fit(points, pad, w, h, density, 15.0)
}

/**
 * The map without MapLibre (the JVM UI tests): the markers drawn where a phone's map would put
 * them, on a camera that fits them as it does, with the same frame and elements; the route's
 * chips listed. [report]: the camera a phone's map reports once it shows them (MP-4).
 */
@Composable
internal fun StandInMap(
    items: List<MapItem>,
    overlay: MapOverlay?,
    margins: IntArray,
    recenter: Int,
    focus: MapPin?,
    route: MapRoute?,
    onTap: ((String) -> Unit)?,
    controls: List<Rect>,
    modifier: Modifier,
    report: () -> Unit,
) {
    LaunchedEffect(items.size) { report() }
    val metrics = rememberMarkerMetrics()
    val density = metrics.density
    val line = lichen.line
    var origin by remember { mutableStateOf(Offset.Zero) }
    BoxWithConstraints(modifier.background(lichen.s1).clipToBounds().onGloballyPositioned { origin = it.positionInRoot() }) {
        val w = constraints.maxWidth.toFloat()
        val h = constraints.maxHeight.toFloat()
        // The camera asked for, made for the map's size now: a fit asked for while the screen
        // around the map still changes (the share panel leaving for a route's card) is made for
        // the size it ends at, as MapLibre's.
        var view by remember { mutableStateOf<(Float, Float) -> FlatCamera>({ _, _ -> FlatCamera.at(45.0, 5.5, 9.0) }) }
        val camera = view(w, h)
        var spread by remember { mutableStateOf<String?>(null) }
        val pad = FloatArray(4) { margins[it] * density }
        LaunchedEffect(recenter) {
            if (items.isEmpty()) return@LaunchedEffect
            val those = items
            val from = camera
            view = { vw, vh -> flatFitItems(those, overlay, from, pad, vw, vh, density) }
            spread = null
        }
        LaunchedEffect(focus?.version) {
            val f = focus ?: return@LaunchedEffect
            val next = FlatCamera.at(f.lat, f.lon, max(camera.zoom, 14.0))
            view = { _, _ -> next }
            spread = null
        }
        LaunchedEffect(route?.key) {
            val r = route ?: return@LaunchedEffect
            if (r.lines.isEmpty()) return@LaunchedEffect
            val card = floatArrayOf(60 * density, 150 * density, 60 * density, 230 * density)
            val points = r.lines.flatMap { listOf(it.from, it.to) }
            view = { vw, vh -> FlatCamera.fit(points, card, vw, vh, density, 15.0) }
            spread = null
        }
        val avoid = controls.map { it.translate(-origin) } + mapCorners(w, h, density)
        val frame = remember(items, camera, spread, w, h, metrics, avoid, route) {
            markerFrame(items, metrics, spread, avoid, route, { lat, lon -> camera.project(lat, lon, w, h, density) }) { camera.unproject(it, w, h, density) }
        }
        val ops = object : MarkerCamera {
            override val zoom get() = camera.zoom

            override fun project(lat: Double, lon: Double) = camera.project(lat, lon, w, h, density)

            override fun zoomTo(members: List<MapItem>): Boolean {
                val points = members.map { it.lat to it.lon }
                if (FlatCamera.fit(points, pad, w, h, density, SAME_PLACE_ZOOM).zoom <= camera.zoom + 0.05) return false
                view = { vw, vh -> FlatCamera.fit(points, pad, vw, vh, density, SAME_PLACE_ZOOM) }
                return true
            }
        }
        // The stack spread no longer one: nothing spread.
        LaunchedEffect(frame) { if (spread != null && frame.spread == null) spread = null }
        val bitmaps = remember(frame) { frame.drawn.sortedBy { it.z }.map { it to markerBitmap(it.item, metrics, it.label, it.labelAt, it.more) } }
        androidx.compose.foundation.Canvas(androidx.compose.ui.Modifier.matchParentSize()) {
            for (d in frame.drawn) if (d.spread) drawLine(line, d.home, d.at, strokeWidth = 1.5f * density)
            for ((d, b) in bitmaps) {
                drawImage(b.asImageBitmap(), Offset(d.at.x - b.width / 2f, d.at.y - b.height / 2f), alpha = if (d.item.dimmed) DIMMED else 1f)
            }
        }
        MarkerElements(frame, w, h, touch = true) { d -> spread = markerTap(d, spread, ops, metrics, onTap) }
        // The route's chips, as on the map.
        Column { route?.lines?.forEach { RouteChip(it) } }
    }
}

/**
 * An avatar (or our blue dot) with [label] in its box [labelAt] (from the avatar's centre: below,
 * above, right or left of it); with [more], a stack: one or two deck edges behind it and a neutral
 * "+N" badge (surface, ink, line: no orange). The avatar's centre is the bitmap's.
 */
internal fun markerBitmap(item: MapItem, metrics: MarkerMetrics, label: String?, labelAt: Rect?, more: Int): Bitmap {
    val d = metrics.density
    val surface = if (item.dark) 0xFF1A1A18.toInt() else android.graphics.Color.WHITE
    val ink = if (item.dark) 0xFFF4F4F0.toInt() else 0xFF141413.toInt()
    val lineColor = if (item.dark) 0xFF34342F.toInt() else 0xFFE2E2DC.toInt()
    val avatar = metrics.avatar(item)
    val r = avatar / 2
    val labelPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        textSize = metrics.textSize
        typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        color = if (item.kind == MapItem.Kind.SOS) android.graphics.Color.WHITE else ink
    }
    val box = labelAt.takeIf { label != null }
    val badge = if (more > 0) "+$more" else null
    val badgePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        textSize = 10 * d * metrics.textScale
        typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
        color = ink
        textAlign = Paint.Align.CENTER
    }
    val badgeH = 16 * d * metrics.textScale
    val badgeW = badge?.let { max(badgeH, badgePaint.measureText(it) + 8 * d) } ?: 0f
    val badgeX = r * 0.85f
    val badgeY = -r * 0.85f
    val decks = min(more, 2)
    val deck = DECK * d
    // A node's rating ring takes a little more room around it.
    val ringOut = (if (item.ring != null) 5.5f else 3f) * d
    val halfW = maxOf(r + ringOut + decks * deck, if (badge != null) badgeX + badgeW / 2 + d else 0f, box?.let { max(-it.left, it.right) } ?: 0f)
    val halfH = maxOf(r + ringOut + decks * deck, if (badge != null) -badgeY + badgeH / 2 + d else 0f, box?.let { max(-it.top, it.bottom) } ?: 0f) + 2 * d
    val bmp = createBitmap((2 * halfW).toInt().coerceAtLeast(1), (2 * halfH).toInt().coerceAtLeast(1))
    val c = Canvas(bmp)
    val cx = bmp.width / 2f
    val cy = bmp.height / 2f
    val node = item.kind == MapItem.Kind.NODE
    // The deck: the edges of the markers under it, up and to the right, the farthest first.
    for (k in decks downTo 1) {
        val ox = cx + k * deck
        val oy = cy - k * deck
        val o = r + 2 * d
        val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = surface }
        val edge = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = lineColor
            style = Paint.Style.STROKE
            strokeWidth = 1.5f * d
        }
        if (node) {
            c.drawRoundRect(RectF(ox - o, oy - o, ox + o, oy + o), 9 * d, 9 * d, fill)
            c.drawRoundRect(RectF(ox - o, oy - o, ox + o, oy + o), 9 * d, 9 * d, edge)
        } else {
            c.drawCircle(ox, oy, o, fill)
            c.drawCircle(ox, oy, o, edge)
        }
    }
    val ring = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = if (item.dark) 0xFF0E0E0D.toInt() else android.graphics.Color.WHITE }
    val fill = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = item.color }
    if (node) {
        // A node: a rounded square; heard directly, a thin ring in its rating's colour.
        item.ring?.let { color ->
            val o2 = r + 4.5f * d
            c.drawRoundRect(
                RectF(cx - o2, cy - o2, cx + o2, cy + o2), 11 * d, 11 * d,
                Paint(Paint.ANTI_ALIAS_FLAG).apply {
                    this.color = color
                    style = Paint.Style.STROKE
                    strokeWidth = 2 * d
                },
            )
        }
        val o = r + 2 * d
        c.drawRoundRect(RectF(cx - o, cy - o, cx + o, cy + o), 9 * d, 9 * d, ring)
        c.drawRoundRect(RectF(cx - r, cy - r, cx + r, cy + r), 8 * d, 8 * d, fill)
    } else {
        c.drawCircle(cx, cy, r + (if (item.kind == MapItem.Kind.ME) 3 else 2) * d, ring)
        c.drawCircle(cx, cy, r, fill)
    }
    if (item.kind == MapItem.Kind.PLACE) {
        // A pin: a white dot in the disc.
        c.drawCircle(cx, cy, r * 0.32f, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = android.graphics.Color.WHITE })
    } else if (item.kind != MapItem.Kind.ME) {
        val initials = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            textSize = 12 * d
            typeface = Typeface.create(Typeface.DEFAULT, Typeface.BOLD)
            color = 0xFF141413.toInt()
            textAlign = Paint.Align.CENTER
        }
        c.drawText(item.initials, cx, cy - (initials.descent() + initials.ascent()) / 2, initials)
    }
    if (badge != null) {
        val bx = cx + badgeX
        val by = cy + badgeY
        val rect = RectF(bx - badgeW / 2, by - badgeH / 2, bx + badgeW / 2, by + badgeH / 2)
        c.drawRoundRect(rect, badgeH / 2, badgeH / 2, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = surface })
        c.drawRoundRect(
            rect, badgeH / 2, badgeH / 2,
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = lineColor
                style = Paint.Style.STROKE
                strokeWidth = 1 * d
            },
        )
        c.drawText(badge, bx, by - (badgePaint.descent() + badgePaint.ascent()) / 2, badgePaint)
    }
    if (label != null && box != null) {
        val bg = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = if (item.kind == MapItem.Kind.SOS) 0xFFDC2626.toInt() else surface
        }
        val rect = RectF(cx + box.left, cy + box.top, cx + box.right, cy + box.bottom)
        c.drawRoundRect(rect, 6 * d, 6 * d, bg)
        c.drawText(label, rect.left + metrics.padX, rect.centerY() - (labelPaint.descent() + labelPaint.ascent()) / 2, labelPaint)
    }
    return bmp
}

/** How far each deck edge behind a stack's top shows, dp. */
private const val DECK = 3f

/** The corner MapLibre's credits or compass take, dp. */
private const val CORNER = 56f

/** How much a stack's top takes beyond its icon's box, up and to the right (two deck edges, the
 * "+N" badge), dp: a label keeps clear of it. */
private const val DECK_ROOM = 6f
