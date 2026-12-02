package com.coreinfinite.quran

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.hardware.GeomagneticField
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.Surface
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

class MainActivity : AudioServiceActivity() {
    private var widgetChannel: MethodChannel? = null

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.hasExtra(WIDGET_PATH)) {
            setIntent(intent)
            widgetChannel?.invokeMethod("linkAvailable", null)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "quran/qibla_heading")
            .setStreamHandler(QiblaHeadingStreamHandler(this))
        val appContext = applicationContext
        widgetChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "quran/home_screen_widgets")
        widgetChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "publish" -> {
                    QuranWidgets.publish(appContext, call.arguments as? String)
                    result.success(null)
                }
                "clear" -> {
                    QuranWidgets.publish(appContext, null)
                    result.success(null)
                }
                "canPin" -> result.success(QuranWidgets.canPin(this))
                "pin" -> result.success(QuranWidgets.pin(this, call.argument("kind"), call.argument("size")))
                "takeLink" -> {
                    val path = intent.getStringExtra(WIDGET_PATH)
                    intent.removeExtra(WIDGET_PATH)
                    result.success(path)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "quran/offline_search_assets")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "prepare" -> OfflineSearchAssets.prepare(appContext, result)
                    "smartSearchDirectory" ->
                        result.success(File(appContext.noBackupFilesDir, "smart_search").path)
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "quran/external_maps")
            .setMethodCallHandler { call, result ->
                if (call.method == "openGoogleMapsMosques") {
                    val latitude = call.argument<Number>("latitude")?.toDouble()
                    val longitude = call.argument<Number>("longitude")?.toDouble()
                    if (latitude == null || longitude == null ||
                        !latitude.isFinite() || !longitude.isFinite() ||
                        latitude !in -90.0..90.0 || longitude !in -180.0..180.0
                    ) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    val intent = Intent(
                        Intent.ACTION_VIEW,
                        Uri.parse("geo:$latitude,$longitude?z=14&q=${Uri.encode("mosques")}"),
                    ).setPackage("com.google.android.apps.maps")
                    val opened = try {
                        if (intent.resolveActivity(packageManager) != null) {
                            startActivity(intent)
                            true
                        } else {
                            false
                        }
                    } catch (_: ActivityNotFoundException) {
                        false
                    } catch (_: SecurityException) {
                        false
                    }
                    result.success(opened)
                } else {
                    result.notImplemented()
                }
            }
    }
}

private object OfflineSearchAssets {
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val filenames = listOf(
        "manifest.json",
        "search.sqlite",
    )

    fun prepare(context: Context, result: MethodChannel.Result) {
        executor.execute {
            try {
                @Suppress("DEPRECATION")
                val updatedAt = context.packageManager
                    .getPackageInfo(context.packageName, 0).lastUpdateTime
                val directory = File(context.cacheDir, "offline_search_bundle/$updatedAt-keyword-v3")
                check(directory.isDirectory || directory.mkdirs())
                val loader = FlutterInjector.instance().flutterLoader()
                val paths = filenames.associateWith { filename ->
                    val destination = File(directory, filename)
                    if (!destination.isFile) {
                        val partial = File.createTempFile("$filename.", ".partial", directory)
                        try {
                            val assetKey = loader.getLookupKeyForAsset("assets/keyword_search/$filename")
                            context.assets.open(assetKey).use { input ->
                                FileOutputStream(partial).use { output ->
                                    input.copyTo(output, 64 * 1024)
                                    output.fd.sync()
                                }
                            }
                            check(partial.renameTo(destination))
                        } finally {
                            partial.delete()
                        }
                    }
                    destination.absolutePath
                }
                directory.parentFile?.listFiles()?.forEach { previous ->
                    if (previous.isDirectory && previous.name != directory.name &&
                        previous.name.matches(Regex("[0-9]+(?:-keyword-v[0-9]+)?"))) {
                        previous.deleteRecursively()
                    }
                }
                mainHandler.post { result.success(paths) }
            } catch (_: Exception) {
                mainHandler.post {
                    result.error(
                        "offline_search_assets_unavailable",
                        "Offline search assets could not be prepared.",
                        null,
                    )
                }
            }
        }
    }
}

