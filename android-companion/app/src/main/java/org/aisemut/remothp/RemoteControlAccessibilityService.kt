package org.aisemut.remothp

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.Path
import android.os.Bundle
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import org.json.JSONObject
import kotlin.math.abs

/**
 * Executes touch, swipe, scroll, navigation, and typing from macOS without Developer Options / ADB.
 */
class RemoteControlAccessibilityService : AccessibilityService() {

    companion object {
        @Volatile
        var instance: RemoteControlAccessibilityService? = null
    }

    private var touchStartX: Float = 0f
    private var touchStartY: Float = 0f
    private var touchStartTime: Long = 0L
    private var currentPath: Path? = null

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {}
    override fun onInterrupt() {}

    override fun onDestroy() {
        if (instance === this) instance = null
        super.onDestroy()
    }

    fun handleControlJson(jsonStr: String) {
        val obj = try {
            JSONObject(jsonStr)
        } catch (_: Exception) {
            return
        }

        when (obj.optString("t")) {
            "touch" -> handleTouch(obj)
            "scroll" -> handleScroll(obj)
            "nav" -> handleNav(obj.optString("k"))
            "text" -> handleText(obj.optString("s"))
            "key" -> handleKey(obj.optString("k"))
            "clipboard" -> handleClipboard(obj.optString("s"), obj.optBoolean("paste", true))
        }
    }

    private fun handleTouch(obj: JSONObject) {
        val action = obj.optInt("a", -1)
        val x = obj.optDouble("x", 0.0).toFloat()
        val y = obj.optDouble("y", 0.0).toFloat()

        // Scale from stream coordinates to current physical display pixels
        val metrics = resources.displayMetrics
        val streamW = obj.optDouble("w", metrics.widthPixels.toDouble()).toFloat().coerceAtLeast(1f)
        val streamH = obj.optDouble("h", metrics.heightPixels.toDouble()).toFloat().coerceAtLeast(1f)
        val sx = (x / streamW) * metrics.widthPixels
        val sy = (y / streamH) * metrics.heightPixels

        when (action) {
            0 -> { // DOWN
                touchStartX = sx
                touchStartY = sy
                touchStartTime = System.currentTimeMillis()
                currentPath = Path().apply { moveTo(sx, sy) }
            }
            2 -> { // MOVE
                currentPath?.lineTo(sx, sy)
            }
            1 -> { // UP
                val path = currentPath ?: Path().apply { moveTo(sx, sy) }
                val dx = abs(sx - touchStartX)
                val dy = abs(sy - touchStartY)
                val elapsed = (System.currentTimeMillis() - touchStartTime).coerceIn(25L, 900L)
                if (dx > 6f || dy > 6f) {
                    path.lineTo(sx, sy)
                }
                val stroke = GestureDescription.StrokeDescription(path, 0L, elapsed)
                dispatchGesture(GestureDescription.Builder().addStroke(stroke).build(), null, null)
                currentPath = null
            }
        }
    }

    private fun handleScroll(obj: JSONObject) {
        val metrics = resources.displayMetrics
        val streamW = obj.optDouble("w", metrics.widthPixels.toDouble()).toFloat().coerceAtLeast(1f)
        val streamH = obj.optDouble("h", metrics.heightPixels.toDouble()).toFloat().coerceAtLeast(1f)
        val sx = (obj.optDouble("x", streamW / 2.0).toFloat() / streamW) * metrics.widthPixels
        val sy = (obj.optDouble("y", streamH / 2.0).toFloat() / streamH) * metrics.heightPixels
        val dx = obj.optDouble("dx", 0.0).toFloat().coerceIn(-300f, 300f)
        val dy = obj.optDouble("dy", 0.0).toFloat().coerceIn(-300f, 300f)

        val endX = (sx + dx).coerceIn(10f, metrics.widthPixels - 10f)
        val endY = (sy + dy).coerceIn(10f, metrics.heightPixels - 10f)

        val path = Path().apply {
            moveTo(sx, sy)
            lineTo(endX, endY)
        }
        val stroke = GestureDescription.StrokeDescription(path, 0L, 120L)
        dispatchGesture(GestureDescription.Builder().addStroke(stroke).build(), null, null)
    }

    private fun handleNav(key: String) {
        when (key) {
            "back" -> performGlobalAction(GLOBAL_ACTION_BACK)
            "home" -> performGlobalAction(GLOBAL_ACTION_HOME)
            "recents" -> performGlobalAction(GLOBAL_ACTION_RECENTS)
        }
    }

    private fun handleText(text: String) {
        if (text.isEmpty()) return
        val focused = findFocus(AccessibilityNodeInfo.FOCUS_INPUT) ?: return
        val existing = focused.text?.toString() ?: ""
        val args = Bundle().apply {
            putCharSequence(AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE, existing + text)
        }
        focused.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
    }

    private fun handleKey(key: String) {
        val focused = findFocus(AccessibilityNodeInfo.FOCUS_INPUT) ?: return
        when (key) {
            "backspace" -> {
                val existing = focused.text?.toString() ?: ""
                if (existing.isNotEmpty()) {
                    val args = Bundle().apply {
                        putCharSequence(
                            AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE,
                            existing.dropLast(1)
                        )
                    }
                    focused.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)
                }
            }
            "enter" -> {
                focused.performAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_IME_ENTER.id)
            }
            "copy" -> focused.performAction(AccessibilityNodeInfo.ACTION_COPY)
            "cut" -> focused.performAction(AccessibilityNodeInfo.ACTION_CUT)
            "select_all" -> {
                val len = focused.text?.length ?: 0
                val args = Bundle().apply {
                    putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_START_INT, 0)
                    putInt(AccessibilityNodeInfo.ACTION_ARGUMENT_SELECTION_END_INT, len)
                }
                focused.performAction(AccessibilityNodeInfo.ACTION_SET_SELECTION, args)
            }
        }
    }

    private fun handleClipboard(text: String, paste: Boolean) {
        val cm = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        cm.setPrimaryClip(ClipData.newPlainText("RemotHP", text))
        if (paste) {
            findFocus(AccessibilityNodeInfo.FOCUS_INPUT)?.performAction(AccessibilityNodeInfo.ACTION_PASTE)
        }
    }
}
