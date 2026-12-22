package com.cardcontacts.card_contacts

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        CardOcrBridge.register(
            flutterEngine.dartExecutor.binaryMessenger,
            applicationContext
        )
    }
}
