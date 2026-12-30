package com.zkfingerpos.reader;

import android.content.Context;
import android.util.Log;

import com.zkteco.android.biometric.FingerprintExceptionListener;
import com.zkteco.android.biometric.core.device.ParameterHelper;
import com.zkteco.android.biometric.core.device.TransportType;
import com.zkteco.android.biometric.core.utils.LogHelper;
import com.zkteco.android.biometric.module.fingerprintreader.FingerprintCaptureListener;
import com.zkteco.android.biometric.module.fingerprintreader.FingerprintSensor;
import com.zkteco.android.biometric.module.fingerprintreader.FingprintFactory;
import com.zkteco.android.biometric.module.fingerprintreader.ZKFingerService;
import com.zkteco.android.biometric.module.fingerprintreader.exception.FingerprintException;

import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.Map;

/**
 * The ZKTeco fingerprint reader: opening it, keeping the school's templates
 * in its matcher, matching each finger the moment it is scanned, and the
 * three-scan enrolment.
 *
 * Carried over from the previous app's ZKFingerManager (same kit calls, same
 * threshold, same enrolment rules), with these differences:
 *   - a finger is matched right here on the reader's own thread, so the app
 *     hears "this is student X" rather than raw bytes;
 *   - the template list is remembered and reloaded whenever the reader is
 *     (re)connected;
 *   - a scan the reader could not make out is reported as a poor scan, not as
 *     a device fault;
 *   - every call into the matcher goes through one lock.
 */
public class ZKFingerManager {

    private static final String TAG = "ZKFingerManager";
    private static final int DEVICE_INDEX       = 0;
    private static final int ENROLL_COUNT       = 3;
    private static final int IDENTIFY_THRESHOLD = 70;

    public static final int ZKTECO_VID = 0x1b55;

    public interface Listener {
        void onConnected();
        void onDisconnected();
        void onMatch(String studentId, int score);
        void onUnknown();
        void onPoorScan();
        void onEnrollProgress(int scansRemaining);
        void onEnrollDuplicate(String existingStudentId);
        void onEnrollWrongFinger();
        void onEnrollDone(byte[] finalTemplate);
        void onEnrollError(String message);
        void onDeviceError(String message);
    }

    private static ZKFingerManager instance;

    public static synchronized ZKFingerManager getInstance(Context context) {
        if (instance == null) {
            instance = new ZKFingerManager(context.getApplicationContext());
        }
        return instance;
    }

    private final Context context;
    private volatile FingerprintSensor fingerprintSensor;
    private volatile Listener listener;

    private volatile boolean isConnected = false;
    private volatile boolean isStarted   = false;
    private volatile boolean isClosing   = false;
    private boolean isReseted = false;

    private int usbVid = ZKTECO_VID;
    private int usbPid = 0;

    /** Guards the matcher and the enrolment state. */
    private final Object dbLock = new Object();
    /** Everything the matcher should hold: student id -> template. */
    private final Map<String, byte[]> wanted = new LinkedHashMap<>();

    private boolean  isEnrolling     = false;
    private int      enrollIndex     = 0;
    private final byte[][] enrollTemplates = new byte[ENROLL_COUNT][2048];
    private String   enrollUserId    = null;

    private ZKFingerManager(Context context) {
        this.context = context;
        LogHelper.setLevel(Log.WARN);
        LogHelper.setNDKLogLevel(Log.ASSERT);
    }

    public void setListener(Listener l) { this.listener = l; }

    public boolean isConnected() { return isConnected; }

    // ─── Device lifecycle ────────────────────────────────────────────────────

    public boolean init(int vid, int pid) {
        this.usbVid = vid;
        this.usbPid = pid;
        return openDevice();
    }

    public synchronized void closeDevice() {
        if (!isStarted && fingerprintSensor == null) return;
        isClosing   = true;
        isStarted   = false;
        isConnected = false;

        FingerprintSensor sensor = fingerprintSensor;
        // Null the reference first: the capture thread checks it and backs off.
        fingerprintSensor = null;

        if (sensor != null) {
            try {
                sensor.stopCapture(DEVICE_INDEX);
                Thread.sleep(300); // let the capture thread see the stop
                sensor.close(DEVICE_INDEX);
            } catch (FingerprintException e) {
                Log.e(TAG, "Close error: " + e.getMessage());
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
            } finally {
                try { FingprintFactory.destroy(sensor); } catch (Exception ignored) {}
            }
        }
        isClosing = false;
    }

