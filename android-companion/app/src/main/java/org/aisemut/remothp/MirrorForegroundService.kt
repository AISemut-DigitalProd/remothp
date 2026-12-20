package org.aisemut.remothp

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.content.res.Configuration
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.util.DisplayMetrics
import android.util.Log
import android.view.Display
import android.view.Surface
import android.view.WindowManager
import org.json.JSONObject
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Foreground service capturing the Android screen via MediaProjection + hardware H.264 MediaCodec.
 * Features:
 * - Keeps the phone awake in dim standby (WakeLock) so mirroring never auto-stops on screen timeout.
 * - Dynamically detects Galaxy Z Fold Cover <-> Main transitions and orientation changes,
 *   reconfiguring the H.264 encoder & VirtualDisplay live so the macOS window resizes automatically.
 */
class MirrorForegroundService : Service() {

    companion object {
        const val EXTRA_RESULT_CODE = "result_code"
        const val EXTRA_RESULT_DATA = "result_data"
        const val EXTRA_HOST = "host"
        const val EXTRA_PORT = "port"
        const val EXTRA_TOKEN = "token"

        private const val CHANNEL_ID = "remothp_mirror_channel"
        private const val NOTIF_ID = 1001

        @Volatile
        var isRunning: Boolean = false

        @Volatile
        var lastStatus: String = "Idle"
    }

