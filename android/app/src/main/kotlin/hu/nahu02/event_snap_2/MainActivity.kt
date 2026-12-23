package hu.nahu02.event_snap_2

import android.content.ComponentName
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ResolveInfo
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.TimeZone

class MainActivity : FlutterActivity() {
    private companion object {
        const val CALENDAR_CHANNEL = "hu.nahu02.event_snap_2/calendar"
        const val FILE_PROVIDER_AUTHORITY = "hu.nahu02.event_snap_2.fileprovider"
        const val CALENDAR_MIME_TYPE = "text/calendar"
    }

    // Created lazily: configureFlutterEngine runs inside super.onCreate.
    private val sharedContent by lazy {
        SharedContentHandler(SharedImageProcessor(applicationContext), SnapContract.directory(applicationContext))
    }
    private val snapChannel by lazy { SnapChannelHandler(applicationContext, ::returnToPreviousApp) }

    /** Where the user was when the last content arrived; see [returnToPreviousApp]. */
    private enum class SnapOrigin {
        /** No snap, or EventSnap itself was on screen. */
        NONE,

        /** The snap started EventSnap. */
        STARTED_APP,

        /** EventSnap was open in the background. */
        FROM_BACKGROUND,
    }

    private var snapOrigin = SnapOrigin.NONE

    /** True from `onRestart` to `onResume`: the activity was not visible before. */
    private var comingFromBackground = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Share sheet / "Open with" content → Flutter (see SharedContentHandler).
        sharedContent.attach(flutterEngine.dartExecutor.binaryMessenger)
        // Screen snap helpers (status, accessibility settings, crop).
        snapChannel.attach(flutterEngine.dartExecutor.binaryMessenger)

        // Set up method channel for calendar integration
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CALENDAR_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "shareCalendarFile" -> {
                    val filePath = call.argument<String>("filePath")
                    if (filePath != null) {
                        try {
                            val success = shareCalendarFile(filePath)
                            result.success(success)
                        } catch (e: Exception) {
                            result.error("CALENDAR_SHARE_ERROR", e.message, null)
                        }
                    } else {
                        result.error("INVALID_ARGUMENT", "File path is required", null)
                    }
                }
                "hasCalendarApps" -> {
                    try {
                        val hasApps = hasCalendarApps()
                        result.success(hasApps)
                    } catch (e: Exception) {
                        result.error("CALENDAR_CHECK_ERROR", e.message, null)
                    }
                }
                "getTimeZoneId" -> result.success(TimeZone.getDefault().id)
                else -> {
                    result.notImplemented()
                }
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        sharedContent.detach()
        snapChannel.detach()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        sharedContent.deleteStaleFilesAsync()
        // A recreated activity (e.g. after process death) must not deliver its
        // launch intent again: it was handled by the previous instance.
        if (savedInstanceState == null) {
            if (isSnapResult(intent)) snapOrigin = SnapOrigin.STARTED_APP
            sharedContent.handleInitialIntent(intent)
        }
    }

    override fun onRestart() {
        super.onRestart()
        comingFromBackground = true
    }

    override fun onResume() {
        super.onResume()
        comingFromBackground = false
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        // A stopped activity is restarted before it gets the new intent.
        snapOrigin =
            if (isSnapResult(intent) && comingFromBackground) SnapOrigin.FROM_BACKGROUND else SnapOrigin.NONE
        sharedContent.handleNewIntent(intent)
    }

    private fun isSnapResult(intent: Intent?): Boolean =
        intent?.action == SnapContract.ACTION_SNAP_RESULT &&
            (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) == 0

    /**
     * The user cancelled a snap: show the app the shortcut was used in again.
     * EventSnap is closed if the snap started it and otherwise just goes to
     * the background, keeping whatever was open in it.
     */
    private fun returnToPreviousApp(): Boolean {
        val origin = snapOrigin
        snapOrigin = SnapOrigin.NONE
        return when (origin) {
            SnapOrigin.NONE -> false
            SnapOrigin.STARTED_APP -> {
                finishAndRemoveTask()
                true
            }
            SnapOrigin.FROM_BACKGROUND -> moveTaskToBack(true)
        }
    }

    override fun onDestroy() {
        sharedContent.release()
        snapChannel.release()
        super.onDestroy()
    }

    /**
     * Share a calendar file (.ics) with calendar applications
     * Uses FileProvider for secure file sharing on Android 7+
     */
    private fun shareCalendarFile(filePath: String): Boolean {
        try {
            val file = File(filePath)
            if (!file.exists()) {
                throw Exception("Calendar file does not exist: $filePath")
            }

            // Create file provider URI for secure sharing
            val fileUri: Uri = FileProvider.getUriForFile(this, FILE_PROVIDER_AUTHORITY, file)

            // Create intent for viewing calendar files
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(fileUri, CALENDAR_MIME_TYPE)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }

            // Check if there are apps (other than this one, which also opens .ics
            // files) that can handle calendar files
            if (hasOtherHandler(intent)) {
                grantReadAccess(intent, fileUri)
                startActivity(chooser(intent))
                return true
            } else {
                // Fallback: try with generic file sharing
                val shareIntent = Intent(Intent.ACTION_SEND).apply {
                    type = CALENDAR_MIME_TYPE
                    putExtra(Intent.EXTRA_STREAM, fileUri)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }

                if (hasOtherHandler(shareIntent)) {
                    grantReadAccess(shareIntent, fileUri)
                    startActivity(chooser(shareIntent))
                    return true
                }

                return false
            }
        } catch (e: Exception) {
            throw Exception("Failed to share calendar file: ${e.message}")
        }
    }

    /**
     * Check if there are calendar applications installed
     */
    private fun hasCalendarApps(): Boolean {
        return try {
            // Test intent for calendar files (with a content URI: many calendar
            // apps only match intents that carry one)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(Uri.parse("content://$FILE_PROVIDER_AUTHORITY/cache/event.ics"), CALENDAR_MIME_TYPE)
            }
            hasOtherHandler(intent)
        } catch (e: Exception) {
            false
        }
    }

    /** "Add to Calendar" chooser without this app (it handles .ics files too). */
    private fun chooser(target: Intent): Intent =
        Intent.createChooser(target, "Add to Calendar").apply {
            putExtra(Intent.EXTRA_EXCLUDE_COMPONENTS, arrayOf(ComponentName(this@MainActivity, MainActivity::class.java)))
        }

    /**
     * The grant that travels with the intent ends when the receiving screen
     * closes. Calendar apps may read the file later than that (e.g. in the
     * background, after asking which calendar to use), so every app that can
     * be chosen gets access of its own.
     */
    private fun grantReadAccess(intent: Intent, uri: Uri) {
        for (target in queryActivities(intent)) {
            val name = target.activityInfo?.packageName ?: continue
            if (name != packageName) grantUriPermission(name, uri, Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
    }

    /** Needs the matching `<queries>` entries in the manifest (Android 11+ package visibility). */
    private fun hasOtherHandler(intent: Intent): Boolean =
        queryActivities(intent).any { it.activityInfo?.packageName != packageName }

    private fun queryActivities(intent: Intent): List<ResolveInfo> =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.queryIntentActivities(
                intent,
                PackageManager.ResolveInfoFlags.of(PackageManager.MATCH_DEFAULT_ONLY.toLong()),
            )
        } else {
            @Suppress("DEPRECATION")
            packageManager.queryIntentActivities(intent, PackageManager.MATCH_DEFAULT_ONLY)
        }
}
