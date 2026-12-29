package com.rudovich.ut61e_probe

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbDeviceConnection
import android.hardware.usb.UsbEndpoint
import android.hardware.usb.UsbInterface
import android.hardware.usb.UsbManager
import android.os.Build
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * USB Host-транспорт для UT61E+ probe (Android 11+, OTG).
 *
 * Методы (MethodChannel ut61e/usb_host):
 *   enumerate -> [{vid,pid,product,manufacturer,deviceName,interfaceNumber}]
 *   open {vid,pid} -> {handle,deviceName}; внутри — системный диалог разрешения
 *   write {handle,data,reportId,useControl} -> int
 *   read {handle,timeoutMs} -> Uint8List|null
 *   feature {handle,data,reportId} -> int
 *   close {handle}
 *
 * События (EventChannel ut61e/usb_events): {type: attached|detached, vid,pid,deviceName}.
 *
 * Все USB-операции выполняются в фоновом пуле: bulkTransfer с таймаутом
 * блокирует поток, главный поток Android трогать нельзя.
 */
class UsbHostPlugin private constructor(private val context: Context) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    companion object {
        private const val METHOD_CHANNEL = "ut61e/usb_host"
        private const val EVENT_CHANNEL = "ut61e/usb_events"
        private const val ACTION_USB_PERMISSION = "com.rudovich.ut61e_probe.USB_PERMISSION"
        private const val REPORT_TYPE_OUTPUT = 0x02
        private const val REPORT_TYPE_FEATURE = 0x03
        private const val SET_REPORT = 0x09
        private const val REQUEST_TYPE_CLASS_INTERFACE = 0x21
        private const val IO_TIMEOUT_MS = 1000

