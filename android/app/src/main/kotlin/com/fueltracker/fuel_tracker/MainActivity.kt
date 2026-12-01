package com.fueltracker.fuel_tracker

import android.app.PictureInPictureParams
import android.os.Build
import android.util.Rational
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {

    /**
     * Android, kullanıcı uygulamadan ayrıldığında (Home tuşu, Recents, vb.)
     * bu callback'i tetikler. Burada otomatik olarak PiP moduna geçiyoruz.
     *
     * Gereksinim: API 26 (Android 8.0) ve üzeri.
     */
    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        enterPipIfSupported()
    }

    private fun enterPipIfSupported() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            // 16:9 en-boy oranı — gerekirse değiştirin.
            val params = PictureInPictureParams.Builder()
                .setAspectRatio(Rational(16, 9))
                .build()
            enterPictureInPictureMode(params)
        }
    }
}
