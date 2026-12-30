package com.zkfingerpos

import android.app.Activity
import android.app.Presentation
import android.content.Context
import android.hardware.display.DisplayManager
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.Display
import android.view.WindowManager
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * The screen that faces the student, on tills that have a second display.
 *
 * A second, small Flutter program (`customerDisplayMain` in main.dart) is
 * started on that display. The till tells it what to show; it never talks to
 * the network or the reader itself.
 *
 * On a till with one screen none of this starts and nothing is lost: the
 * vendor's screen already shows the amount, the name and the balance.
 */
class CustomerDisplayBridge(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : DisplayManager.DisplayListener {

    companion object {
        private const val TAG = "CustomerDisplay"
    }

    private val main = Handler(Looper.getMainLooper())
    private val displays = activity.getSystemService(Context.DISPLAY_SERVICE) as DisplayManager
    private val toTill = MethodChannel(messenger, "vaultpos/customer")

    private var engine: FlutterEngine? = null
    private var toScreen: MethodChannel? = null
    private var screenReady = false
    private var presentation: Presentation? = null
    private var lastView: Map<String, Any?>? = null
    private var started = false
    private var visible = false

    init {
        toTill.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    started = true
                    displays.registerDisplayListener(this, main)
                    refresh()
                    result.success(presentation != null)
                }
                "show" -> {
                    @Suppress("UNCHECKED_CAST")
                    lastView = call.arguments as? Map<String, Any?>
                    push()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun secondDisplay(): Display? =
        displays.getDisplays(DisplayManager.DISPLAY_CATEGORY_PRESENTATION).firstOrNull()

    private fun push() {
        val view = lastView ?: return
        if (screenReady) toScreen?.invokeMethod("show", view)
    }

    /** Shows, moves or removes the student's screen to match what is plugged in. */
    private fun refresh() {
        if (!started) return
        val display = if (visible) secondDisplay() else null
        val current = presentation
        if (display == null) {
            if (current != null) {
                dismiss()
                toTill.invokeMethod("secondScreen", false)
            }
            return
        }
        if (current != null && current.display.displayId == display.displayId) return
        dismiss()
        try {
            val flutter = engine ?: createEngine()
            val created = ScreenPresentation(activity, display, flutter)
            created.show()
            presentation = created
            flutter.lifecycleChannel.appIsResumed()
            toTill.invokeMethod("secondScreen", true)
        } catch (e: WindowManager.InvalidDisplayException) {
            Log.w(TAG, "The second screen went away before it could be used")
            presentation = null
        } catch (e: Exception) {
            Log.e(TAG, "Could not start the student's screen", e)
            presentation = null
        }
    }

    private fun createEngine(): FlutterEngine {
        // No plugins: this screen only draws what it is told.
        val created = FlutterEngine(activity.applicationContext, null, false)
        val channel = MethodChannel(created.dartExecutor.binaryMessenger, "vaultpos/customer_view")
        channel.setMethodCallHandler { call, result ->
            if (call.method == "ready") {
                screenReady = true
                push()
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
        created.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint(
                FlutterInjector.instance().flutterLoader().findAppBundlePath(),
                "customerDisplayMain",
            )
        )
        engine = created
        toScreen = channel
        return created
    }

    private fun dismiss() {
        try {
            presentation?.dismiss()
        } catch (_: Exception) {
        }
        presentation = null
    }

    fun onResume() {
        visible = true
        refresh()
    }

    fun onStop() {
        visible = false
        if (presentation != null) {
            dismiss()
            engine?.lifecycleChannel?.appIsPaused()
        }
    }

    fun release() {
        if (started) displays.unregisterDisplayListener(this)
        dismiss()
        engine?.destroy()
        engine = null
        toScreen = null
        screenReady = false
    }

    override fun onDisplayAdded(displayId: Int) = refresh()

    override fun onDisplayRemoved(displayId: Int) = refresh()

    override fun onDisplayChanged(displayId: Int) {}

    private class ScreenPresentation(
        outer: Context,
        display: Display,
        private val engine: FlutterEngine,
    ) : Presentation(outer, display) {

        private var view: FlutterView? = null

        override fun onCreate(savedInstanceState: Bundle?) {
            super.onCreate(savedInstanceState)
            val created = FlutterView(context)
            setContentView(created)
            created.attachToFlutterEngine(engine)
            view = created
        }

        override fun onStop() {
            view?.detachFromFlutterEngine()
            view = null
            super.onStop()
        }
    }
}
