package com.kpssoyun.kpss_tarih_cografya_oyunu

import android.content.Context
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val sessionChannel = "atlas_masasi/session"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, sessionChannel)
            .setMethodCallHandler { call, result ->
                val prefs = getSharedPreferences("atlas_masasi_session", Context.MODE_PRIVATE)
                when (call.method) {
                    "read" -> {
                        val refreshToken = prefs.getString("refreshToken", null)
                        val uid = prefs.getString("uid", null)
                        if (refreshToken == null || uid == null) {
                            result.success(null)
                        } else {
                            result.success(
                                mapOf(
                                    "refreshToken" to refreshToken,
                                    "uid" to uid,
                                ),
                            )
                        }
                    }

                    "write" -> {
                        val refreshToken = call.argument<String>("refreshToken")
                        val uid = call.argument<String>("uid")
                        if (refreshToken.isNullOrBlank() || uid.isNullOrBlank()) {
                            result.error("invalid_session", "Eksik oturum verisi", null)
                        } else {
                            prefs.edit()
                                .putString("refreshToken", refreshToken)
                                .putString("uid", uid)
                                .apply()
                            result.success(null)
                        }
                    }

                    "clear" -> {
                        prefs.edit().clear().apply()
                        result.success(null)
                    }

                    else -> result.notImplemented()
                }
            }
    }
}