    /** Called when the reader is unplugged. */
    public void markDisconnected() {
        boolean was = isConnected;
        isConnected = false;
        isStarted   = false;
        synchronized (dbLock) { resetEnrollment(); }
        Listener l = listener;
        if (l != null && was) l.onDisconnected();
    }

    private synchronized boolean openDevice() {
        try {
            createSensor();
            FingerprintSensor sensor = fingerprintSensor;
            if (sensor == null) { Log.e(TAG, "Sensor creation failed"); return false; }

            sensor.open(DEVICE_INDEX);
            sensor.setFingerprintCaptureListener(DEVICE_INDEX, captureListener);
            sensor.SetFingerprintExceptionListener(exceptionListener);

            // Fill the matcher before the first finger can arrive. From here
            // on, changes to the list go straight into the matcher too.
            synchronized (dbLock) {
                isConnected = true;
                reloadAllLocked();
            }

            sensor.startCapture(DEVICE_INDEX);

            isStarted   = true;
            isReseted   = false;

            Listener l = listener;
            if (l != null) l.onConnected();
            return true;

        } catch (FingerprintException e) {
            Log.e(TAG, "Failed to open sensor: " + e.getMessage());
            isConnected = false;
            tryReboot();
            return false;
        }
    }

    private void createSensor() {
        FingerprintSensor old = fingerprintSensor;
        if (old != null) {
            try { FingprintFactory.destroy(old); } catch (Exception ignored) {}
            fingerprintSensor = null;
        }
        Map<String, Object> params = new HashMap<>();
        params.put(ParameterHelper.PARAM_KEY_VID, usbVid);
        params.put(ParameterHelper.PARAM_KEY_PID, usbPid);
        fingerprintSensor = FingprintFactory.createFingerprintSensor(
                context, TransportType.USB, params);
    }

    private void tryReboot() {
        FingerprintSensor sensor = fingerprintSensor;
        if (sensor == null) return;
        try {
            sensor.openAndReboot(DEVICE_INDEX);
        } catch (FingerprintException ex) {
            Log.e(TAG, "Reboot failed: " + ex.getMessage());
            Listener l = listener;
            if (l != null) l.onDeviceError("The reader did not start. Unplug it and plug it in again.");
        }
    }

    // ─── Templates held by the matcher ───────────────────────────────────────

    /** Replaces the whole list. */
    public void setTemplates(Map<String, byte[]> templates) {
        synchronized (dbLock) {
            wanted.clear();
            wanted.putAll(templates);
            if (isConnected) reloadAllLocked();
        }
    }

    public void upsertTemplate(String studentId, byte[] template) {
        synchronized (dbLock) {
            wanted.put(studentId, template);
            if (!isConnected) return;
            // Never disturb a student who is in the middle of enrolling.
            if (isEnrolling && studentId.equals(enrollUserId)) return;
            ZKFingerService.del(studentId);
            int ret = ZKFingerService.save(template, studentId);
            if (ret != 0) Log.w(TAG, "Could not load template for " + studentId + " (ret=" + ret + ")");
        }
    }

    public void removeTemplate(String studentId) {
        synchronized (dbLock) {
            wanted.remove(studentId);
            if (isConnected) ZKFingerService.del(studentId);
        }
    }

    private void reloadAllLocked() {
        ZKFingerService.clear();
        int loaded = 0;
        for (Map.Entry<String, byte[]> e : wanted.entrySet()) {
            try {
                if (ZKFingerService.save(e.getValue(), e.getKey()) == 0) loaded++;
                else Log.w(TAG, "Could not load template for " + e.getKey());
            } catch (Exception ex) {
                Log.w(TAG, "Bad template for " + e.getKey() + ": " + ex.getMessage());
            }
        }
        Log.d(TAG, "Loaded " + loaded + "/" + wanted.size() + " templates");
    }

    // ─── Enrolment ───────────────────────────────────────────────────────────

    /** The next three scans belong to this student. */
    public void startEnrollment(String studentId) {
        synchronized (dbLock) {
            // Out of the matcher, so the student's own old print is not
            // reported as "already registered".
            if (isConnected) ZKFingerService.del(studentId);
            enrollUserId = studentId;
            enrollIndex  = 0;
            isEnrolling  = true;
        }
    }

    public void cancelEnrollment() {
        synchronized (dbLock) { resetEnrollment(); }
    }

    private void resetEnrollment() {
        isEnrolling  = false;
        enrollIndex  = 0;
        enrollUserId = null;
    }

