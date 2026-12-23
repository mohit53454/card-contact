package com.cardcontacts.card_contacts

import ai.onnxruntime.OnnxTensor
import ai.onnxruntime.OrtEnvironment
import ai.onnxruntime.OrtSession
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.util.concurrent.Callable
import java.util.concurrent.Executors
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * Offline OCR with the PP-OCRv5 mobile models: the general text detector and
 * the English recognizer (about 13 MB together).
 * Both models run on the phone with ONNX Runtime; nothing is sent to a server.
 *
 * Text detection finds the text lines; text recognition reads each line.
 * The output is a list of lines with boxes, like the ML Kit engine gives.
 */
class PaddleOcr(context: Context) {
    data class Line(
        val text: String,
        val left: Float,
        val top: Float,
        val right: Float,
        val bottom: Float,
        val confidence: Float,
    )

    private val env: OrtEnvironment = OrtEnvironment.getEnvironment()
    private val detSession: OrtSession
    private val recSession: OrtSession
    private val dict: List<String>

    // Big cores only: more threads than this slow phones down.
    private val workers = min(4, Runtime.getRuntime().availableProcessors())
    private val pool = Executors.newFixedThreadPool(workers)

    init {
        val detOptions = OrtSession.SessionOptions().apply {
            setIntraOpNumThreads(workers)
            // Idle detector threads must not spin while lines are read.
            addConfigEntry("session.intra_op.allow_spinning", "0")
        }
        // Lines are small, so each is read on one thread, several at once.
        val recOptions = OrtSession.SessionOptions().apply {
            setIntraOpNumThreads(1)
        }
        val assets = context.applicationContext.assets
        detSession = assets.open("ppocr/det.onnx").use { input ->
            env.createSession(input.readBytes(), detOptions)
        }
        recSession = assets.open("ppocr/rec.onnx").use { input ->
            env.createSession(input.readBytes(), recOptions)
        }
        dict = assets.open("ppocr/dict.txt").use { input ->
            input.readBytes().toString(Charsets.UTF_8)
                .split('\n')
                .map { it.trimEnd('\r') }
                .filter { it.isNotEmpty() }
        }
    }

    fun recognize(source: Bitmap): List<Line> {
        val jobs = detectBoxes(source).map { quad ->
            Callable { readLine(source, quad) }
        }
        // invokeAll keeps the order of the boxes.
        return pool.invokeAll(jobs).mapNotNull { it.get() }.take(80)
    }

    /** Reads one detected box, or null when it holds no readable text. */
    private fun readLine(source: Bitmap, quad: Quad): Line? {
        val crop = cropQuad(source, quad) ?: return null
        val (text, conf) = recognizeLine(crop)
        if (crop !== source) crop.recycle()
        if (text.isBlank() || conf < 0.45f) return null
        var minX = Float.MAX_VALUE
        var maxX = -Float.MAX_VALUE
        var minY = Float.MAX_VALUE
        var maxY = -Float.MAX_VALUE
        for (i in 0 until 4) {
            minX = min(minX, quad.x[i])
            maxX = max(maxX, quad.x[i])
            minY = min(minY, quad.y[i])
            maxY = max(maxY, quad.y[i])
        }
        val w = source.width.toFloat()
        val h = source.height.toFloat()
        return Line(
            text = text,
            left = (minX / w).coerceIn(0f, 1f),
            top = (minY / h).coerceIn(0f, 1f),
            right = (maxX / w).coerceIn(0f, 1f),
            bottom = (maxY / h).coerceIn(0f, 1f),
            confidence = conf,
        )
    }

    // -----------------------------------------------------------------------
    // Text detection (DBNet)
    // -----------------------------------------------------------------------

    private class Quad(val x: FloatArray, val y: FloatArray)