private class QiblaHeadingStreamHandler(
    private val activity: MainActivity,
) : EventChannel.StreamHandler, SensorEventListener {
    private val sensorManager =
        activity.getSystemService(Context.SENSOR_SERVICE) as SensorManager
    private val rotationMatrix = FloatArray(9)
    private val remappedMatrix = FloatArray(9)
    private val orientation = FloatArray(3)
    private var eventSink: EventChannel.EventSink? = null
    private var latitude = 0.0
    private var longitude = 0.0
    private var altitude = 0.0
    private var declination = 0.0
    private var sensorAccuracy = SensorManager.SENSOR_STATUS_UNRELIABLE
    private var sensorSource = "android_rotation_vector"

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        sensorManager.unregisterListener(this)
        eventSink = events
        val args = arguments as? Map<*, *>
        latitude = (args?.get("latitude") as? Number)?.toDouble() ?: 0.0
        longitude = (args?.get("longitude") as? Number)?.toDouble() ?: 0.0
        altitude = (args?.get("altitude") as? Number)?.toDouble() ?: 0.0
        declination = GeomagneticField(
            latitude.toFloat(),
            longitude.toFloat(),
            altitude.toFloat(),
            System.currentTimeMillis(),
        ).declination.toDouble()
        sensorAccuracy = SensorManager.SENSOR_STATUS_UNRELIABLE

        val sensor = sensorManager.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR)
            ?: sensorManager.getDefaultSensor(Sensor.TYPE_GEOMAGNETIC_ROTATION_VECTOR)

        if (sensor == null) {
            events.error("no_sensor", "Compass heading sensor unavailable.", null)
            return
        }

        sensorSource = if (sensor.type == Sensor.TYPE_ROTATION_VECTOR) {
            "android_rotation_vector"
        } else {
            "android_geomagnetic_rotation_vector"
        }
        if (!sensorManager.registerListener(this, sensor, 50_000)) {
            events.error("heading_error", "Compass heading could not be started.", null)
        }
    }

    override fun onCancel(arguments: Any?) {
        sensorManager.unregisterListener(this)
        eventSink = null
    }

    override fun onSensorChanged(event: SensorEvent) {
        if (
            event.sensor.type != Sensor.TYPE_ROTATION_VECTOR &&
            event.sensor.type != Sensor.TYPE_GEOMAGNETIC_ROTATION_VECTOR
        ) {
            return
        }

        SensorManager.getRotationMatrixFromVector(rotationMatrix, event.values)
        val matrix = remapForDisplay()
        SensorManager.getOrientation(matrix, orientation)

        val magneticHeading = normalizeDegrees(Math.toDegrees(orientation[0].toDouble()))
        val trueHeading = normalizeDegrees(magneticHeading + declination)
        sensorAccuracy = event.accuracy
        val accuracyDegrees = event.values.getOrNull(4)
            ?.takeIf { it.isFinite() && it >= 0 }
            ?.let { Math.toDegrees(it.toDouble()) }

        eventSink?.success(
            mapOf(
                "heading" to trueHeading,
                "magneticHeading" to magneticHeading,
                "declination" to declination,
                "accuracy" to sensorAccuracy,
                "accuracyDegrees" to accuracyDegrees,
                "source" to sensorSource,
            ),
        )
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {
        sensorAccuracy = accuracy
    }

    private fun remapForDisplay(): FloatArray {
        val rotation = displayRotation()
        val success = when (rotation) {
            Surface.ROTATION_90 -> SensorManager.remapCoordinateSystem(
                rotationMatrix,
                SensorManager.AXIS_Y,
                SensorManager.AXIS_MINUS_X,
                remappedMatrix,
            )
            Surface.ROTATION_180 -> SensorManager.remapCoordinateSystem(
                rotationMatrix,
                SensorManager.AXIS_MINUS_X,
                SensorManager.AXIS_MINUS_Y,
                remappedMatrix,
            )
            Surface.ROTATION_270 -> SensorManager.remapCoordinateSystem(
                rotationMatrix,
                SensorManager.AXIS_MINUS_Y,
                SensorManager.AXIS_X,
                remappedMatrix,
            )
            else -> SensorManager.remapCoordinateSystem(
                rotationMatrix,
                SensorManager.AXIS_X,
                SensorManager.AXIS_Y,
                remappedMatrix,
            )
        }
        return if (success) remappedMatrix else rotationMatrix
    }

    private fun displayRotation(): Int {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            activity.display?.rotation ?: Surface.ROTATION_0
        } else {
            @Suppress("DEPRECATION")
            activity.windowManager.defaultDisplay.rotation
        }
    }

    private fun normalizeDegrees(degrees: Double): Double {
        val normalized = degrees % 360.0
        return if (normalized < 0) normalized + 360.0 else normalized
    }
}
