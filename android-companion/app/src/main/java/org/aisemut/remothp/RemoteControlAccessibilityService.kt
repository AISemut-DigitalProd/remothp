package org.aisemut.remothp

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.Color
import android.graphics.Path
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.DisplayMetrics
import android.util.Log
import android.view.Display
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import org.json.JSONObject
import kotlin.math.abs

/**
 * Executes touch, swipe, scroll, navigation, typing, and reliable standby keep-awake overlay
 * from macOS without Developer Options / ADB.
 */
class RemoteControlAccessibilityService : AccessibilityService() {

    companion object {
        @Volatile
        var instance: RemoteControlAccessibilityService? = null
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var keepAwakeView: View? = null
    private var isKeepAwakeActive: Boolean = false
    private var isDimStandby: Boolean = false

    private var touchStartX: Float = 0f
    private var touchStartY: Float = 0f
    private var touchStartTime: Long = 0L
    private var currentPath: Path? = null

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
        if (MirrorForegroundService.isRunning) {
            setStandbyKeepAwake(active = true, dimScreen = isDimStandby)
        }
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {}
    override fun onInterrupt() {}

    override fun onDestroy() {
        removeKeepAwakeOverlayNow()
        if (instance === this) instance = null
        super.onDestroy()
    }

    /**
     * Maintains a 1x1 transparent TYPE_ACCESSIBILITY_OVERLAY window with FLAG_KEEP_SCREEN_ON
     * so Android never times out or kills MediaProjection while mirroring.
     * When [dimScreen] is true, sets hardware screenBrightness to 1% (ultra-dim standby)
     * without affecting MediaProjection capture brightness on Mac.
     */
    fun setStandbyKeepAwake(active: Boolean, dimScreen: Boolean = isDimStandby) {
        isKeepAwakeActive = active
        isDimStandby = dimScreen
        mainHandler.post {
            if (!active) {
                removeKeepAwakeOverlayNow()
                return@post
            }
            try {
                val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
                val params = WindowManager.LayoutParams(
                    1,
                    1,
                    WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
                    WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON or
                        WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                        WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                        WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
                    PixelFormat.TRANSLUCENT
                ).apply {
                    gravity = Gravity.TOP or Gravity.START
                    x = 0
                    y = 0
                    screenBrightness = if (dimScreen) 0.01f else WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                }

                val existing = keepAwakeView
                if (existing != null) {
                    wm.updateViewLayout(existing, params)
                } else {
                    val v = View(this).apply { setBackgroundColor(Color.TRANSPARENT) }
                    wm.addView(v, params)
                    keepAwakeView = v
                }
            } catch (e: Exception) {
                Log.w("RemotHP", "Could not update keep-awake overlay", e)
            }
        }
    }

    private fun removeKeepAwakeOverlayNow() {
        val v = keepAwakeView ?: return
        keepAwakeView = null
        try {
            val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
            wm.removeViewImmediate(v)
        } catch (_: Exception) {}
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
            "screen_dim" -> {
                val dim = obj.optBoolean("on", false)
                setStandbyKeepAwake(active = true, dimScreen = dim)
            }
        }
    }

    /// Returns the fresh physical display pixel size (updates immediately on Fold/Unfold & rotation)
    /// so touch coordinates align 1:1 with MediaProjection video frames.
    private fun getRealScreenSize(): Pair<Float, Float> {
        val dm = getSystemService(Context.DISPLAY_SERVICE) as DisplayManager
        val display = dm.getDisplay(Display.DEFAULT_DISPLAY)
        if (display != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val displayCtx = createDisplayContext(display)
            val wm = displayCtx.getSystemService(WindowManager::class.java)
            if (wm != null) {
                val bounds = wm.maximumWindowMetrics.bounds
                if (bounds.width() > 0 && bounds.height() > 0) {
                    return Pair(bounds.width().toFloat(), bounds.height().toFloat())
                }
            }
        }
        val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val bounds = wm.maximumWindowMetrics.bounds
            Pair(bounds.width().toFloat(), bounds.height().toFloat())
        } else {
            val metrics = DisplayMetrics()
            @Suppress("DEPRECATION")
            wm.defaultDisplay.getRealMetrics(metrics)
            Pair(metrics.widthPixels.toFloat(), metrics.heightPixels.toFloat())
        }
    }

    private fun handleTouch(obj: JSONObject) {
        val action = obj.optInt("a", -1)
        val x = obj.optDouble("x", 0.0).toFloat()
        val y = obj.optDouble("y", 0.0).toFloat()

        val (realW, realH) = getRealScreenSize()
        val streamW = obj.optDouble("w", realW.toDouble()).toFloat().coerceAtLeast(1f)
        val streamH = obj.optDouble("h", realH.toDouble()).toFloat().coerceAtLeast(1f)
        val sx = (x / streamW) * realW
        val sy = (y / streamH) * realH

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
        val (realW, realH) = getRealScreenSize()
        val streamW = obj.optDouble("w", realW.toDouble()).toFloat().coerceAtLeast(1f)
        val streamH = obj.optDouble("h", realH.toDouble()).toFloat().coerceAtLeast(1f)
        val sx = (obj.optDouble("x", streamW / 2.0).toFloat() / streamW) * realW
        val sy = (obj.optDouble("y", streamH / 2.0).toFloat() / streamH) * realH
        val dx = obj.optDouble("dx", 0.0).toFloat().coerceIn(-300f, 300f)
        val dy = obj.optDouble("dy", 0.0).toFloat().coerceIn(-300f, 300f)

        val endX = (sx + dx).coerceIn(10f, realW - 10f)
        val endY = (sy + dy).coerceIn(10f, realH - 10f)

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
