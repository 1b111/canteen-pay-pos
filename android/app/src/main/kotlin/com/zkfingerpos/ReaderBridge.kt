package com.zkfingerpos

import android.Manifest
import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Base64
import android.util.Log
import com.zkfingerpos.reader.ZKFingerManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Connects the Flutter app to the ZKTeco fingerprint reader.
 *
 * Takes over what UsbDeviceController and UsbReceiver did in the previous
 * app: finding the reader, asking Android for permission to use it, and
 * noticing when it is plugged in or pulled out.
 */
class ReaderBridge(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler, ZKFingerManager.Listener {

    companion object {
        private const val TAG = "ReaderBridge"
        private const val ACTION_USB_PERMISSION = "com.zkfingerpos.USB_PERMISSION"
        const val REQUEST_STORAGE = 9
    }

    private val main = Handler(Looper.getMainLooper())

    // One thread for everything slow (opening the reader, loading templates),
    // so the screen never waits on it and the steps stay in order.
    private val worker: ExecutorService = Executors.newSingleThreadExecutor()
    private val usb = activity.getSystemService(Context.USB_SERVICE) as UsbManager
    private val zk = ZKFingerManager.getInstance(activity)

    private var sink: EventChannel.EventSink? = null
    private var started = false
    private var receiverRegistered = false
    @Volatile private var opening = false
    @Volatile private var status = "disconnected"

    init {
        MethodChannel(messenger, "vaultpos/reader").setMethodCallHandler(this)
        EventChannel(messenger, "vaultpos/reader/events").setStreamHandler(this)
        zk.setListener(this)
    }

    // ── Flutter → Android ──

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> {
                start()
                result.success(null)
            }
            "setTemplates" -> {
                val raw = call.argument<Map<String, String>>("templates") ?: emptyMap()
                worker.execute {
                    val decoded = HashMap<String, ByteArray>(raw.size)
                    for ((id, b64) in raw) decode(b64)?.let { decoded[id] = it }
                    zk.setTemplates(decoded)
                }
                result.success(null)
            }
            "upsertTemplate" -> {
                val id = call.argument<String>("id")
                val bytes = decode(call.argument<String>("template"))
                if (id != null && bytes != null) worker.execute { zk.upsertTemplate(id, bytes) }
                result.success(null)
            }
            "removeTemplate" -> {
                call.argument<String>("id")?.let { id -> worker.execute { zk.removeTemplate(id) } }
                result.success(null)
            }
            "startEnroll" -> {
                val id = call.argument<String>("id")
                if (id == null) {
                    result.error("bad_args", "id is required", null)
                } else {
                    // Answer only once the reader is really waiting for scans.
                    worker.execute {
                        zk.startEnrollment(id)
                        main.post { result.success(null) }
                    }
                }
            }
            "cancelEnroll" -> {
                worker.execute { zk.cancelEnrollment() }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun decode(b64: String?): ByteArray? {
        if (b64.isNullOrBlank()) return null
        return try {
            Base64.decode(b64, Base64.DEFAULT)
        } catch (e: IllegalArgumentException) {
            null
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
        // Whoever starts listening gets told where things stand.
        events?.success(mapOf("type" to "status", "status" to status))
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    private fun emit(event: Map<String, Any?>) {
        main.post { sink?.success(event) }
    }

    private fun setStatus(value: String) {
        status = value
        emit(mapOf("type" to "status", "status" to value))
    }

    // ── Finding and opening the reader ──

    private fun start() {
        if (started) {
            // Asked again (for example after a refusal): have another look.
            if (!zk.isConnected) lookForReader()
            return
        }
        started = true
        registerReceiver()
        requestStorageThenBegin()
    }

    /**
     * The reader's kit writes working files on older Android versions and
     * needed the storage permission there. Newer versions neither ask nor
     * need it.
     */
    private fun requestStorageThenBegin() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            begin()
            return
        }
        val needed = arrayOf(
            Manifest.permission.READ_EXTERNAL_STORAGE,
            Manifest.permission.WRITE_EXTERNAL_STORAGE,
        ).filter {
            activity.checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED
        }
        if (needed.isEmpty()) begin()
        else activity.requestPermissions(needed.toTypedArray(), REQUEST_STORAGE)
    }

    /** From the activity, once the storage question has been answered. */
    fun onPermissionsResult(requestCode: Int) {
        // Carry on whatever the answer was, as the previous app did.
        if (requestCode == REQUEST_STORAGE) begin()
    }

    private fun begin() {
        if (!handleIntent(activity.intent)) lookForReader()
    }

    /**
     * Android starts (or re-delivers to) the app when the reader is plugged
     * in, with permission already given. Returns true if this intent was that.
     */
    fun handleIntent(intent: Intent?): Boolean {
        if (intent?.action != UsbManager.ACTION_USB_DEVICE_ATTACHED) return false
        if (!started) return false
        val device = deviceFrom(intent) ?: findReader() ?: return false
        if (device.vendorId != ZKFingerManager.ZKTECO_VID) return false
        requestOrOpen(device)
        return true
    }

    private fun findReader(): UsbDevice? =
        usb.deviceList.values.firstOrNull { it.vendorId == ZKFingerManager.ZKTECO_VID }

    private fun lookForReader() {
        if (zk.isConnected || opening) return
        val device = findReader()
        if (device == null) {
            setStatus("disconnected")
            return
        }
        requestOrOpen(device)
    }

    private fun requestOrOpen(device: UsbDevice) {
        if (usb.hasPermission(device)) {
            open(device.vendorId, device.productId)
            return
        }
        setStatus("connecting")
        // Android fills the answer into this intent, so it has to be mutable,
        // and newer versions insist that a mutable one names this app.
        val intent = Intent(ACTION_USB_PERMISSION).setPackage(activity.packageName)
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            PendingIntent.FLAG_MUTABLE
        } else {
            0
        }
        usb.requestPermission(device, PendingIntent.getBroadcast(activity, 0, intent, flags))
    }

    private fun open(vid: Int, pid: Int) {
        if (zk.isConnected || opening) return
        opening = true
        setStatus("connecting")
        worker.execute {
            val ok = try {
                zk.init(vid, pid)
            } catch (t: Throwable) {
                Log.e(TAG, "Opening the reader failed", t)
                false
            }
            opening = false
            if (!ok) setStatus("disconnected")
        }
    }

    private fun deviceFrom(intent: Intent): UsbDevice? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(UsbManager.EXTRA_DEVICE, UsbDevice::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(UsbManager.EXTRA_DEVICE)
        }

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.action) {
                ACTION_USB_PERMISSION -> {
                    // Do not trust the extras to be there; look at the facts.
                    val device = findReader()
                    when {
                        device != null && usb.hasPermission(device) ->
                            open(device.vendorId, device.productId)
                        device != null -> setStatus("denied")
                        else -> setStatus("disconnected")
                    }
                }
                UsbManager.ACTION_USB_DEVICE_ATTACHED -> {
                    val device = deviceFrom(intent) ?: return
                    if (device.vendorId != ZKFingerManager.ZKTECO_VID) return
                    if (zk.isConnected) {
                        worker.execute {
                            zk.closeDevice()
                            main.post { requestOrOpen(device) }
                        }
                    } else {
                        requestOrOpen(device)
                    }
                }
                UsbManager.ACTION_USB_DEVICE_DETACHED -> {
                    val device = deviceFrom(intent)
                    if (device != null && device.vendorId != ZKFingerManager.ZKTECO_VID) return
                    // Unknown device: only react if our reader is really gone.
                    if (device == null && findReader() != null) return
                    zk.markDisconnected()
                    worker.execute { zk.closeDevice() }
                    setStatus("disconnected")
                }
            }
        }
    }

    private fun registerReceiver() {
        if (receiverRegistered) return
        val filter = IntentFilter().apply {
            addAction(ACTION_USB_PERMISSION)
            addAction(UsbManager.ACTION_USB_DEVICE_ATTACHED)
            addAction(UsbManager.ACTION_USB_DEVICE_DETACHED)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            activity.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            activity.registerReceiver(receiver, filter)
        }
        receiverRegistered = true
    }

    fun release() {
        if (receiverRegistered) {
            try {
                activity.unregisterReceiver(receiver)
            } catch (_: Exception) {
            }
            receiverRegistered = false
        }
        zk.setListener(null)
        worker.execute { zk.closeDevice() }
        worker.shutdown()
    }

    // ── Reader → Flutter ──

    override fun onConnected() = setStatus("connected")

    override fun onDisconnected() = setStatus("disconnected")

    override fun onMatch(studentId: String, score: Int) =
        emit(mapOf("type" to "match", "id" to studentId, "score" to score))

    override fun onUnknown() = emit(mapOf("type" to "unknown"))

    override fun onPoorScan() = emit(mapOf("type" to "poor"))

    override fun onEnrollProgress(scansRemaining: Int) =
        emit(mapOf("type" to "enrollProgress", "remaining" to scansRemaining))

    override fun onEnrollDuplicate(existingStudentId: String) =
        emit(mapOf("type" to "enrollDuplicate", "id" to existingStudentId))

    override fun onEnrollWrongFinger() = emit(mapOf("type" to "enrollWrongFinger"))

    override fun onEnrollDone(finalTemplate: ByteArray) =
        emit(
            mapOf(
                "type" to "enrollDone",
                "template" to Base64.encodeToString(finalTemplate, Base64.NO_WRAP),
            )
        )

    override fun onEnrollError(message: String) =
        emit(mapOf("type" to "enrollError", "message" to message))

    override fun onDeviceError(message: String) {
        Log.e(TAG, message)
        setStatus("disconnected")
    }
}
