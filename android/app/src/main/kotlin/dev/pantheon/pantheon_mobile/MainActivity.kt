package dev.pantheon.pantheon_mobile

import android.content.ComponentName
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.Manifest
import android.content.pm.PackageManager as Pm
import android.location.LocationManager
import android.provider.CalendarContract
import android.provider.ContactsContract
import android.provider.OpenableColumns
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.TimeZone

/// Host activity. FragmentActivity because local_auth's biometric
/// prompt needs a fragment manager.
///
/// Native channel `dev.pantheon/native`:
/// - share target: ACTION_SEND / SEND_MULTIPLE intents are read here,
///   streams copied into cache (the granting app's URI permission does
///   not survive), and handed to Dart as {text, files:[{path,name,mime}]}
///   via getInitialShare (cold start) or onShare (warm).
/// - share out: shareText / shareFile open the system chooser.
/// - alternate icons: setAppIcon flips the launcher activity-aliases.
class MainActivity : FlutterFragmentActivity() {
    private var channel: MethodChannel? = null
    private var pendingShare: Map<String, Any?>? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "dev.pantheon/native")
        channel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialShare" -> {
                    val share = pendingShare ?: readShareIntent(intent)
                    pendingShare = null
                    result.success(share)
                }
                "shareText" -> {
                    val text = call.argument<String>("text") ?: ""
                    val subject = call.argument<String>("subject")
                    val send = Intent(Intent.ACTION_SEND).apply {
                        type = "text/plain"
                        putExtra(Intent.EXTRA_TEXT, text)
                        if (!subject.isNullOrEmpty()) putExtra(Intent.EXTRA_SUBJECT, subject)
                    }
                    startActivity(Intent.createChooser(send, subject ?: "Share"))
                    result.success(true)
                }
                "shareFile" -> {
                    val path = call.argument<String>("path")
                    val mime = call.argument<String>("mime") ?: "*/*"
                    val subject = call.argument<String>("subject")
                    if (path.isNullOrEmpty() || !File(path).exists()) {
                        result.success(false)
                    } else {
                        val uri = FileProvider.getUriForFile(
                            this, "$packageName.fileprovider", File(path)
                        )
                        val send = Intent(Intent.ACTION_SEND).apply {
                            type = mime
                            putExtra(Intent.EXTRA_STREAM, uri)
                            if (!subject.isNullOrEmpty()) putExtra(Intent.EXTRA_SUBJECT, subject)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        startActivity(Intent.createChooser(send, subject ?: "Share"))
                        result.success(true)
                    }
                }
                "setAppIcon" -> {
                    val name = call.argument<String>("name") ?: "default"
                    result.success(setAppIcon(name))
                }
                "getAppIcon" -> result.success(currentAppIcon())
                "readDeviceData" -> result.success(
                    readDeviceData(call.argument<String>("category") ?: "")
                )
                "writeDeviceData" -> result.success(
                    writeDeviceData(
                        call.argument<String>("category") ?: "",
                        call.argument<String>("action") ?: "",
                        call.argument<Map<String, Any?>>("params") ?: emptyMap(),
                    )
                )
                else -> result.notImplemented()
            }
        }
        // Cold-start share: stash until Dart asks (engine may not be
        // listening for onShare yet).
        pendingShare = readShareIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val share = readShareIntent(intent) ?: return
        val ch = channel
        if (ch != null) {
            ch.invokeMethod("onShare", share)
        } else {
            pendingShare = share
        }
    }

    /// Read an ACTION_SEND(_MULTIPLE) intent into the Dart shape, or
    /// null when the intent is not a share. Stream URIs are copied to
    /// cacheDir/shared so Dart can read plain files.
    private fun readShareIntent(intent: Intent?): Map<String, Any?>? {
        if (intent == null) return null
        val action = intent.action ?: return null
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return null
        val text = intent.getStringExtra(Intent.EXTRA_TEXT)
            ?: intent.getStringExtra(Intent.EXTRA_SUBJECT)
        val uris = mutableListOf<Uri>()
        if (action == Intent.ACTION_SEND) {
            @Suppress("DEPRECATION")
            (intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))?.let { uris.add(it) }
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)?.let { uris.addAll(it) }
        }
        val files = uris.mapNotNull { copyShared(it) }
        if (text.isNullOrEmpty() && files.isEmpty()) return null
        return mapOf("text" to text, "files" to files)
    }

    private fun copyShared(uri: Uri): Map<String, Any?>? {
        return try {
            var name = "shared-file"
            contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (idx >= 0 && cursor.moveToFirst()) {
                    cursor.getString(idx)?.let { if (it.isNotEmpty()) name = it }
                }
            }
            val mime = contentResolver.getType(uri) ?: "application/octet-stream"
            val dir = File(cacheDir, "shared").apply { mkdirs() }
            val safe = name.replace(Regex("[^\\w\\-. ]"), "_")
            val out = File(dir, "${System.currentTimeMillis()}_$safe")
            contentResolver.openInputStream(uri)?.use { input ->
                out.outputStream().use { input.copyTo(it) }
            } ?: return null
            mapOf("path" to out.absolutePath, "name" to name, "mime" to mime)
        } catch (e: Exception) {
            null
        }
    }

    /// Device-data readers for the consented sharing categories.
    /// Dart gates on server consent and asks the OS permission first;
    /// the permission is re-checked here so a stale grant cannot read.
    /// Health has no reader (no Health Connect SDK in this build) and
    /// answers unsupported by returning null.
    private fun readDeviceData(category: String): Map<String, Any?>? {
        fun granted(permission: String) =
            checkSelfPermission(permission) == Pm.PERMISSION_GRANTED
        return try {
            when (category) {
                "calendar" -> {
                    if (!granted(Manifest.permission.READ_CALENDAR)) {
                        return mapOf("error" to "permission_denied")
                    }
                    val now = System.currentTimeMillis()
                    val uri = CalendarContract.Instances.CONTENT_URI.buildUpon()
                        .appendPath(now.toString())
                        .appendPath((now + 30L * 86_400_000).toString())
                        .build()
                    val items = mutableListOf<Map<String, Any?>>()
                    contentResolver.query(
                        uri,
                        arrayOf(
                            CalendarContract.Instances.TITLE,
                            CalendarContract.Instances.BEGIN,
                            CalendarContract.Instances.END,
                            CalendarContract.Instances.EVENT_LOCATION,
                            CalendarContract.Instances.ALL_DAY,
                        ),
                        null, null, CalendarContract.Instances.BEGIN + " ASC",
                    )?.use { c ->
                        while (c.moveToNext() && items.size < 200) {
                            items.add(
                                mapOf(
                                    "title" to (c.getString(0) ?: ""),
                                    "begin_ms" to c.getLong(1),
                                    "end_ms" to c.getLong(2),
                                    "location" to (c.getString(3) ?: ""),
                                    "all_day" to (c.getInt(4) != 0),
                                )
                            )
                        }
                    }
                    mapOf("items" to items)
                }
                "contacts" -> {
                    if (!granted(Manifest.permission.READ_CONTACTS)) {
                        return mapOf("error" to "permission_denied")
                    }
                    val items = mutableListOf<Map<String, Any?>>()
                    contentResolver.query(
                        ContactsContract.CommonDataKinds.Phone.CONTENT_URI,
                        arrayOf(
                            ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME,
                            ContactsContract.CommonDataKinds.Phone.NUMBER,
                        ),
                        null, null,
                        ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME + " ASC",
                    )?.use { c ->
                        while (c.moveToNext() && items.size < 500) {
                            items.add(
                                mapOf(
                                    "name" to (c.getString(0) ?: ""),
                                    "phone" to (c.getString(1) ?: ""),
                                )
                            )
                        }
                    }
                    mapOf("items" to items)
                }
                "location" -> {
                    if (!granted(Manifest.permission.ACCESS_COARSE_LOCATION) &&
                        !granted(Manifest.permission.ACCESS_FINE_LOCATION)
                    ) {
                        return mapOf("error" to "permission_denied")
                    }
                    val manager = getSystemService(LocationManager::class.java)
                    val fix = listOf(
                        LocationManager.GPS_PROVIDER,
                        LocationManager.NETWORK_PROVIDER,
                        LocationManager.PASSIVE_PROVIDER,
                    ).mapNotNull { provider ->
                        try {
                            manager?.getLastKnownLocation(provider)
                        } catch (e: SecurityException) {
                            null
                        }
                    }.maxByOrNull { it.time }
                    if (fix == null) {
                        mapOf("error" to "no_fix")
                    } else {
                        mapOf(
                            "latitude" to fix.latitude,
                            "longitude" to fix.longitude,
                            "accuracy_m" to fix.accuracy.toDouble(),
                            "fix_ms" to fix.time,
                        )
                    }
                }
                else -> null
            }
        } catch (e: Exception) {
            mapOf("error" to "read_failed")
        }
    }

    /// Write one queued device-data command: calendar add_event only.
    /// Dart asks the OS permission first; the grant is re-checked here
    /// and reported, never requested, because this runs off the UI
    /// path. Answers {ok: true} or {ok: false, error: ...}, so no
    /// normal failure throws across the channel.
    private fun writeDeviceData(
        category: String, action: String, params: Map<String, Any?>
    ): Map<String, Any?> {
        if (category != "calendar" || action != "add_event") {
            return mapOf("ok" to false, "error" to "unsupported")
        }
        if (checkSelfPermission(Manifest.permission.WRITE_CALENDAR) !=
            Pm.PERMISSION_GRANTED
        ) {
            return mapOf("ok" to false, "error" to "permission_denied")
        }
        return try {
            val calendarId = writableCalendarId()
                ?: return mapOf("ok" to false, "error" to "no writable calendar")
            val allDay = params["all_day"] == true
            val values = ContentValues().apply {
                put(CalendarContract.Events.TITLE, params["title"] as? String ?: "")
                put(
                    CalendarContract.Events.DTSTART,
                    (params["begin_ms"] as? Number)?.toLong() ?: 0L
                )
                put(
                    CalendarContract.Events.DTEND,
                    (params["end_ms"] as? Number)?.toLong() ?: 0L
                )
                put(
                    CalendarContract.Events.EVENT_LOCATION,
                    params["location"] as? String ?: ""
                )
                put(CalendarContract.Events.ALL_DAY, if (allDay) 1 else 0)
                // The provider rejects all-day events outside UTC.
                put(
                    CalendarContract.Events.EVENT_TIMEZONE,
                    if (allDay) "UTC" else TimeZone.getDefault().id
                )
                put(CalendarContract.Events.CALENDAR_ID, calendarId)
            }
            val uri = contentResolver.insert(CalendarContract.Events.CONTENT_URI, values)
            if (uri == null) {
                mapOf("ok" to false, "error" to "insert failed")
            } else {
                mapOf("ok" to true)
            }
        } catch (e: Exception) {
            mapOf("ok" to false, "error" to (e.message ?: "write failed"))
        }
    }

    /// First calendar this app may write to. Querying Calendars needs
    /// READ_CALENDAR as well, which the same permission grant covers.
    private fun writableCalendarId(): Long? {
        contentResolver.query(
            CalendarContract.Calendars.CONTENT_URI,
            arrayOf(CalendarContract.Calendars._ID),
            "${CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL} >= ?",
            arrayOf(CalendarContract.Calendars.CAL_ACCESS_OWNER.toString()),
            null,
        )?.use { c ->
            if (c.moveToFirst()) return c.getLong(0)
        }
        return null
    }

    private val iconAliases = mapOf(
        "default" to ".MainActivityDefault",
        "black" to ".MainActivityBlack",
        "white" to ".MainActivityWhite",
    )

    private fun currentAppIcon(): String {
        for ((name, alias) in iconAliases) {
            val state = packageManager.getComponentEnabledSetting(
                ComponentName(this, packageName + alias)
            )
            if (state == PackageManager.COMPONENT_ENABLED_STATE_ENABLED) return name
        }
        return "default"
    }

    /// Enable exactly one launcher alias. DONT_KILL_APP: the running
    /// process (and this activity) survives the switch; the launcher
    /// picks the new icon up on its own refresh.
    private fun setAppIcon(name: String): Boolean {
        if (!iconAliases.containsKey(name)) return false
        for ((key, alias) in iconAliases) {
            packageManager.setComponentEnabledSetting(
                ComponentName(this, packageName + alias),
                if (key == name) PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                else PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                PackageManager.DONT_KILL_APP,
            )
        }
        return true
    }
}