    private fun detectBoxes(source: Bitmap): List<Quad> {
        val srcW = source.width
        val srcH = source.height
        if (srcW < 8 || srcH < 8) return emptyList()
        val limit = 1100f
        val ratio = min(1f, limit / max(srcW, srcH))
        val nw = max(32, (srcW * ratio / 32f).roundToInt() * 32)
        val nh = max(32, (srcH * ratio / 32f).roundToInt() * 32)
        val scaled = Bitmap.createScaledBitmap(source, nw, nh, true)
        val pixels = IntArray(nw * nh)
        scaled.getPixels(pixels, 0, nw, 0, 0, nw, nh)
        if (scaled !== source) scaled.recycle()

        val plane = nw * nh
        val buffer = FloatBuffer.allocate(3 * plane)
        for (i in 0 until plane) {
            val p = pixels[i]
            val r = ((p shr 16) and 0xFF) / 255f
            val g = ((p shr 8) and 0xFF) / 255f
            val b = (p and 0xFF) / 255f
            buffer.put(i, (r - 0.485f) / 0.229f)
            buffer.put(plane + i, (g - 0.456f) / 0.224f)
            buffer.put(2 * plane + i, (b - 0.406f) / 0.225f)
        }
        buffer.rewind()
        val input = OnnxTensor.createTensor(env, buffer, longArrayOf(1, 3, nh.toLong(), nw.toLong()))
        val prob: FloatArray
        try {
            detSession.run(mapOf("x" to input)).use { result ->
                prob = FloatArray(plane)
                (result.get(0) as OnnxTensor).floatBuffer.get(prob)
            }
        } finally {
            input.close()
        }

        val scaleX = srcW.toFloat() / nw
        val scaleY = srcH.toFloat() / nh
        val mask = BooleanArray(plane)
        val thresh = 0.30f
        for (i in 0 until plane) {
            mask[i] = prob[i] > thresh
        }
        val visited = BooleanArray(plane)
        val queue = IntArray(plane)
        val quads = ArrayList<Quad>()
        val unclip = 1.6f
        for (start in 0 until plane) {
            if (!mask[start] || visited[start]) continue
            var head = 0
            var tail = 0
            queue[tail++] = start
            visited[start] = true
            var sumX = 0.0
            var sumY = 0.0
            var sumXX = 0.0
            var sumYY = 0.0
            var sumXY = 0.0
            var count = 0
            while (head < tail) {
                val idx = queue[head++]
                val x = idx % nw
                val y = idx / nw
                sumX += x
                sumY += y
                sumXX += x.toDouble() * x
                sumYY += y.toDouble() * y
                sumXY += x.toDouble() * y
                count++
                for (dy in -1..1) {
                    val ny = y + dy
                    if (ny < 0 || ny >= nh) continue
                    for (dx in -1..1) {
                        if (dx == 0 && dy == 0) continue
                        val nx = x + dx
                        if (nx < 0 || nx >= nw) continue
                        val ni = ny * nw + nx
                        if (mask[ni] && !visited[ni]) {
                            visited[ni] = true
                            queue[tail++] = ni
                        }
                    }
                }
            }
            if (count < 12) continue
            val cx = sumX / count
            val cy = sumY / count
            val covXX = sumXX / count - cx * cx
            val covYY = sumYY / count - cy * cy
            val covXY = sumXY / count - cx * cy
            val theta = 0.5 * atan2(2 * covXY, covXX - covYY)
            var ux = cos(theta)
            var uy = sin(theta)
            if (ux < 0) {
                ux = -ux
                uy = -uy
            }
            var vx = -uy
            var vy = ux
            if (vy < 0) {
                vx = -vx
                vy = -vy
            }
            var minU = Double.MAX_VALUE
            var maxU = -Double.MAX_VALUE
            var minV = Double.MAX_VALUE
            var maxV = -Double.MAX_VALUE
            for (k in 0 until tail) {
                val idx = queue[k]
                val x = (idx % nw).toDouble()
                val y = (idx / nw).toDouble()
                val du = (x - cx) * ux + (y - cy) * uy
                val dv = (x - cx) * vx + (y - cy) * vy
                if (du < minU) minU = du
                if (du > maxU) maxU = du
                if (dv < minV) minV = dv
                if (dv > maxV) maxV = dv
            }
            val boxW = maxU - minU
            val boxH = maxV - minV
            if (boxW < 4 || boxH < 3) continue
            val d = (boxW * boxH * unclip / max(2 * (boxW + boxH), 1e-6)).toFloat()
            val u0 = (minU - d).toFloat()
            val u1 = (maxU + d).toFloat()
            val v0 = (minV - d).toFloat()
            val v1 = (maxV + d).toFloat()
            val px = FloatArray(4)
            val py = FloatArray(4)
            // Corners: top-left, top-right, bottom-right, bottom-left.
            setCorner(0, cx, cy, ux, uy, vx, vy, u0.toDouble(), v0.toDouble(), px, py)
            setCorner(1, cx, cy, ux, uy, vx, vy, u1.toDouble(), v0.toDouble(), px, py)
            setCorner(2, cx, cy, ux, uy, vx, vy, u1.toDouble(), v1.toDouble(), px, py)
            setCorner(3, cx, cy, ux, uy, vx, vy, u0.toDouble(), v1.toDouble(), px, py)
            for (i in 0 until 4) {
                px[i] *= scaleX
                py[i] *= scaleY
            }
            quads.add(Quad(px, py))
        }
        return quads
    }

