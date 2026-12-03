package com.fueltracker.fuel_tracker

import android.Manifest
import android.bluetooth.BluetoothDevice
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var bluetoothEventSink: EventChannel.EventSink? = null
    private var bluetoothReceiverRegistered = false

    private val bluetoothReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent == null) return
            val connected = when (intent.action) {
                BluetoothDevice.ACTION_ACL_CONNECTED -> true
                BluetoothDevice.ACTION_ACL_DISCONNECTED -> false
                else -> return
            }
            val device = intent.getParcelableExtra<BluetoothDevice>(
                BluetoothDevice.EXTRA_DEVICE,
            )
            val name = try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                    checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) !=
                    PackageManager.PERMISSION_GRANTED
                ) null else device?.name
            } catch (_: SecurityException) {
                null
            } ?: return

            bluetoothEventSink?.success(mapOf("name" to name, "connected" to connected))
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            OVERLAY_METHOD_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "requestPermission" -> result.success(requestOverlayPermission())
                "show" -> {
                    if (!hasOverlayPermission()) {
                        requestOverlayPermission()
                        result.success(false)
                    } else {
                        try {
                            val intent =
                                Intent(this, TripOverlayService::class.java).apply {
                                    action = TripOverlayService.ACTION_SHOW
                                    putExtra(
                                        TripOverlayService.EXTRA_SPEED,
                                        call.argument<Double>("speedKmh") ?: 0.0,
                                    )
                                    putExtra(
                                        TripOverlayService.EXTRA_COST,
                                        call.argument<Double>("costTry") ?: 0.0,
                                    )
                                }
                            startService(intent)
                            result.success(true)
                        } catch (error: Exception) {
                            result.error(
                                "overlay_start_failed",
                                error.message,
                                null,
                            )
                        }
                    }
                }
                "hide" -> {
                    stopService(Intent(this, TripOverlayService::class.java))
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            OVERLAY_EVENT_CHANNEL,
        ).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                overlayEventSink = events
            }

            override fun onCancel(arguments: Any?) {
                overlayEventSink = null
            }
        })

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            BLUETOOTH_EVENT_CHANNEL,
        ).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                bluetoothEventSink = events
                registerBluetoothReceiver()
            }

            override fun onCancel(arguments: Any?) {
                bluetoothEventSink = null
                unregisterBluetoothReceiver()
            }
        })
    }

    private fun registerBluetoothReceiver() {
        if (bluetoothReceiverRegistered) return
        val filter = IntentFilter().apply {
            addAction(BluetoothDevice.ACTION_ACL_CONNECTED)
            addAction(BluetoothDevice.ACTION_ACL_DISCONNECTED)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(bluetoothReceiver, filter, Context.RECEIVER_EXPORTED)
        } else {
            @Suppress("DEPRECATION")
            registerReceiver(bluetoothReceiver, filter)
        }
        bluetoothReceiverRegistered = true
    }

    private fun unregisterBluetoothReceiver() {
        if (!bluetoothReceiverRegistered) return
        unregisterReceiver(bluetoothReceiver)
        bluetoothReceiverRegistered = false
    }

    override fun onDestroy() {
        unregisterBluetoothReceiver()
        super.onDestroy()
    }

    private fun requestOverlayPermission(): Boolean {
        if (hasOverlayPermission()) return true

        val intent = Intent(
            Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
            Uri.parse("package:$packageName"),
        )
        startActivity(intent)
        return false
    }

    private fun hasOverlayPermission(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.canDrawOverlays(this)

    companion object {
        private const val OVERLAY_METHOD_CHANNEL =
            "com.fueltracker.fuel_tracker/trip_overlay"
        private const val OVERLAY_EVENT_CHANNEL =
            "com.fueltracker.fuel_tracker/trip_overlay_events"
        private const val BLUETOOTH_EVENT_CHANNEL =
            "com.fueltracker.fuel_tracker/bluetooth_events"

        @Volatile
        var overlayEventSink: EventChannel.EventSink? = null
            private set

        fun notifyOverlayTapped() {
            overlayEventSink?.success(null)
        }
    }
}
