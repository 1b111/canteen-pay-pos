package com.zkfingerpos

import android.app.Activity
import android.nfc.NdefRecord
import android.nfc.NfcAdapter
import android.nfc.Tag
import android.nfc.tech.Ndef
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.nio.charset.Charset

/**
 * The till's built-in card reader (NFC).
 *
 * Each tap is passed to Flutter as one string: the text written on the card
 * if it names a student ("schoolcard.comSVT00001"), otherwise the card's chip
 * number in capital hex ("04A1B2C3D4").
 *
 * A USB card reader that plugs in like a keyboard does not come through here;
 * the Flutter side reads what it types.
 */
class CardBridge(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : EventChannel.StreamHandler, NfcAdapter.ReaderCallback {

    private val main = Handler(Looper.getMainLooper())
    private val adapter: NfcAdapter? = NfcAdapter.getDefaultAdapter(activity)
    private var sink: EventChannel.EventSink? = null
    private var wanted = false
    private var resumed = false

    init {
        MethodChannel(messenger, "vaultpos/cards").setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    wanted = true
                    if (resumed) enable()
                    result.success(adapter?.isEnabled == true)
                }
                else -> result.notImplemented()
            }
        }
        EventChannel(messenger, "vaultpos/cards/events").setStreamHandler(this)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    fun onResume() {
        resumed = true
        if (wanted) enable()
    }

    fun onPause() {
        resumed = false
        try {
            adapter?.disableReaderMode(activity)
        } catch (_: Exception) {
        }
    }

    private fun enable() {
        val nfc = adapter ?: return
        if (!nfc.isEnabled) return
        try {
            nfc.enableReaderMode(
                activity,
                this,
                NfcAdapter.FLAG_READER_NFC_A or
                    NfcAdapter.FLAG_READER_NFC_B or
                    NfcAdapter.FLAG_READER_NFC_F or
                    NfcAdapter.FLAG_READER_NFC_V,
                null,
            )
        } catch (e: Exception) {
            Log.w("CardBridge", "Could not switch the card reader on: ${e.message}")
        }
    }

    override fun onTagDiscovered(tag: Tag) {
        val value = writtenText(tag) ?: tag.id.joinToString("") { "%02X".format(it) }
        if (value.isEmpty()) return
        main.post { sink?.success(value) }
    }

    /** The card's own text, but only when it is one of ours. */
    private fun writtenText(tag: Tag): String? {
        return try {
            val message = Ndef.get(tag)?.cachedNdefMessage ?: return null
            for (record in message.records) {
                val text = textOf(record) ?: continue
                if (text.contains("schoolcard", ignoreCase = true)) return text.trim()
            }
            null
        } catch (e: Exception) {
            null
        }
    }

    private fun textOf(record: NdefRecord): String? {
        if (record.tnf != NdefRecord.TNF_WELL_KNOWN) return null
        val payload = record.payload ?: return null
        return when {
            record.type.contentEquals(NdefRecord.RTD_TEXT) && payload.isNotEmpty() -> {
                // First byte: bit 7 = UTF-16, low six bits = language code length.
                val status = payload[0].toInt()
                val langLength = status and 0x3F
                val charset = if (status and 0x80 == 0) Charsets.UTF_8 else Charsets.UTF_16
                if (payload.size <= 1 + langLength) null
                else String(payload, 1 + langLength, payload.size - 1 - langLength, charset)
            }
            record.type.contentEquals(NdefRecord.RTD_URI) && payload.size > 1 ->
                // First byte is an abbreviation for "http://www." and the like.
                String(payload, 1, payload.size - 1, Charset.forName("UTF-8"))
            else -> null
        }
    }
}