    // ─── What happens when a finger is scanned ───────────────────────────────

    private void onTemplate(byte[] template) {
        Listener l = listener;
        if (l == null) return;

        synchronized (dbLock) {
            if (!isEnrolling) {
                byte[] bufIds = new byte[256];
                int ret = ZKFingerService.identify(template, bufIds, IDENTIFY_THRESHOLD, 1);
                if (ret > 0) {
                    String[] parts = new String(bufIds).split("\t");
                    String userId = parts[0].trim();
                    int score = parts.length > 1 ? safeParseInt(parts[1]) : ret;
                    l.onMatch(userId, score);
                } else {
                    l.onUnknown();
                }
                return;
            }

            // Already registered to somebody else?
            byte[] bufIds = new byte[256];
            int existing = ZKFingerService.identify(template, bufIds, IDENTIFY_THRESHOLD, 1);
            if (existing > 0) {
                String existingId = new String(bufIds).split("\t")[0].trim();
                if (!existingId.equals(enrollUserId)) {
                    resetEnrollment();
                    l.onEnrollDuplicate(existingId);
                    return;
                }
            }

            // Same finger as the scan before?
            if (enrollIndex > 0) {
                int score = ZKFingerService.verify(enrollTemplates[enrollIndex - 1], template);
                if (score <= 0) {
                    resetEnrollment();
                    l.onEnrollWrongFinger();
                    return;
                }
            }

            int len = Math.min(template.length, enrollTemplates[enrollIndex].length);
            java.util.Arrays.fill(enrollTemplates[enrollIndex], (byte) 0);
            System.arraycopy(template, 0, enrollTemplates[enrollIndex], 0, len);
            enrollIndex++;

            if (enrollIndex < ENROLL_COUNT) {
                l.onEnrollProgress(ENROLL_COUNT - enrollIndex);
                return;
            }

            // Three good scans: merge them into the template that is stored.
            byte[] regTemplate = new byte[2048];
            int mergeRet = ZKFingerService.merge(
                    enrollTemplates[0], enrollTemplates[1], enrollTemplates[2], regTemplate);
            if (mergeRet <= 0) {
                resetEnrollment();
                l.onEnrollError("The three scans could not be combined (" + mergeRet + "). Start again.");
                return;
            }

            String completedId = enrollUserId;
            int saveRet = ZKFingerService.save(regTemplate, completedId);
            if (saveRet != 0) {
                resetEnrollment();
                l.onEnrollError("The reader could not keep the new print (" + saveRet + "). Start again.");
                return;
            }

            byte[] finalTemplate = new byte[mergeRet];
            System.arraycopy(regTemplate, 0, finalTemplate, 0, mergeRet);
            wanted.put(completedId, finalTemplate);
            resetEnrollment();
            l.onEnrollDone(finalTemplate);
        }
    }

    private final FingerprintCaptureListener captureListener = new FingerprintCaptureListener() {
        @Override
        public void captureOK(byte[] fpImage) { /* image not used */ }

        @Override
        public void captureError(FingerprintException e) {
            // No finger on the glass. Normal; happens many times a second.
        }

        @Override
        public void extractOK(byte[] fpTemplate) {
            if (isClosing || fingerprintSensor == null) return;
            try {
                onTemplate(fpTemplate);
            } catch (Throwable t) {
                Log.e(TAG, "Scan handling failed", t);
            }
        }

        @Override
        public void extractError(int errorCode) {
            if (isClosing || fingerprintSensor == null) return;
            Listener l = listener;
            if (l != null) l.onPoorScan();
        }
    };

    private final FingerprintExceptionListener exceptionListener = new FingerprintExceptionListener() {
        @Override
        public void onDeviceException() {
            if (isClosing) return;
            Log.e(TAG, "Device exception — attempting reboot");
            if (!isReseted) {
                isReseted = true;
                FingerprintSensor sensor = fingerprintSensor;
                if (sensor != null) {
                    try {
                        sensor.openAndReboot(DEVICE_INDEX);
                    } catch (FingerprintException e) {
                        Log.e(TAG, "Reboot failed: " + e.getMessage());
                        isConnected = false;
                        isStarted   = false;
                        Listener l = listener;
                        if (l != null) l.onDeviceError("The reader stopped. Unplug it and plug it in again.");
                    }
                }
            }
        }
    };

    private int safeParseInt(String s) {
        try { return Integer.parseInt(s.trim()); }
        catch (NumberFormatException e) { return 0; }
    }
}