        fun register(context: Context, messenger: io.flutter.plugin.common.BinaryMessenger) {
            val plugin = UsbHostPlugin(context.applicationContext)
            MethodChannel(messenger, METHOD_CHANNEL).setMethodCallHandler(plugin)
            EventChannel(messenger, EVENT_CHANNEL).setStreamHandler(plugin)
            plugin.registerReceivers()
        }
    }

    private class Conn(
        val device: UsbDevice,
        val connection: UsbDeviceConnection,
        val iface: UsbInterface,
        val epIn: UsbEndpoint?,
        val epOut: UsbEndpoint?,
    )

    private val usbManager = context.getSystemService(Context.USB_SERVICE) as UsbManager
    private val io = Executors.newCachedThreadPool()
    private val connections = ConcurrentHashMap<Int, Conn>()
    private var nextHandle = 1
    private var eventSink: EventChannel.EventSink? = null
    private val permissionLatches = ConcurrentHashMap<String, CountDownLatch>()
    private val permissionResults = ConcurrentHashMap<String, Boolean>()

    // --- Регистрация системных событий USB ---

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(ctx: Context, intent: Intent) {
            val device = intent.getParcelableExtra<UsbDevice>(UsbManager.EXTRA_DEVICE) ?: return
            when (intent.action) {
                ACTION_USB_PERMISSION -> {
                    val granted = intent.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false)
                    permissionResults[device.deviceName] = granted
                    permissionLatches[device.deviceName]?.countDown()
                }
                UsbManager.ACTION_USB_DEVICE_ATTACHED -> emit("attached", device)
                UsbManager.ACTION_USB_DEVICE_DETACHED -> {
                    emit("detached", device)
                    // Освобождаем соединение сразу, не дожидаясь цикла Dart.
                    val entry = connections.entries.firstOrNull { it.value.device.deviceName == device.deviceName }
                    if (entry != null) {
                        connections.remove(entry.key)
                        runCatching {
                            entry.value.connection.releaseInterface(entry.value.iface)
                            entry.value.connection.close()
                        }
                    }
                }
            }
        }
    }

    private fun registerReceivers() {
        val filter = IntentFilter().apply {
            addAction(ACTION_USB_PERMISSION)
            addAction(UsbManager.ACTION_USB_DEVICE_ATTACHED)
            addAction(UsbManager.ACTION_USB_DEVICE_DETACHED)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.registerReceiver(receiver, filter, Context.RECEIVER_EXPORTED)
        } else {
            context.registerReceiver(receiver, filter)
        }
    }

    private fun emit(type: String, device: UsbDevice) {
        eventSink?.success(
            mapOf(
                "type" to type,
                "vid" to device.vendorId,
                "pid" to device.productId,
                "deviceName" to device.deviceName,
            )
        )
    }

    // --- EventChannel ---

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    // --- MethodChannel ---

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        // USB-операции блокирующие — уводим с главного потока.
        io.execute {
            try {
                when (call.method) {
                    "enumerate" -> result.success(enumerate())
                    "open" -> open(call, result)
                    "write" -> write(call, result)
                    "read" -> read(call, result)
                    "feature" -> feature(call, result)
                    "close" -> close(call, result)
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("usb_error", e.message ?: "unknown", null)
            }
        }
    }

    private fun hidInterface(device: UsbDevice): UsbInterface? {
        for (i in 0 until device.interfaceCount) {
            val iface = device.getInterface(i)
            if (iface.interfaceClass == UsbConstants.USB_CLASS_HID) return iface
        }
        return null
    }

    private fun enumerate(): List<Map<String, Any?>> {
        return usbManager.deviceList.values.map { d ->
            mapOf(
                "vid" to d.vendorId,
                "pid" to d.productId,
                "product" to (d.productName ?: ""),
                "manufacturer" to (d.manufacturerName ?: ""),
                "deviceName" to d.deviceName,
                "interfaceNumber" to (hidInterface(d)?.id ?: -1),
            )
        }
    }

    private fun findDevice(vid: Int, pid: Int): UsbDevice? =
        usbManager.deviceList.values.firstOrNull { it.vendorId == vid && it.productId == pid }

    private fun awaitPermission(device: UsbDevice): Boolean {
        if (usbManager.hasPermission(device)) return true
        val latch = CountDownLatch(1)
        permissionLatches[device.deviceName] = latch
        permissionResults.remove(device.deviceName)
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val pi = PendingIntent.getBroadcast(
            context, 0, Intent(ACTION_USB_PERMISSION).setPackage(context.packageName), flags
        )
        usbManager.requestPermission(device, pi)
        // Ждём ответ пользователя (системный диалог), не более 30 с.
        latch.await(30, TimeUnit.SECONDS)
        permissionLatches.remove(device.deviceName)
        return permissionResults[device.deviceName] == true
    }

    private fun open(call: MethodCall, result: MethodChannel.Result) {
        val vid = call.argument<Int>("vid")!!
        val pid = call.argument<Int>("pid")!!
        val device = findDevice(vid, pid)
        if (device == null) {
            result.error("not_found", "Устройство $vid:$pid не найдено", null)
            return
        }
        if (!awaitPermission(device)) {
            result.error("permission_denied", "Разрешение USB не выдано", null)
            return
        }
        val iface = hidInterface(device)
        if (iface == null) {
            result.error("no_hid", "У устройства нет HID-интерфейса", null)
            return
        }
        val connection = usbManager.openDevice(device)
        if (connection == null) {
            result.error("open_failed", "Не удалось открыть устройство", null)
            return
        }
        // force=true отцепляет kernel-драйвер usbhid, если он занял интерфейс.
        if (!connection.claimInterface(iface, true)) {
            connection.close()
            result.error("claim_failed", "Не удалось захватить HID-интерфейс", null)
            return
        }
        var epIn: UsbEndpoint? = null
        var epOut: UsbEndpoint? = null
        for (i in 0 until iface.endpointCount) {
            val ep = iface.getEndpoint(i)
            if (ep.direction == UsbConstants.USB_DIR_IN) epIn = ep else epOut = ep
        }
        if (epIn == null) {
            connection.releaseInterface(iface)
            connection.close()
            result.error("no_in_endpoint", "Нет IN-эндпоинта", null)
            return
        }
        val handle = nextHandle++
        connections[handle] = Conn(device, connection, iface, epIn, epOut)
        result.success(mapOf("handle" to handle, "deviceName" to device.deviceName))
    }

    private fun conn(call: MethodCall): Conn? = connections[call.argument<Int>("handle")]

    private fun write(call: MethodCall, result: MethodChannel.Result) {
        val c = conn(call)
        if (c == null) {
            result.error("closed", "Соединение закрыто", null)
            return
        }
        val data = call.argument<ByteArray>("data")!!
        val reportId = call.argument<Int>("reportId") ?: 0
        val useControl = call.argument<Boolean>("useControl") ?: false
        val n = if (!useControl && c.epOut != null) {
            c.connection.bulkTransfer(c.epOut, data, data.size, IO_TIMEOUT_MS)
        } else {
            // SET_REPORT(Output) через control-передачу.
            c.connection.controlTransfer(
                REQUEST_TYPE_CLASS_INTERFACE, SET_REPORT,
                (REPORT_TYPE_OUTPUT shl 8) or reportId, c.iface.id,
                data, data.size, IO_TIMEOUT_MS
            )
        }
        if (n < 0) result.error("write_failed", "Ошибка записи USB", null)
        else result.success(n)
    }

    private fun read(call: MethodCall, result: MethodChannel.Result) {
        val c = conn(call)
        if (c == null) {
            result.error("closed", "Соединение закрыто", null)
            return
        }
        val timeoutMs = call.argument<Int>("timeoutMs") ?: 200
        val buf = ByteArray(64)
        val n = c.connection.bulkTransfer(c.epIn, buf, buf.size, timeoutMs)
        if (n <= 0) result.success(null) else result.success(buf.copyOf(n))
    }

    private fun feature(call: MethodCall, result: MethodChannel.Result) {
        val c = conn(call)
        if (c == null) {
            result.error("closed", "Соединение закрыто", null)
            return
        }
        val data = call.argument<ByteArray>("data")!!
        val reportId = call.argument<Int>("reportId") ?: 0
        val n = c.connection.controlTransfer(
            REQUEST_TYPE_CLASS_INTERFACE, SET_REPORT,
            (REPORT_TYPE_FEATURE shl 8) or reportId, c.iface.id,
            data, data.size, IO_TIMEOUT_MS
        )
        if (n < 0) result.error("feature_failed", "Ошибка feature report", null)
        else result.success(n)
    }

    private fun close(call: MethodCall, result: MethodChannel.Result) {
        val handle = call.argument<Int>("handle")
        val c = connections.remove(handle)
        if (c != null) {
            runCatching {
                c.connection.releaseInterface(c.iface)
                c.connection.close()
            }
        }
        result.success(null)
    }
}
