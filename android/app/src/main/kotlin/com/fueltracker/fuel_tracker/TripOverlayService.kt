package com.fueltracker.fuel_tracker

import android.app.Service
import android.content.Intent
import android.graphics.PixelFormat
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.IBinder
import android.provider.Settings
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.WindowManager
import android.widget.TextView
import java.util.Locale
import kotlin.math.abs
import kotlin.math.roundToInt

class TripOverlayService : Service() {
    private lateinit var windowManager: WindowManager
    private var bubble: TextView? = null
    private lateinit var layoutParams: WindowManager.LayoutParams
    private var speedKmh = 0.0
    private var costTry = 0.0

    override fun onCreate() {
        super.onCreate()
        windowManager = getSystemService(WINDOW_SERVICE) as WindowManager
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val command = intent ?: return START_NOT_STICKY
        when (command.action) {
            ACTION_SHOW, ACTION_UPDATE -> {
                speedKmh = command.getDoubleExtra(EXTRA_SPEED, speedKmh)
                costTry = command.getDoubleExtra(EXTRA_COST, costTry)
                showOrUpdateBubble()
            }
            ACTION_HIDE -> stopSelf()
        }
        return START_NOT_STICKY
    }

    private fun showOrUpdateBubble() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M &&
            !Settings.canDrawOverlays(this)
        ) {
            stopSelf()
            return
        }

        val existingBubble = bubble
        if (existingBubble != null) {
            updateBubbleText(existingBubble)
            return
        }

        val size = (76 * resources.displayMetrics.density).roundToInt()
        layoutParams = WindowManager.LayoutParams(
            size,
            size,
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
            } else {
                @Suppress("DEPRECATION")
                WindowManager.LayoutParams.TYPE_PHONE
            },
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = (16 * resources.displayMetrics.density).roundToInt()
            y = (180 * resources.displayMetrics.density).roundToInt()
        }

        val view = TextView(this).apply {
            gravity = Gravity.CENTER
            setTextColor(0xFFFFFFFF.toInt())
            textSize = 12f
            setPadding(6, 6, 6, 6)
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(0xEE17324D.toInt())
                setStroke(
                    (2 * resources.displayMetrics.density).roundToInt(),
                    0xFF53C8E8.toInt(),
                )
            }
            setOnClickListener { bringAppToFront() }
        }
        updateBubbleText(view)
        installDragHandler(view)
        windowManager.addView(view, layoutParams)
        bubble = view
    }

    private fun updateBubbleText(view: TextView) {
        view.text = String.format(
            Locale.getDefault(),
            "%d km/h\n₺%.2f",
            speedKmh.roundToInt(),
            costTry,
        )
    }

    private fun installDragHandler(view: View) {
        val touchSlop = (8 * resources.displayMetrics.density).roundToInt()
        var startX = 0
        var startY = 0
        var downRawX = 0f
        var downRawY = 0f
        var dragged = false

        view.setOnTouchListener { touchedView, event ->
            when (event.action) {
                MotionEvent.ACTION_DOWN -> {
                    startX = layoutParams.x
                    startY = layoutParams.y
                    downRawX = event.rawX
                    downRawY = event.rawY
                    dragged = false
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = (event.rawX - downRawX).roundToInt()
                    val dy = (event.rawY - downRawY).roundToInt()
                    if (abs(dx) > touchSlop || abs(dy) > touchSlop) dragged = true
                    layoutParams.x = startX + dx
                    layoutParams.y = startY + dy
                    windowManager.updateViewLayout(touchedView, layoutParams)
                    true
                }
                MotionEvent.ACTION_UP -> {
                    if (!dragged) touchedView.performClick()
                    true
                }
                else -> true
            }
        }
    }

    private fun bringAppToFront() {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
        if (launchIntent != null) {
            launchIntent.addFlags(
                Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP,
            )
            startActivity(launchIntent)
        }
        MainActivity.notifyOverlayTapped()
    }

    override fun onDestroy() {
        bubble?.let(windowManager::removeView)
        bubble = null
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        const val ACTION_SHOW = "com.fueltracker.fuel_tracker.overlay.SHOW"
        const val ACTION_UPDATE = "com.fueltracker.fuel_tracker.overlay.UPDATE"
        const val ACTION_HIDE = "com.fueltracker.fuel_tracker.overlay.HIDE"
        const val EXTRA_SPEED = "speedKmh"
        const val EXTRA_COST = "costTry"
    }
}
