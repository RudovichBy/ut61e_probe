package com.rudovich.ut61e_probe

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // USB Host-транспорт для UT61E+ (OTG): канал ut61e/usb_host.
        UsbHostPlugin.register(this, flutterEngine.dartExecutor.binaryMessenger)
    }
}
