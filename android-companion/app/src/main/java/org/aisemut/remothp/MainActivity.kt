package org.aisemut.remothp

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.media.projection.MediaProjectionManager
import android.os.Bundle
import android.provider.Settings
import android.view.Gravity
import android.view.WindowManager
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AppCompatActivity
import androidx.core.content.ContextCompat

/**
 * Consumer-friendly Android Companion UI: no Developer Options required!
 * Auto-discovers RemotHP on macOS via Bonjour/NSD, accepts 6-char Pair Code, and starts MediaProjection.
 */
class MainActivity : AppCompatActivity() {

    private lateinit var discoveryManager: NsdDiscoveryManager
    private lateinit var macsContainer: LinearLayout
    private lateinit var hostInput: EditText
    private lateinit var portInput: EditText
    private lateinit var tokenInput: EditText
    private lateinit var accessibilityStatusText: TextView
    private lateinit var actionButton: Button

    private val projectionLauncher = registerForActivityResult(
        ActivityResultContracts.StartActivityForResult()
    ) { result ->
        if (result.resultCode == Activity.RESULT_OK && result.data != null) {
            val host = hostInput.text.toString().trim()
            val port = portInput.text.toString().trim().toIntOrNull() ?: 27190
            val token = tokenInput.text.toString().trim().uppercase()

            val svcIntent = Intent(this, MirrorForegroundService::class.java).apply {
                putExtra(MirrorForegroundService.EXTRA_RESULT_CODE, result.resultCode)
                putExtra(MirrorForegroundService.EXTRA_RESULT_DATA, result.data)
                putExtra(MirrorForegroundService.EXTRA_HOST, host)
                putExtra(MirrorForegroundService.EXTRA_PORT, port)
                putExtra(MirrorForegroundService.EXTRA_TOKEN, token)
            }
            ContextCompat.startForegroundService(this, svcIntent)
            updateButtonState(true)
            Toast.makeText(this, "Mirroring started!", Toast.LENGTH_SHORT).show()
        } else {
            Toast.makeText(this, "Screen sharing permission denied.", Toast.LENGTH_SHORT).show()
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val root = ScrollView(this).apply {
            setBackgroundColor(Color.parseColor("#111216"))
        }

        val content = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(48, 72, 48, 64)
        }

        val title = TextView(this).apply {
            text = "RemotHP Companion"
            textSize = 24f
            setTextColor(Color.WHITE)
            setTypeface(null, Typeface.BOLD)
        }

        val subtitle = TextView(this).apply {
            text = "Mirror & control Android from your Mac — no cable, no Developer Options."
            textSize = 13f
            setTextColor(Color.parseColor("#A0A4B0"))
            setPadding(0, 8, 0, 32)
        }

        val nearbyLabel = TextView(this).apply {
            text = "NEARBY MACS ON WI-FI"
            textSize = 11f
            setTextColor(Color.parseColor("#7C8292"))
            setTypeface(null, Typeface.BOLD)
            setPadding(0, 0, 0, 12)
        }

        macsContainer = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(0, 0, 0, 24)
        }

        hostInput = EditText(this).apply {
            hint = "Mac IP (auto-filled when Mac found)"
            setTextColor(Color.WHITE)
            setHintTextColor(Color.parseColor("#666B7A"))
        }

        portInput = EditText(this).apply {
            hint = "Port (27190)"
            setText("27190")
            setTextColor(Color.WHITE)
            setHintTextColor(Color.parseColor("#666B7A"))
        }

        tokenInput = EditText(this).apply {
            hint = "6-character Pair Code shown on Mac"
            setTextColor(Color.WHITE)
            setHintTextColor(Color.parseColor("#666B7A"))
        }

        accessibilityStatusText = TextView(this).apply {
            textSize = 13f
            setPadding(0, 28, 0, 10)
        }

        val accessibilityBtn = Button(this).apply {
            text = "Enable Touch Control (Accessibility)"
            setOnClickListener {
                startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
            }
        }

        actionButton = Button(this).apply {
            text = "Start Mirroring to Mac"
            setPadding(0, 28, 0, 28)
            setOnClickListener {
                if (MirrorForegroundService.isRunning) {
                    stopService(Intent(this@MainActivity, MirrorForegroundService::class.java))
                    updateButtonState(false)
                } else {
                    startMirroringFlow()
                }
            }
        }

        content.addView(title)
        content.addView(subtitle)
        content.addView(nearbyLabel)
        content.addView(macsContainer)
        content.addView(hostInput)
        content.addView(portInput)
        content.addView(tokenInput)
        content.addView(accessibilityStatusText)
        content.addView(accessibilityBtn)
        content.addView(actionButton)

        root.addView(content)
        setContentView(root)

        discoveryManager = NsdDiscoveryManager(this) { macs ->
            renderDiscoveredMacs(macs)
        }
    }

    override fun onResume() {
        super.onResume()
        discoveryManager.start()
        refreshAccessibilityStatus()
        updateButtonState(MirrorForegroundService.isRunning)
    }

    override fun onPause() {
        super.onPause()
        discoveryManager.stop()
    }

    private fun renderDiscoveredMacs(macs: List<DiscoveredMac>) {
        macsContainer.removeAllViews()
        if (macs.isEmpty()) {
            macsContainer.addView(TextView(this).apply {
                text = "Searching for RemotHP on your Mac (same Wi-Fi or Hotspot)..."
                textSize = 12.5f
                setTextColor(Color.parseColor("#888D9C"))
            })
            return
        }

        for (mac in macs) {
            val btn = Button(this).apply {
                text = "${mac.name}  (${mac.host}:${mac.port})"
                gravity = Gravity.START or Gravity.CENTER_VERTICAL
                setOnClickListener {
                    hostInput.setText(mac.host)
                    portInput.setText(mac.port.toString())
                    Toast.makeText(this@MainActivity, "Selected ${mac.name}", Toast.LENGTH_SHORT).show()
                }
            }
            macsContainer.addView(btn)
        }

        // Auto-fill first discovered Mac if empty
        if (hostInput.text.isNullOrBlank()) {
            hostInput.setText(macs.first().host)
            portInput.setText(macs.first().port.toString())
        }
    }

    private fun refreshAccessibilityStatus() {
        val enabled = RemoteControlAccessibilityService.instance != null
        accessibilityStatusText.text = if (enabled) {
            "Touch & Keyboard Control: ACTIVE"
        } else {
            "Touch & Keyboard Control: OFF (tap below to enable once)"
        }
        accessibilityStatusText.setTextColor(
            if (enabled) Color.parseColor("#4ADE80") else Color.parseColor("#FBBF24")
        )
    }

    private fun updateButtonState(running: Boolean) {
        actionButton.text = if (running) "Stop Mirroring" else "Start Mirroring to Mac"
        if (running) {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }

    private fun startMirroringFlow() {
        val host = hostInput.text.toString().trim()
        val token = tokenInput.text.toString().trim()
        if (host.isEmpty() || token.isEmpty()) {
            Toast.makeText(this, "Enter Mac IP and 6-char Pair Code first.", Toast.LENGTH_SHORT).show()
            return
        }
        val mpm = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        projectionLauncher.launch(mpm.createScreenCaptureIntent())
    }
}