    private val stopped = AtomicBoolean(false)
    private val needsReconfigure = AtomicBoolean(false)
    private var mediaProjection: MediaProjection? = null
    private var virtualDisplay: VirtualDisplay? = null
    private var mediaCodec: MediaCodec? = null
    private var inputSurface: Surface? = null
    private var socket: Socket? = null
    private var workerThread: Thread? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var partialWakeLock: PowerManager.WakeLock? = null
    private var displayListener: DisplayManager.DisplayListener? = null
    private var lastRealWidth: Int = 0
    private var lastRealHeight: Int = 0
    private var lastSentDpi: Int = 0

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIF_ID, buildNotification(), ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
        } else {
            startForeground(NOTIF_ID, buildNotification())
        }
        isRunning = true
        stopped.set(false)
        needsReconfigure.set(false)

        val resultCode = intent?.getIntExtra(EXTRA_RESULT_CODE, Activity.RESULT_CANCELED) ?: Activity.RESULT_CANCELED
        @Suppress("DEPRECATION")
        val resultData = intent?.getParcelableExtra<Intent>(EXTRA_RESULT_DATA)
        val host = intent?.getStringExtra(EXTRA_HOST) ?: ""
        val port = intent?.getIntExtra(EXTRA_PORT, 27190) ?: 27190
        val token = intent?.getStringExtra(EXTRA_TOKEN) ?: ""

        if (resultCode != Activity.RESULT_OK || resultData == null || host.isEmpty() || token.isEmpty()) {
            lastStatus = "Invalid parameters (missing host, code, or screen permission)."
            stopSelf()
            return START_NOT_STICKY
        }

        val mpm = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        val projection = mpm.getMediaProjection(resultCode, resultData)
        if (projection == null) {
            lastStatus = "Failed to obtain MediaProjection."
            stopSelf()
            return START_NOT_STICKY
        }
        mediaProjection = projection
        acquireStandbyWakeLock()
        registerDisplayChangeListener()
        lastStatus = "Connecting to $host:$port..."

        workerThread = Thread {
            runStreamLoop(projection, host, port, token)
        }.apply {
            name = "RemotHP-Stream"
            start()
        }

        return START_NOT_STICKY
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        checkDisplayDimensionsChanged()
    }

    override fun onDestroy() {
        stopped.set(true)
        isRunning = false
        cleanup()
        super.onDestroy()
    }

    private fun acquireStandbyWakeLock() {
        // Primary: 1x1 transparent TYPE_ACCESSIBILITY_OVERLAY with FLAG_KEEP_SCREEN_ON
        // (reliably prevents screen sleep on Android 13-15 / Samsung One UI even when unplugged on Wi-Fi)
        RemoteControlAccessibilityService.instance?.setStandbyKeepAwake(active = true, dimScreen = false)

        // Fallback: CPU Partial WakeLock + Screen Dim WakeLock (if Accessibility isn't enabled yet)
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
            val pwl = pm.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                "RemotHP::MirrorCpuWakeLock"
            )
            pwl.setReferenceCounted(false)
            pwl.acquire(8 * 60 * 60 * 1000L)
            partialWakeLock = pwl

            @Suppress("DEPRECATION")
            val wl = pm.newWakeLock(
                PowerManager.SCREEN_DIM_WAKE_LOCK or PowerManager.ON_AFTER_RELEASE,
                "RemotHP::MirrorStandbyWakeLock"
            )
            wl.setReferenceCounted(false)
            wl.acquire(8 * 60 * 60 * 1000L)
            wakeLock = wl
        } catch (e: Exception) {
            Log.w("RemotHP", "Could not acquire standby WakeLock", e)
        }
    }

    private fun registerDisplayChangeListener() {
        val dm = getSystemService(Context.DISPLAY_SERVICE) as DisplayManager
        val listener = object : DisplayManager.DisplayListener {
            override fun onDisplayAdded(displayId: Int) {}
            override fun onDisplayRemoved(displayId: Int) {}
            override fun onDisplayChanged(displayId: Int) {
                if (displayId == Display.DEFAULT_DISPLAY) {
                    checkDisplayDimensionsChanged()
                }
            }
        }
        displayListener = listener
        dm.registerDisplayListener(listener, Handler(Looper.getMainLooper()))
    }

    private fun checkDisplayDimensionsChanged() {
        val (w, h, _) = readRealScreenMetrics()
        if (w > 0 && h > 0 && (w != lastRealWidth || h != lastRealHeight)) {
            needsReconfigure.set(true)
        }
    }

    /**
     * Reads fresh physical display metrics directly from the default Display context
     * so Samsung Galaxy Z Fold Cover <-> Main transitions are detected immediately.
     */
    private fun readRealScreenMetrics(): Triple<Int, Int, Int> {
        val dm = getSystemService(Context.DISPLAY_SERVICE) as DisplayManager
        val display = dm.getDisplay(Display.DEFAULT_DISPLAY)
        if (display != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val displayCtx = createDisplayContext(display)
            val wm = displayCtx.getSystemService(WindowManager::class.java)
            if (wm != null) {
                val bounds = wm.maximumWindowMetrics.bounds
                val dpi = displayCtx.resources.configuration.densityDpi.takeIf { it > 0 }
                    ?: resources.configuration.densityDpi
                if (bounds.width() > 0 && bounds.height() > 0) {
                    return Triple(bounds.width(), bounds.height(), dpi)
                }
            }
        }
        val wm = getSystemService(Context.WINDOW_SERVICE) as WindowManager
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val bounds = wm.maximumWindowMetrics.bounds
            Triple(bounds.width(), bounds.height(), resources.configuration.densityDpi)
        } else {
            val metrics = DisplayMetrics()
            @Suppress("DEPRECATION")
            wm.defaultDisplay.getRealMetrics(metrics)
            Triple(metrics.widthPixels, metrics.heightPixels, metrics.densityDpi)
        }
    }

    private fun computeEncoderDimensions(realWidth: Int, realHeight: Int): Pair<Int, Int> {
        val maxDim = 1600
        val scale = minOf(1.0f, maxDim.toFloat() / maxOf(realWidth, realHeight))
        val encWidth = maxOf(16, ((realWidth * scale).toInt() / 16) * 16)
        val encHeight = maxOf(16, ((realHeight * scale).toInt() / 16) * 16)
        return Pair(encWidth, encHeight)
    }

    private fun createH264Encoder(encWidth: Int, encHeight: Int): Pair<MediaCodec, Surface> {
        val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, encWidth, encHeight).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, 6_000_000)
            setInteger(MediaFormat.KEY_FRAME_RATE, 60)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 2)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
            }
        }

        val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        val surface = codec.createInputSurface()
        codec.start()
        return Pair(codec, surface)
    }

    /**
     * Creates or live-resizes the encoder while REUSING the existing VirtualDisplay.
     * On Android 14+, calling MediaProjection.createVirtualDisplay() a second time throws SecurityException
     * or stops the projection; calling virtualDisplay.resize() + setSurface() keeps the session alive seamlessly.
     */
    private fun configureOrResizeStream(
        projection: MediaProjection,
        callbackHandler: Handler,
        encWidth: Int,
        encHeight: Int,
        dpi: Int
    ): MediaCodec {
        val existingVD = virtualDisplay
        if (existingVD != null) {
            // Detach old surface BEFORE releasing old MediaCodec
            try { existingVD.setSurface(null) } catch (_: Exception) {}
            releaseCodecOnly()

            val (codec, surface) = createH264Encoder(encWidth, encHeight)
            mediaCodec = codec
            inputSurface = surface

            existingVD.resize(encWidth, encHeight, dpi)
            existingVD.setSurface(surface)
            requestSyncFrame(codec)
            return codec
        }

        releaseCodecOnly()
        val (codec, surface) = createH264Encoder(encWidth, encHeight)
        mediaCodec = codec
        inputSurface = surface

        virtualDisplay = projection.createVirtualDisplay(
            "RemotHP",
            encWidth,
            encHeight,
            dpi,
            DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
            surface,
            null,
            callbackHandler
        )

        requestSyncFrame(codec)
        return codec
    }

    private fun sendResizePacket(outStream: DataOutputStream, width: Int, height: Int, dpi: Int) {
        outStream.writeByte(0x12) // Resize metadata packet
        outStream.writeInt(width)
        outStream.writeInt(height)
        outStream.writeInt(dpi)
        outStream.flush()
    }

    private fun requestSyncFrame(codec: MediaCodec) {
        try {
            val params = Bundle().apply {
                putInt(MediaCodec.PARAMETER_KEY_REQUEST_SYNC_FRAME, 0)
            }
            codec.setParameters(params)
        } catch (_: Exception) {}
    }

    private fun runStreamLoop(projection: MediaProjection, host: String, port: Int, token: String) {
        try {
            val (realWidth, realHeight, dpi) = readRealScreenMetrics()
            lastRealWidth = realWidth
            lastRealHeight = realHeight
            val (encWidth, encHeight) = computeEncoderDimensions(realWidth, realHeight)

            val sock = Socket()
            sock.tcpNoDelay = true
            sock.connect(InetSocketAddress(host, port), 5000)
            socket = sock

            val outStream = DataOutputStream(BufferedOutputStream(sock.getOutputStream(), 65536))
            val inStream = DataInputStream(BufferedInputStream(sock.getInputStream()))

            // 1. Send handshake
            val meta = JSONObject().apply {
                put("token", token)
                put("deviceName", "${Build.MANUFACTURER} ${Build.MODEL}")
                put("manufacturer", Build.MANUFACTURER)
                put("model", Build.MODEL)
                put("width", encWidth)
                put("height", encHeight)
                put("dpi", dpi)
                put("codec", "h264")
            }.toString().toByteArray(Charsets.UTF_8)

            outStream.writeByte(0x52) // 'R'
            outStream.writeByte(0x01) // version 1
            outStream.writeShort(meta.size)
            outStream.write(meta)
            outStream.flush()

            // Wait for 1-byte OK ack (0x01)
            val ack = inStream.readByte().toInt()
            if (ack != 1) {
                lastStatus = "Mac rejected Pair Code. Check code on Mac."
                throw IllegalStateException("Mac rejected pairing code.")
            }
            lastStatus = "Streaming to $host:$port"

            // 2. Start control reader thread (Mac -> Android AccessibilityService)
            Thread {
                readControlLoop(inStream)
            }.apply {
                name = "RemotHP-Control"
                isDaemon = true
                start()
            }

            // 3. Register MediaProjection.Callback (mandatory on Android 14+) and start encoder
            val callbackHandler = Handler(Looper.getMainLooper())
            projection.registerCallback(object : MediaProjection.Callback() {
                override fun onStop() {
                    stopped.set(true)
                    cleanup()
                    stopSelf()
                }

                override fun onCapturedContentResize(width: Int, height: Int) {
                    if (width > 0 && height > 0) {
                        needsReconfigure.set(true)
                    }
                }
            }, callbackHandler)

            lastSentDpi = dpi
            var codec = configureOrResizeStream(projection, callbackHandler, encWidth, encHeight, dpi)

            // 4. Drain encoded Annex-B H.264 frames; dynamically reconfigure on Fold/Unfold or rotation!
            var sentFrames = 0
            var lastPollMs = System.currentTimeMillis()
            val bufferInfo = MediaCodec.BufferInfo()
            while (!stopped.get()) {
                val now = System.currentTimeMillis()
                if (now - lastPollMs >= 400L) {
                    lastPollMs = now
                    checkDisplayDimensionsChanged()
                }

                if (needsReconfigure.compareAndSet(true, false)) {
                    // Brief pause so fold/rotation layout settles
                    Thread.sleep(160)
                    val (newRealW, newRealH, newDpi) = readRealScreenMetrics()
                    if (newRealW > 0 && newRealH > 0 &&
                        (newRealW != lastRealWidth || newRealH != lastRealHeight || newDpi != lastSentDpi)
                    ) {
                        lastRealWidth = newRealW
                        lastRealHeight = newRealH
                        lastSentDpi = newDpi
                        val (newEncW, newEncH) = computeEncoderDimensions(newRealW, newRealH)
                        Log.i("RemotHP", "Live-resizing stream for fold/rotation: ${newRealW}x${newRealH} (${newDpi}dpi) -> ${newEncW}x${newEncH}")
                        codec = configureOrResizeStream(projection, callbackHandler, newEncW, newEncH, newDpi)
                        sendResizePacket(outStream, newEncW, newEncH, newDpi)
                        sentFrames = 0
                    }
                }

                val outIndex = codec.dequeueOutputBuffer(bufferInfo, 10_000)
                if (outIndex >= 0) {
                    val buf = codec.getOutputBuffer(outIndex)
                    if (buf != null && bufferInfo.size > 0) {
                        buf.position(bufferInfo.offset)
                        buf.limit(bufferInfo.offset + bufferInfo.size)
                        val bytes = ByteArray(bufferInfo.size)
                        buf.get(bytes)

                        val isConfig = (bufferInfo.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0
                        val isKeyFrame = (bufferInfo.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME) != 0
                        var flagsAndPts = bufferInfo.presentationTimeUs and 0x3FFF_FFFF_FFFF_FFFFL
                        if (isConfig) flagsAndPts = flagsAndPts or (1L shl 63)
                        if (isKeyFrame) flagsAndPts = flagsAndPts or (1L shl 62)

                        outStream.writeByte(0x10) // Video packet
                        outStream.writeLong(flagsAndPts)
                        outStream.writeInt(bytes.size)
                        outStream.write(bytes)
                        outStream.flush()
                        sentFrames++
                    }
                    codec.releaseOutputBuffer(outIndex, false)
                } else if (sentFrames < 3) {
                    requestSyncFrame(codec)
                }
            }
        } catch (e: Exception) {
            Log.e("RemotHP", "Mirror stream loop failed", e)
            lastStatus = "Error: ${e.message ?: e.javaClass.simpleName}"
        } finally {
            stopped.set(true)
            isRunning = false
            cleanup()
            stopSelf()
        }
    }

    private fun readControlLoop(inStream: DataInputStream) {
        try {
            while (!stopped.get()) {
                val len = inStream.readInt()
                if (len <= 0 || len > 1_048_576) break
                val body = ByteArray(len)
                inStream.readFully(body)
                val jsonStr = String(body, Charsets.UTF_8)
                RemoteControlAccessibilityService.instance?.handleControlJson(jsonStr)
            }
        } catch (_: Exception) {
            stopped.set(true)
        }
    }

    private fun releaseCodecOnly() {
        try { mediaCodec?.stop() } catch (_: Exception) {}
        try { mediaCodec?.release() } catch (_: Exception) {}
        try { inputSurface?.release() } catch (_: Exception) {}
        mediaCodec = null
        inputSurface = null
    }

    private fun cleanup() {
        RemoteControlAccessibilityService.instance?.setStandbyKeepAwake(active = false, dimScreen = false)

        try { virtualDisplay?.setSurface(null) } catch (_: Exception) {}
        try { virtualDisplay?.release() } catch (_: Exception) {}
        virtualDisplay = null
        releaseCodecOnly()

        try {
            displayListener?.let {
                val dm = getSystemService(Context.DISPLAY_SERVICE) as DisplayManager
                dm.unregisterDisplayListener(it)
            }
        } catch (_: Exception) {}
        displayListener = null

        try {
            wakeLock?.let { if (it.isHeld) it.release() }
        } catch (_: Exception) {}
        wakeLock = null

        try {
            partialWakeLock?.let { if (it.isHeld) it.release() }
        } catch (_: Exception) {}
        partialWakeLock = null

        try { mediaProjection?.stop() } catch (_: Exception) {}
        try { socket?.close() } catch (_: Exception) {}
        mediaProjection = null
        socket = null
    }

    private fun buildNotification(): Notification {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channel = NotificationChannel(
            CHANNEL_ID,
            "RemotHP Mirroring",
            NotificationManager.IMPORTANCE_LOW
        )
        nm.createNotificationChannel(channel)

        return Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("RemotHP Active")
            .setContentText("Mirroring screen wirelessly to your Mac (Standby Awake)")
            .setSmallIcon(android.R.drawable.ic_menu_share)
            .setOngoing(true)
            .build()
    }
}
