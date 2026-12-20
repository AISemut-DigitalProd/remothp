package org.aisemut.remothp

import android.app.Activity
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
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
import android.util.Log
import android.view.Surface
import org.json.JSONObject
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Foreground service capturing the Android screen via MediaProjection + hardware H.264 MediaCodec
 * and streaming low-latency video + receiving touch/keyboard control from RemotHP macOS.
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
    private var mediaProjection: MediaProjection? = null
    private var virtualDisplay: VirtualDisplay? = null
    private var mediaCodec: MediaCodec? = null
    private var inputSurface: Surface? = null
    private var socket: Socket? = null
    private var workerThread: Thread? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIF_ID, buildNotification(), ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
        } else {
            startForeground(NOTIF_ID, buildNotification())
        }
        isRunning = true
        stopped.set(false)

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
        lastStatus = "Connecting to $host:$port..."

        workerThread = Thread {
            runStreamLoop(projection, host, port, token)
        }.apply {
            name = "RemotHP-Stream"
            start()
        }

        return START_NOT_STICKY
    }

    override fun onDestroy() {
        stopped.set(true)
        isRunning = false
        cleanup()
        super.onDestroy()
    }

    private fun runStreamLoop(projection: MediaProjection, host: String, port: Int, token: String) {
        try {
            val metrics = resources.displayMetrics
            // Keep width/height even and cap long side to 1600px for smooth 60fps Wi-Fi streaming
            val maxDim = 1600
            val scale = minOf(1.0f, maxDim.toFloat() / maxOf(metrics.widthPixels, metrics.heightPixels))
            val encWidth = ((metrics.widthPixels * scale).toInt() / 16) * 16
            val encHeight = ((metrics.heightPixels * scale).toInt() / 16) * 16
            val dpi = metrics.densityDpi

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

            // 3. Configure hardware H.264 MediaCodec encoder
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
            mediaCodec = codec
            inputSurface = surface

            // REQUIRED on Android 14+ (API 34+): register MediaProjection.Callback BEFORE createVirtualDisplay
            val callbackHandler = Handler(Looper.getMainLooper())
            projection.registerCallback(object : MediaProjection.Callback() {
                override fun onStop() {
                    stopped.set(true)
                    cleanup()
                    stopSelf()
                }
            }, callbackHandler)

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

            // Request an immediate sync/keyframe so macOS displays the screen right away
            try {
                val params = Bundle().apply {
                    putInt(MediaCodec.PARAMETER_KEY_REQUEST_SYNC_FRAME, 0)
                }
                codec.setParameters(params)
            } catch (_: Exception) {}

            // 4. Drain encoded Annex-B H.264 frames and stream to Mac
            var sentFrames = 0
            val bufferInfo = MediaCodec.BufferInfo()
            while (!stopped.get()) {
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
                    try {
                        val params = Bundle().apply {
                            putInt(MediaCodec.PARAMETER_KEY_REQUEST_SYNC_FRAME, 0)
                        }
                        codec.setParameters(params)
                    } catch (_: Exception) {}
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

    private fun cleanup() {
        try { virtualDisplay?.release() } catch (_: Exception) {}
        try { mediaCodec?.stop() } catch (_: Exception) {}
        try { mediaCodec?.release() } catch (_: Exception) {}
        try { inputSurface?.release() } catch (_: Exception) {}
        try { mediaProjection?.stop() } catch (_: Exception) {}
        try { socket?.close() } catch (_: Exception) {}
        virtualDisplay = null
        mediaCodec = null
        inputSurface = null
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
            .setContentText("Mirroring screen wirelessly to your Mac")
            .setSmallIcon(android.R.drawable.ic_menu_share)
            .setOngoing(true)
            .build()
    }
}