    private fun setCorner(
        index: Int,
        cx: Double,
        cy: Double,
        ux: Double,
        uy: Double,
        vx: Double,
        vy: Double,
        u: Double,
        v: Double,
        px: FloatArray,
        py: FloatArray,
    ) {
        px[index] = (cx + ux * u + vx * v).toFloat()
        py[index] = (cy + uy * u + vy * v).toFloat()
    }

    private fun cropQuad(source: Bitmap, quad: Quad): Bitmap? {
        val x = quad.x
        val y = quad.y
        val top = dist(x[0], y[0], x[1], y[1])
        val bottom = dist(x[3], y[3], x[2], y[2])
        val leftSide = dist(x[0], y[0], x[3], y[3])
        val rightSide = dist(x[1], y[1], x[2], y[2])
        val w = max(top, bottom)
        val h = max(leftSide, rightSide)
        if (w < 6f || h < 6f) return null
        val outH = 48
        val outW = max(8, (48f * w / h).roundToInt()).coerceAtMost(2400)
        val srcPts = floatArrayOf(x[0], y[0], x[1], y[1], x[2], y[2], x[3], y[3])
        val dstPts = floatArrayOf(
            0f, 0f,
            outW.toFloat(), 0f,
            outW.toFloat(), outH.toFloat(),
            0f, outH.toFloat(),
        )
        val matrix = Matrix()
        if (!matrix.setPolyToPoly(srcPts, 0, dstPts, 0, 4)) return null
        return try {
            val out = Bitmap.createBitmap(outW, outH, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(out)
            val paint = Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG)
            canvas.drawBitmap(source, matrix, paint)
            out
        } catch (e: Exception) {
            null
        }
    }

    private fun dist(x0: Float, y0: Float, x1: Float, y1: Float): Float {
        val dx = x1 - x0
        val dy = y1 - y0
        return sqrt(dx * dx + dy * dy)
    }

    // -----------------------------------------------------------------------
    // Text recognition (PP-OCRv5 mobile rec, CTC)
    // -----------------------------------------------------------------------

    private fun recognizeLine(crop: Bitmap): Pair<String, Float> {
        val w = crop.width
        val h = crop.height
        if (w < 2 || h != 48) return "" to 0f
        val pixels = IntArray(w * h)
        crop.getPixels(pixels, 0, w, 0, 0, w, h)
        val plane = w * h
        val bytes = ByteBuffer.allocateDirect(3 * plane * 4).order(ByteOrder.nativeOrder())
        val buffer = bytes.asFloatBuffer()
        for (i in 0 until plane) {
            val p = pixels[i]
            val r = ((p shr 16) and 0xFF) / 127.5f - 1f
            val g = ((p shr 8) and 0xFF) / 127.5f - 1f
            val b = (p and 0xFF) / 127.5f - 1f
            buffer.put(i, r)
            buffer.put(plane + i, g)
            buffer.put(2 * plane + i, b)
        }
        buffer.rewind()
        val input = OnnxTensor.createTensor(env, buffer, longArrayOf(1, 3, 48, w.toLong()))
        try {
            recSession.run(mapOf("x" to input)).use { result ->
                // Shape is [1, steps, characters].
                val output = result.get(0) as OnnxTensor
                val shape = output.info.shape
                val values = output.floatBuffer
                val row = FloatArray(shape[2].toInt())
                val sb = StringBuilder()
                var prev = -1
                var probSum = 0f
                var probCount = 0
                val dictSize = dict.size
                repeat(shape[1].toInt()) {
                    values.get(row)
                    var best = 0
                    var bestVal = row[0]
                    for (c in 1 until row.size) {
                        if (row[c] > bestVal) {
                            bestVal = row[c]
                            best = c
                        }
                    }
                    if (best != prev && best != 0) {
                        val ch: String = when {
                            best <= dictSize -> dict[best - 1]
                            best == dictSize + 1 -> " "
                            else -> ""
                        }
                        if (ch.isNotEmpty()) {
                            sb.append(ch)
                            probSum += bestVal
                            probCount++
                        }
                    }
                    prev = best
                }
                val conf = if (probCount > 0) probSum / probCount else 0f
                return sb.toString().trim() to conf
            }
        } finally {
            input.close()
        }
    }
}
