package com.raphael.raphael

import android.Manifest
import android.app.ActivityManager
import android.content.pm.PackageManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.os.StatFs
import android.location.Location
import android.location.LocationManager
import android.provider.AlarmClock
import androidx.lifecycle.Lifecycle
import java.util.concurrent.atomic.AtomicBoolean
import android.provider.ContactsContract.CommonDataKinds.Phone
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var bubbleChannel: MethodChannel? = null

    /** Answer for a pending calendar permission request. */
    private var calendarPermission: MethodChannel.Result? = null

    private fun hasCalendar(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.M ||
            (checkSelfPermission(Manifest.permission.READ_CALENDAR) == PackageManager.PERMISSION_GRANTED &&
                checkSelfPermission(Manifest.permission.WRITE_CALENDAR) == PackageManager.PERMISSION_GRANTED)

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == CALENDAR_REQUEST) {
            calendarPermission?.success(hasCalendar())
            calendarPermission = null
        }
        permissionWaits.remove(requestCode)?.let { (perm, result) -> result.success(has(perm)) }
    }

    /** Contacts / phone permission requests waiting for the user's answer. */
    private val permissionWaits = mutableMapOf<Int, Pair<String, MethodChannel.Result>>()

    private fun has(perm: String) = Build.VERSION.SDK_INT < Build.VERSION_CODES.M ||
        checkSelfPermission(perm) == PackageManager.PERMISSION_GRANTED

    companion object {
        private const val CALENDAR_REQUEST = 4711
        private const val CONTACTS_REQUEST = 4712
        private const val CALL_REQUEST = 4713
        private const val LOCATION_REQUEST = 4714
    }

    /** Set when the bubble opened the app before Dart was listening. */
    private var pendingOpenVoice = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Cold start: Dart is not listening yet; it asks via takePendingOpenVoice.
        if (takeOpenVoiceExtra(intent)) pendingOpenVoice = true
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (takeOpenVoiceExtra(intent)) {
            val channel = bubbleChannel
            if (channel != null) channel.invokeMethod("openVoice", null) else pendingOpenVoice = true
        }
    }

    private fun takeOpenVoiceExtra(intent: Intent?): Boolean {
        if (intent?.getBooleanExtra(BubbleService.EXTRA_OPEN_VOICE, false) != true) return false
        intent.removeExtra(BubbleService.EXTRA_OPEN_VOICE)
        return true
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        // Storage and RAM figures for the model manager; battery saver state.
        MethodChannel(messenger, "raphael/device")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "resources" -> {
                        val path = call.argument<String>("path") ?: filesDir.path
                        val memory = ActivityManager.MemoryInfo()
                        (getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager)
                            .getMemoryInfo(memory)
                        result.success(
                            mapOf(
                                "freeStorage" to StatFs(path).availableBytes,
                                "totalRam" to memory.totalMem,
                            )
                        )
                    }
                    // Install voices (e.g. Filipino) for the phone voice.
                    "ttsSettings" -> {
                        try {
                            startActivity(Intent("com.android.settings.TTS_SETTINGS").addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        } catch (e: Exception) {
                            startActivity(Intent(Settings.ACTION_SETTINGS))
                        }
                        result.success(null)
                    }
                    // Battery saver on: RAPHAEL reduces its animation rate.
                    "powerSave" -> result.success(
                        (getSystemService(Context.POWER_SERVICE) as PowerManager).isPowerSaveMode
                    )
                    else -> result.notImplemented()
                }
            }

        // Phone access: open apps; read and reply to message notifications.
        MethodChannel(messenger, "raphael/phone").setMethodCallHandler { call, result ->
            when (call.method) {
                "apps" -> {
                    val pm = packageManager
                    val launcher = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
                    val apps = pm.queryIntentActivities(launcher, 0)
                        .map { it.activityInfo.packageName to it.loadLabel(pm).toString() }
                        .filter { it.first != packageName }
                        .distinctBy { it.first }
                        .map { mapOf("package" to it.first, "label" to it.second) }
                    result.success(apps)
                }
                "openApp" -> {
                    val pkg = call.argument<String>("package")
                    val launch = pkg?.let { packageManager.getLaunchIntentForPackage(it) }
                    if (launch == null) {
                        result.success(false)
                    } else {
                        launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(launch)
                        result.success(true)
                    }
                }
                // Contacts and calls: runtime permissions the user grants.
                "hasPermission" -> result.success(
                    when (call.argument<String>("which")) {
                        "contacts" -> has(Manifest.permission.READ_CONTACTS)
                        "call" -> has(Manifest.permission.CALL_PHONE)
                        "location" -> has(Manifest.permission.ACCESS_COARSE_LOCATION)
                        else -> false
                    }
                )
                "requestPermission" -> {
                    val (perm, code) = when (call.argument<String>("which")) {
                        "contacts" -> Manifest.permission.READ_CONTACTS to CONTACTS_REQUEST
                        "call" -> Manifest.permission.CALL_PHONE to CALL_REQUEST
                        // Approximate is enough: either grant counts.
                        "location" -> Manifest.permission.ACCESS_COARSE_LOCATION to LOCATION_REQUEST
                        else -> { result.success(false); return@setMethodCallHandler }
                    }
                    if (has(perm)) {
                        result.success(true)
                    } else if (!lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) {
                        // Android shows permission dialogs only while RAPHAEL is on
                        // screen (e.g. not during hold-to-talk on the bubble).
                        result.success(false)
                    } else {
                        permissionWaits.remove(code)?.second?.success(false)
                        permissionWaits[code] = perm to result
                        val ask = if (code == LOCATION_REQUEST) {
                            arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, perm)
                        } else {
                            arrayOf(perm)
                        }
                        requestPermissions(ask, code)
                    }
                }
                "contacts" -> {
                    if (!has(Manifest.permission.READ_CONTACTS)) {
                        result.success(null)
                    } else {
                        val q = (call.argument<String>("query") ?: "").trim()
                        val out = ArrayList<Map<String, Any?>>()
                        // Match on the first word, Dart ranks whole names.
                        val first = q.split(" ").firstOrNull { it.isNotBlank() } ?: ""
                        runCatching {
                            contentResolver.query(
                                Phone.CONTENT_URI,
                                arrayOf(Phone.CONTACT_ID, Phone.DISPLAY_NAME, Phone.NUMBER, Phone.TYPE, Phone.LABEL),
                                "${Phone.DISPLAY_NAME} LIKE ?", arrayOf("%$first%"),
                                Phone.DISPLAY_NAME
                            )?.use { c ->
                                while (c.moveToNext() && out.size < 80) {
                                    val type = c.getInt(3)
                                    out.add(mapOf(
                                        "id" to c.getLong(0).toString(),
                                        "name" to (c.getString(1) ?: ""),
                                        "number" to (c.getString(2) ?: ""),
                                        "label" to Phone.getTypeLabel(resources, type, c.getString(4)).toString(),
                                    ))
                                }
                            }
                        }
                        result.success(out)
                    }
                }
                "call" -> {
                    val number = call.argument<String>("number")
                    if (number.isNullOrBlank() || !has(Manifest.permission.CALL_PHONE)) {
                        result.success(false)
                    } else {
                        val i = Intent(Intent.ACTION_CALL, Uri.fromParts("tel", number, null))
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        result.success(runCatching { startActivity(i) }.isSuccess)
                    }
                }
                // Where the phone is now: a fresh fix, else the last known one.
                "location" -> {
                    if (!has(Manifest.permission.ACCESS_COARSE_LOCATION)) {
                        result.success(null)
                        return@setMethodCallHandler
                    }
                    val lm = getSystemService(LOCATION_SERVICE) as LocationManager
                    val providers = buildList {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) add(LocationManager.FUSED_PROVIDER)
                        add(LocationManager.GPS_PROVIDER)
                        add(LocationManager.NETWORK_PROVIDER)
                    }.filter { runCatching { lm.isProviderEnabled(it) }.getOrDefault(false) }
                    val answered = AtomicBoolean(false)
                    fun answer(l: Location?) {
                        if (!answered.compareAndSet(false, true)) return
                        val best = l ?: providers.mapNotNull {
                            runCatching { lm.getLastKnownLocation(it) }.getOrNull()
                        }.maxByOrNull { it.time }
                        result.success(best?.let { mapOf("lat" to it.latitude, "lng" to it.longitude) })
                    }
                    if (providers.isEmpty()) {
                        answer(null)
                    } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        try {
                            lm.getCurrentLocation(providers.first(), null, mainExecutor) { answer(it) }
                            // No fix in time (indoors): use the last known place.
                            android.os.Handler(mainLooper).postDelayed({ answer(null) }, 10_000)
                        } catch (e: SecurityException) {
                            answer(null)
                        }
                    } else {
                        answer(null)
                    }
                }
                // Google Maps turn-by-turn; motorcycle mode ("l") where offered.
                "navigate" -> {
                    val to = call.argument<String>("to")?.trim().orEmpty()
                    if (to.isEmpty()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    val maps = Intent(Intent.ACTION_VIEW, Uri.parse("google.navigation:q=" + Uri.encode(to) + "&mode=l"))
                        .setPackage("com.google.android.apps.maps")
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    val any = Intent(Intent.ACTION_VIEW, Uri.parse("geo:0,0?q=" + Uri.encode(to)))
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    val i = if (maps.resolveActivity(packageManager) != null) maps else any
                    result.success(
                        i.resolveActivity(packageManager) != null && runCatching { startActivity(i) }.isSuccess
                    )
                }
                // A real alarm in the Clock app (standard AlarmClock intent).
                "setAlarm" -> {
                    val days = (call.argument<List<Int>>("days") ?: emptyList())
                        .map { it % 7 + 1 } // Dart Mon=1..Sun=7 -> Calendar Sun=1..Sat=7
                    val i = Intent(AlarmClock.ACTION_SET_ALARM).apply {
                        putExtra(AlarmClock.EXTRA_HOUR, call.argument<Int>("hour") ?: 0)
                        putExtra(AlarmClock.EXTRA_MINUTES, call.argument<Int>("minute") ?: 0)
                        call.argument<String>("label")?.let { putExtra(AlarmClock.EXTRA_MESSAGE, it) }
                        if (days.isNotEmpty()) putExtra(AlarmClock.EXTRA_DAYS, ArrayList(days))
                        putExtra(AlarmClock.EXTRA_SKIP_UI, true)
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    result.success(
                        i.resolveActivity(packageManager) != null &&
                            runCatching { startActivity(i) }.isSuccess
                    )
                }
                "showAlarms" -> {
                    val i = Intent(AlarmClock.ACTION_SHOW_ALARMS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    result.success(
                        i.resolveActivity(packageManager) != null &&
                            runCatching { startActivity(i) }.isSuccess
                    )
                }
                "notificationAccess" -> result.success(RaphaelNotificationListener.isAllowed(this))
                "openNotificationSettings" -> {
                    startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                    result.success(null)
                }
                "notifications" -> {
                    val listener = RaphaelNotificationListener.instance
                    if (listener == null) result.success(null) else result.success(listener.messages())
                }
                "reply" -> {
                    val listener = RaphaelNotificationListener.instance
                    val key = call.argument<String>("key")
                    val text = call.argument<String>("text")
                    result.success(listener != null && key != null && text != null && listener.reply(key, text))
                }
                else -> result.notImplemented()
            }
        }

        // Phone calendar (Google Calendar and others synced to the phone).
        MethodChannel(messenger, "raphael/calendar").setMethodCallHandler { call, result ->
            when (call.method) {
                "hasPermission" -> result.success(hasCalendar())
                "requestPermission" -> {
                    if (hasCalendar()) {
                        result.success(true)
                    } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        calendarPermission?.success(false)
                        calendarPermission = result
                        requestPermissions(
                            arrayOf(Manifest.permission.READ_CALENDAR, Manifest.permission.WRITE_CALENDAR),
                            CALENDAR_REQUEST,
                        )
                    } else {
                        result.success(true)
                    }
                }
                "events" -> {
                    if (!hasCalendar()) return@setMethodCallHandler result.success(null)
                    val start = (call.argument<Number>("start") ?: 0).toLong()
                    val end = (call.argument<Number>("end") ?: 0).toLong()
                    try {
                        result.success(PhoneCalendar.events(this, start, end))
                    } catch (e: Exception) {
                        result.error("calendar", e.message, null)
                    }
                }
                "insert" -> {
                    if (!hasCalendar()) return@setMethodCallHandler result.success(null)
                    try {
                        result.success(
                            PhoneCalendar.insert(
                                this,
                                call.argument<String>("title") ?: "Event",
                                (call.argument<Number>("start") ?: 0).toLong(),
                                (call.argument<Number>("end") ?: 0).toLong(),
                                call.argument<Boolean>("allDay") ?: false,
                                call.argument<String>("location"),
                            )
                        )
                    } catch (e: Exception) {
                        result.error("calendar", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        // Spoken reminders: the recorded sentence becomes a notification
        // sound in the media library, so Android can play it at the
        // reminder time even when RAPHAEL is not running (and after reboot).
        MethodChannel(messenger, "raphael/reminder_voice").setMethodCallHandler { call, result ->
            when (call.method) {
                "publish" -> {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return@setMethodCallHandler result.success(null)
                    val path = call.argument<String>("path")
                    val name = call.argument<String>("name")
                    if (path == null || name == null) return@setMethodCallHandler result.success(null)
                    try {
                        removeSound(name)
                        val values = android.content.ContentValues().apply {
                            put(android.provider.MediaStore.Audio.Media.DISPLAY_NAME, "$name.wav")
                            put(android.provider.MediaStore.Audio.Media.MIME_TYPE, "audio/wav")
                            put(
                                android.provider.MediaStore.Audio.Media.RELATIVE_PATH,
                                android.os.Environment.DIRECTORY_NOTIFICATIONS + "/RAPHAEL",
                            )
                            put(android.provider.MediaStore.Audio.Media.IS_NOTIFICATION, 1)
                            put(android.provider.MediaStore.Audio.Media.IS_PENDING, 1)
                        }
                        val uri = contentResolver.insert(
                            android.provider.MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, values,
                        ) ?: return@setMethodCallHandler result.success(null)
                        contentResolver.openOutputStream(uri)?.use { out ->
                            java.io.File(path).inputStream().use { it.copyTo(out) }
                        }
                        values.clear()
                        values.put(android.provider.MediaStore.Audio.Media.IS_PENDING, 0)
                        contentResolver.update(uri, values, null, null)
                        result.success(uri.toString())
                    } catch (e: Exception) {
                        result.error("reminder_voice", e.message, null)
                    }
                }
                "remove" -> {
                    val name = call.argument<String>("name")
                    if (name != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) removeSound(name)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        // Floating bubble (see BubbleService).
        // Hold-to-talk: the orb sends "press" / "release" to RAPHAEL.
        BubbleService.events = { m -> bubbleChannel?.invokeMethod(m, null) }
        // The orb passes hold-to-talk touches to RAPHAEL (see BubbleVoice).
        BubbleService.events = { m -> runOnUiThread { bubbleChannel?.invokeMethod(m, null) } }
        bubbleChannel = MethodChannel(messenger, "raphael/bubble").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "canDraw" -> result.success(BubbleService.canDraw(this@MainActivity))
                    "requestPermission" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            startActivity(
                                Intent(
                                    Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                                    Uri.parse("package:$packageName")
                                )
                            )
                        }
                        result.success(null)
                    }
                    "isRunning" -> result.success(BubbleService.running)
                    // Hold-to-talk progress for the orb and its caption.
                    "bubbleState" -> {
                        BubbleService.instance?.onState(
                            call.argument<String>("phase") ?: "",
                            call.argument<String>("text") ?: "",
                            call.argument<Number>("linger")?.toLong() ?: 0L,
                        )
                        result.success(null)
                    }
                    // "hide" is sent while RAPHAEL is on screen and also starts
                    // the service; "show" is sent when it goes to the background,
                    // to the already running service (Android 12+ does not allow
                    // starting a new foreground service from the background).
                    "show", "hide" -> {
                        if (!BubbleService.canDraw(this@MainActivity)) {
                            result.success(false)
                        } else {
                            val action = if (call.method == "hide") BubbleService.ACTION_HIDE
                            else BubbleService.ACTION_SHOW
                            val i = Intent(this@MainActivity, BubbleService::class.java).setAction(action)
                                .putExtra(BubbleService.EXTRA_WANDER, call.argument<Boolean>("wander") ?: false)
                            call.argument<String>("dir")?.let { dir ->
                                i.putExtra(BubbleService.EXTRA_FRAMES, dir)
                                    .putExtra(BubbleService.EXTRA_IDLE, call.argument<Int>("idle") ?: 0)
                                    .putExtra(BubbleService.EXTRA_LISTEN, call.argument<Int>("listening") ?: 0)
                                    .putExtra(BubbleService.EXTRA_FPS, call.argument<Int>("fps") ?: 15)
                                    .putExtra(BubbleService.EXTRA_THINK, call.argument<Int>("thinking") ?: 0)
                                    .putExtra(BubbleService.EXTRA_SPEAK, call.argument<Int>("speaking") ?: 0)
                            }
                            try {
                                if (BubbleService.running || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                                    startService(i)
                                } else {
                                    startForegroundService(i)
                                }
                                result.success(true)
                            } catch (e: Exception) {
                                result.error("bubble", e.message, null)
                            }
                        }
                    }
                    "stop" -> {
                        stopService(Intent(this@MainActivity, BubbleService::class.java))
                        result.success(null)
                    }
                    "takePendingOpenVoice" -> {
                        result.success(pendingOpenVoice)
                        pendingOpenVoice = false
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    /** Deletes RAPHAEL's own reminder sound named [name] (no permission needed). */
    private fun removeSound(name: String) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        try {
            contentResolver.delete(
                android.provider.MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                "${android.provider.MediaStore.Audio.Media.DISPLAY_NAME} = ?",
                arrayOf("$name.wav"),
            )
        } catch (_: Exception) {
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        bubbleChannel?.setMethodCallHandler(null)
        bubbleChannel = null
        BubbleService.events = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
