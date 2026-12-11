package com.novaplayer.nova_player

import android.Manifest
import android.content.ClipData
import android.content.ContentUris
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.storage.StorageManager
import android.provider.MediaStore
import android.util.Size
import androidx.core.content.FileProvider
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingDeque
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

class MainActivity : AudioServiceActivity() {
    private var pendingResult: MethodChannel.Result? = null
    private var pendingFolderResult: MethodChannel.Result? = null
    private val lrcFolder by lazy { LrcFolder(this) }
    private val backupFolder by lazy { BackupFolder(this) }
    private val bitPerfect by lazy { BitPerfect(this) }
    @delegate:androidx.annotation.RequiresApi(Build.VERSION_CODES.P)
    private val advancedEq by lazy { AdvancedEq() }
    private var pendingBackupFolderResult: MethodChannel.Result? = null
    private val musicFolders by lazy { MusicFolders(this) }
    private var pendingMusicFolderResult: MethodChannel.Result? = null
    // Backup and playlist files: the result and, when saving, the text to write.
    private var pendingFile: Pair<MethodChannel.Result, String?>? = null
    /** Reports progress of long work back to Dart. */
    private var musicChannel: MethodChannel? = null
    private var pendingImage: MethodChannel.Result? = null
    private var pendingTrashResult: MethodChannel.Result? = null
    // Songs waiting for the user's OK to change their files.
    private var pendingTagWrite: Triple<List<TagWrite>, Int, MethodChannel.Result>? = null
    private var pendingCaptureResult: MethodChannel.Result? = null

    // Library scans read many files; keep them off the UI thread and in order.
    private val libraryExecutor = Executors.newSingleThreadExecutor()
    // Newest request first: after a fast scroll the tiles on screen asked last,
    // so they must not wait behind thousands of requests for tiles already gone.
    private val artworkExecutor = newestFirstExecutor(2)
    // Separate pool: building the .lrc folder index can take seconds and must
    // not hold up cover art.
    private val lyricsExecutor = newestFirstExecutor(1)
    // Playback waits on these reads, so they must not queue behind the others.
    private val songInfoExecutor = Executors.newSingleThreadExecutor()
    // One song at a time; Waveform splits each song across its own threads.
    private val waveformExecutor = newestFirstExecutor(1)
    // Two songs at a time; the scan keeps two requests in flight.
    private val scanExecutor = Executors.newFixedThreadPool(2)

    private fun newestFirstExecutor(threads: Int) = ThreadPoolExecutor(
        threads, threads, 0, TimeUnit.MILLISECONDS,
        object : LinkedBlockingDeque<Runnable>() {
            override fun offer(e: Runnable) = offerFirst(e)
        }
    )

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        io.flutter.plugin.common.EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.novaplayer/visualizer"
        ).setStreamHandler(AudioVisualizer())
        val scan = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.novaplayer/scan")
        ScanService.onStop = { runOnUiThread { scan.invokeMethod("stop", null) } }
        scan.setMethodCallHandler { call, result ->
            when (call.method) {
                "show" -> {
                    runCatching {
                        ScanService.show(
                            this,
                            call.argument<String>("title") ?: "Checking library quality",
                            call.argument<String>("text").orEmpty(),
                            call.argument<Int>("done") ?: 0,
                            call.argument<Int>("total") ?: 0,
                        )
                    }
                    result.success(null)
                }
                "hide" -> {
                    ScanService.hide(this)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.novaplayer/music_library"
        ).also { musicChannel = it }.setMethodCallHandler { call, result ->
            when (call.method) {
                "getSongs" -> loadSongs(call.argument<Boolean>("quick") ?: false, result)
                "getLyrics" -> loadLyrics(
                    call.argument<String>("uri"),
                    call.argument<String>("fileName"),
                    result
                )
                "getTags" -> {
                    val uri = call.argument<String>("uri")
                    val keys = call.argument<List<String>>("keys").orEmpty().toSet()
                    songInfoExecutor.execute {
                        val tags = try {
                            contentResolver.openInputStream(Uri.parse(uri))
                                ?.use { LyricsReader.readTags(it, keys) }
                        } catch (_: Exception) {
                            null
                        }
                        runOnUiThread { result.success(tags.orEmpty()) }
                    }
                }
                "requestAudioCapture" -> {
                    if (checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
                        PackageManager.PERMISSION_GRANTED
                    ) {
                        result.success(true)
                    } else {
                        pendingCaptureResult?.success(false)
                        pendingCaptureResult = result
                        requestPermissions(
                            arrayOf(Manifest.permission.RECORD_AUDIO),
                            CAPTURE_PERMISSION_REQUEST
                        )
                    }
                }
                "getMediaVolume" -> {
                    val audio = getSystemService(AUDIO_SERVICE) as android.media.AudioManager
                    val stream = android.media.AudioManager.STREAM_MUSIC
                    result.success(
                        audio.getStreamVolume(stream).toDouble() / audio.getStreamMaxVolume(stream)
                    )
                }
                "setMediaVolume" -> {
                    val audio = getSystemService(AUDIO_SERVICE) as android.media.AudioManager
                    val stream = android.media.AudioManager.STREAM_MUSIC
                    val volume = call.argument<Double>("volume")!!.coerceIn(0.0, 1.0)
                    audio.setStreamVolume(
                        stream,
                        Math.round(volume * audio.getStreamMaxVolume(stream)).toInt(),
                        0
                    )
                    result.success(null)
                }
                "getWaveform" -> {
                    val uri = Uri.parse(call.argument<String>("uri"))
                    val key = call.argument<String>("key")!!
                    val bins = call.argument<Int>("bins")!!
                    waveformExecutor.execute {
                        val bars = Waveform.bars(this, uri, key, bins)
                        runOnUiThread { result.success(bars) }
                    }
                }
                "getQuickSpectrum" -> {
                    val uri = Uri.parse(call.argument<String>("uri"))
                    // Its own thread: a scan must not hold up the waveforms on screen.
                    scanExecutor.execute {
                        val spectrum = runCatching { Spectrum.sampled(this, uri) }.getOrNull()
                        runOnUiThread { result.success(spectrum) }
                    }
                }
                "getSpectrum" -> {
                    val uri = Uri.parse(call.argument<String>("uri"))
                    val key = call.argument<String>("key")!!
                    val columns = call.argument<Int>("columns")!!
                    waveformExecutor.execute {
                        val spectrum = Spectrum.analyse(this, uri, key, columns)
                        runOnUiThread { result.success(spectrum) }
                    }
                }
                "getAudioInfo" -> {
                    val uri = Uri.parse(call.argument<String>("uri"))
                    songInfoExecutor.execute {
                        val info = audioInfo(uri)
                        runOnUiThread { result.success(info) }
                    }
                }
                "romanize" -> {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                        result.success(null)
                    } else {
                        val lines = call.argument<List<String>>("lines").orEmpty()
                        lyricsExecutor.execute {
                            val latin = Romanizer.romanize(lines)
                            runOnUiThread { result.success(latin) }
                        }
                    }
                }
                "shareImage" -> {
                    val folder = File(cacheDir, "shared").apply { mkdirs() }
                    val file = File(folder, "nova-lyrics.png")
                    file.writeBytes(call.argument<ByteArray>("bytes")!!)
                    val uri = FileProvider.getUriForFile(this, "$packageName.files", file)
                    val send = Intent(Intent.ACTION_SEND)
                        .setType("image/png")
                        .putExtra(Intent.EXTRA_STREAM, uri)
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    // The chooser previews the image through this, and needs the grant too.
                    send.clipData = ClipData.newRawUri(null, uri)
                    startActivity(Intent.createChooser(send, null))
                    result.success(null)
                }
                "getLyricsFolder" -> result.success(
                    lrcFolder.displayName()?.let { if (lrcFolder.writable()) it else "$it (read only)" }
                )
                "getStoredTranslation" -> {
                    val fileName = call.argument<String>("fileName")
                    lyricsExecutor.execute {
                        val text = runCatching { fileName?.let { lrcFolder.lyricsFor(it, ".en") } }.getOrNull()
                        runOnUiThread { result.success(text) }
                    }
                }
                "saveLyrics" -> {
                    val path = call.argument<String>("path")
                    val name = call.argument<String>("name") ?: ""
                    val text = call.argument<String>("text") ?: ""
                    lyricsExecutor.execute {
                        val saved = runCatching { lrcFolder.save(path, name, text.toByteArray()) }.getOrDefault(false)
                        runOnUiThread { result.success(saved) }
                    }
                }
                "getCovers" -> lyricsExecutor.execute {
                    val covers = lrcFolder.allCovers()
                    runOnUiThread { result.success(covers) }
                }
                "deleteCover" -> {
                    val name = call.argument<String>("name") ?: ""
                    lyricsExecutor.execute {
                        val deleted = runCatching { lrcFolder.delete(name) }.getOrDefault(false)
                        runOnUiThread { result.success(deleted) }
                    }
                }
                "saveCover" -> {
                    val path = call.argument<String>("path")
                    val name = call.argument<String>("name") ?: ""
                    val bytes = call.argument<ByteArray>("bytes") ?: ByteArray(0)
                    lyricsExecutor.execute {
                        val saved = runCatching { lrcFolder.save(path, name, bytes) }.getOrDefault(false)
                        runOnUiThread { result.success(saved) }
                    }
                }
                "getFilesDir" -> result.success(filesDir.absolutePath)
                "getCueSheets" -> lyricsExecutor.execute {
                    val sheets = runCatching { lrcFolder.cueSheets() }.getOrDefault(emptyList())
                    runOnUiThread { result.success(sheets) }
                }
                "getWallpaperColors" -> result.success(
                    // Material You palette, from Android 12.
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) mapOf(
                        "background" to getColor(android.R.color.system_neutral1_900),
                        "surface" to getColor(android.R.color.system_neutral1_800),
                        "foreground" to getColor(android.R.color.system_neutral1_50),
                        "primary" to getColor(android.R.color.system_accent1_300),
                        "secondary" to getColor(android.R.color.system_accent3_300),
                    ) else null
                )
                "getMusicFolders" -> result.success(musicFolders.list())
                "addMusicFolder" -> addMusicFolder(result)
                "removeMusicFolder" -> {
                    call.argument<String>("uri")?.let(musicFolders::remove)
                    result.success(null)
                }
                "rescanStorage" -> rescanStorage(result)
                "writeIntoFiles" -> writeIntoFiles(
                    call.argument<List<Map<String, Any?>>>("songs") ?: emptyList(),
                    result
                )
                "trashSongs" -> trashSongs(
                    call.argument<List<String>>("uris") ?: emptyList(),
                    call.argument<Boolean>("trash") ?: true,
                    result
                )
                "saveTextFile" -> pickFile(
                    Intent(Intent.ACTION_CREATE_DOCUMENT)
                        .addCategory(Intent.CATEGORY_OPENABLE)
                        .setType(call.argument<String>("mimeType") ?: "text/plain")
                        .putExtra(Intent.EXTRA_TITLE, call.argument<String>("name")),
                    call.argument<String>("text") ?: "",
                    result
                )
                "pickImage" -> pickImage(result)
                "hasAllFilesAccess" -> result.success(
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && Environment.isExternalStorageManager()
                )
                "openAllFilesAccess" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        startActivity(
                            Intent(
                                android.provider.Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                                Uri.parse("package:$packageName"),
                            )
                        )
                    }
                    result.success(null)
                }
                "getAppIcon" -> result.success(
                    appIcons.firstOrNull { iconEnabled(it) } ?: "Default"
                )
                "setAppIcon" -> {
                    val chosen = call.argument<String>("name")
                    if (chosen !in appIcons) {
                        result.error("bad_icon", "No icon called $chosen", null)
                    } else {
                        // Enable the new one first, so there is always a launcher entry.
                        setIconEnabled(chosen!!, true)
                        appIcons.filter { it != chosen }.forEach { setIconEnabled(it, false) }
                        result.success(null)
                    }
                }
                "openTextFile" -> pickFile(
                    Intent(Intent.ACTION_OPEN_DOCUMENT)
                        .addCategory(Intent.CATEGORY_OPENABLE)
                        .setType("*/*"),
                    null,
                    result
                )
                "restartApp" -> {
                    // Restored settings are read at start-up, so start fresh.
                    packageManager.getLaunchIntentForPackage(packageName)?.let {
                        startActivity(
                            it.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
                        )
                    }
                    android.os.Process.killProcess(android.os.Process.myPid())
                }
                "updateWidget" -> {
                    NovaWidgets.update(
                        applicationContext,
                        call.argument<String>("id") ?: "",
                        call.argument<String>("title") ?: "",
                        call.argument<String>("artist") ?: "",
                        call.argument<String>("uri") ?: "",
                        call.argument<String>("fileName"),
                        call.argument<Boolean>("playing") ?: false
                    )
                    result.success(null)
                }
                "pickLyricsFolder" -> pickLyricsFolder(result)
                "getBackupFolder" -> result.success(backupFolder.displayName())
                "bitPerfectSupported" -> result.success(bitPerfect.supported)
                "setAdvancedEq" -> if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
                    result.success(false)
                } else {
                    try {
                        advancedEq.apply(
                            call.argument<Boolean>("enabled") ?: false,
                            call.argument<Int>("session") ?: 0,
                            call.argument<List<Double>>("cutoffs").orEmpty(),
                            call.argument<List<Double>>("gains").orEmpty(),
                            call.argument<Double>("preamp") ?: 0.0,
                        )
                        result.success(true)
                    } catch (error: Exception) {
                        // Another app can hold the session's effects, or the session is gone.
                        advancedEq.release()
                        result.error("EQ", error.message, null)
                    }
                }
                "setBitPerfect" -> result.success(
                    bitPerfect.set(
                        call.argument<Boolean>("enabled") ?: false,
                        call.argument<Int>("sampleRate") ?: 0,
                        call.argument<Int>("bits") ?: 0,
                    )
                )
                "pickBackupFolder" -> {
                    if (pendingBackupFolderResult != null) {
                        result.error("REQUEST_IN_PROGRESS", "Folder picker already open", null)
                    } else {
                        pendingBackupFolderResult = result
                        @Suppress("DEPRECATION")
                        startActivityForResult(
                            Intent(Intent.ACTION_OPEN_DOCUMENT_TREE),
                            BACKUP_FOLDER_REQUEST,
                        )
                    }
                }
                "clearBackupFolder" -> {
                    backupFolder.clear()
                    result.success(null)
                }
                "writeAutoBackup" -> {
                    val name = call.argument<String>("name")!!
                    val text = call.argument<String>("text")!!
                    val keep = call.argument<Int>("keep")!!
                    libraryExecutor.execute {
                        val written = runCatching { backupFolder.write(name, text, keep) }
                            .getOrDefault(false)
                        runOnUiThread { result.success(written) }
                    }
                }
                "clearLyricsFolder" -> {
                    lrcFolder.clear()
                    result.success(null)
                }
                "getArtwork" -> loadArtwork(
                    call.argument<String>("uri"),
                    call.argument<String>("fileName"),
                    call.argument<Int>("size"),
                    result
                )
                else -> result.notImplemented()
            }
        }
    }

    private fun loadArtwork(uriText: String?, fileName: String?, size: Int?, result: MethodChannel.Result) {
        if (uriText.isNullOrBlank()) {
            result.error("INVALID_URI", "A song URI is required", null)
            return
        }
        artworkExecutor.execute {
            // A saved cover wins over the embedded one, which may be missing or wrong.
            lrcFolder.savedCover(fileName)?.let { cover ->
                val bytes = if (size == null) cover else thumbnail(cover, size)
                if (bytes != null) {
                    runOnUiThread { result.success(bytes) }
                    return@execute
                }
            }
            if (size != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                // MediaStore caches thumbnails on disk, far cheaper than re-reading the file.
                val thumbnail = try {
                    contentResolver.loadThumbnail(Uri.parse(uriText), Size(size, size), null)
                } catch (_: Exception) {
                    null
                }
                if (thumbnail != null) {
                    val bytes = ByteArrayOutputStream().use { out ->
                        thumbnail.compress(Bitmap.CompressFormat.JPEG, 85, out)
                        thumbnail.recycle()
                        out.toByteArray()
                    }
                    runOnUiThread { result.success(bytes) }
                    return@execute
                }
            }
            val retriever = MediaMetadataRetriever()
            val artwork = try {
                retriever.setDataSource(this, Uri.parse(uriText))
                retriever.embeddedPicture?.let { if (size == null) it else thumbnail(it, size) }
            } catch (_: Exception) {
                null
            } finally {
                retriever.release()
            }
            runOnUiThread { result.success(artwork) }
        }
    }

    private fun pickLyricsFolder(result: MethodChannel.Result) {
        if (pendingFolderResult != null) {
            result.error("REQUEST_IN_PROGRESS", "Folder picker already open", null)
            return
        }
        pendingFolderResult = result
        @Suppress("DEPRECATION") // FlutterActivity has no ActivityResult registry to hook into.
        startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE), LYRICS_FOLDER_REQUEST)
    }

    private fun addMusicFolder(result: MethodChannel.Result) {
        if (pendingMusicFolderResult != null) {
            result.error("REQUEST_IN_PROGRESS", "Folder picker already open", null)
            return
        }
        pendingMusicFolderResult = result
        @Suppress("DEPRECATION")
        startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT_TREE), MUSIC_FOLDER_REQUEST)
    }

    /** Opens Android's picker for an image to use as a cover. */
    private fun pickImage(result: MethodChannel.Result) {
        if (pendingImage != null) {
            result.error("REQUEST_IN_PROGRESS", "Image picker already open", null)
            return
        }
        pendingImage = result
        @Suppress("DEPRECATION")
        startActivityForResult(
            Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("image/*"),
            IMAGE_REQUEST
        )
    }

    /**
     * [uri]'s image as a JPEG at most 1200 pixels across: a phone photo would
     * otherwise be saved at full size once for every song of the album.
     */
    private fun coverFromImage(uri: Uri): ByteArray {
        val limit = 1200
        val bitmap = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            // Also turns photos the right way up, from their EXIF data.
            ImageDecoder.decodeBitmap(ImageDecoder.createSource(contentResolver, uri)) { decoder, info, _ ->
                val scale = minOf(1.0, limit.toDouble() / maxOf(info.size.width, info.size.height))
                decoder.setTargetSize(
                    (info.size.width * scale).toInt().coerceAtLeast(1),
                    (info.size.height * scale).toInt().coerceAtLeast(1),
                )
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            }
        } else {
            val full = contentResolver.openInputStream(uri)!!.use { BitmapFactory.decodeStream(it) }
                ?: error("Not an image")
            val scale = minOf(1.0, limit.toDouble() / maxOf(full.width, full.height))
            if (scale < 1.0) {
                Bitmap.createScaledBitmap(full, (full.width * scale).toInt(), (full.height * scale).toInt(), true)
                    .also { full.recycle() }
            } else {
                full
            }
        }
        return ByteArrayOutputStream().use { out ->
            bitmap.compress(Bitmap.CompressFormat.JPEG, 90, out)
            bitmap.recycle()
            out.toByteArray()
        }
    }

    /** Opens Android's file picker; saves [text] to the picked file, or reads it when null. */
    private fun pickFile(intent: Intent, text: String?, result: MethodChannel.Result) {
        if (pendingFile != null) {
            result.error("REQUEST_IN_PROGRESS", "File picker already open", null)
            return
        }
        pendingFile = result to text
        @Suppress("DEPRECATION")
        startActivityForResult(intent, FILE_REQUEST)
    }

    /** Asks Android's media scanner to re-index every storage volume, then reports back. */
    private fun rescanStorage(result: MethodChannel.Result) {
        val roots = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            getSystemService(StorageManager::class.java).storageVolumes
                .mapNotNull { it.directory?.absolutePath }
        } else {
            @Suppress("DEPRECATION")
            listOf(Environment.getExternalStorageDirectory().absolutePath)
        }
        // Own thread, alongside the media scan: new .lrc and .cue files show after a rescan.
        val walk = Thread { lrcFolder.rebuild() }.apply { start() }
        libraryExecutor.execute {
            val done = CountDownLatch(roots.size)
            MediaScannerConnection.scanFile(this, roots.toTypedArray(), null) { _, _ -> done.countDown() }
            // shortcut: give up waiting after 3 minutes; the scan keeps going in the background.
            done.await(3, TimeUnit.MINUTES)
            walk.join(TimeUnit.MINUTES.toMillis(3))
            runOnUiThread { result.success(null) }
        }
    }

    // Android shows its own "Allow Nova Player to move to trash" (or restore)
    // dialog; the result is true once it is done.
    private fun trashSongs(uris: List<String>, trash: Boolean, result: MethodChannel.Result) {
        // shortcut: Android 10 and older have no trash; add deleting with write access if those phones matter.
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            result.error("UNSUPPORTED", "Deleting songs needs Android 11 or newer.", null)
            return
        }
        try {
            val request = MediaStore.createTrashRequest(contentResolver, uris.map(Uri::parse), trash)
            pendingTrashResult = result
            @Suppress("DEPRECATION")
            startIntentSenderForResult(request.intentSender, TRASH_REQUEST, null, 0, 0, 0)
        } catch (error: Exception) {
            // Songs found through an added folder are not in MediaStore.
            pendingTrashResult = null
            result.error("TRASH_FAILED", "Only songs in the phone's music library can be deleted.", null)
        }
    }

    /** One song's planned write: what goes in, read from its map from Dart. */
    private class TagWrite(song: Map<String, Any?>, cover: (String) -> ByteArray?) {
        val uri = song["uri"] as String?
        val fileName = song["fileName"] as String?
        val path = song["path"] as String?
        val lyrics = song["lyrics"] as String?
        val clearLyrics = song["clearLyrics"] == true
        @Suppress("UNCHECKED_CAST")
        val set = song["set"] as Map<String, String>? ?: emptyMap()
        @Suppress("UNCHECKED_CAST")
        val fill = song["fill"] as Map<String, String>? ?: emptyMap()
        val cover = fileName?.let(cover)
        val hasAnything = uri != null && fileName != null &&
            (!lyrics.isNullOrBlank() || cover != null || set.isNotEmpty() || fill.isNotEmpty() || clearLyrics)
    }

    /**
     * Finds the songs whose files would really change (reading tags in place
     * is quick, copying a big FLAC is not), asks Android once for those, then
     * writes them. Files that already hold it all are counted as unchanged.
     */
    private fun writeIntoFiles(songs: List<Map<String, Any?>>, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            result.error("UNSUPPORTED", "Writing into files needs Android 11 or newer.", null)
            return
        }
        libraryExecutor.execute {
            val planned = songs.map { TagWrite(it, lrcFolder::savedCover) }.filter { it.hasAnything }
            val todo = planned.filter {
                TagWriter.wouldChange(it.path, it.lyrics, it.clearLyrics, it.cover, it.set, it.fill)
            }
            val unchanged = planned.size - todo.size
            runOnUiThread {
                val media = todo.mapNotNull { it.uri }.map(Uri::parse)
                    .filter { it.authority == MediaStore.AUTHORITY }
                if (media.isEmpty() || Environment.isExternalStorageManager()) {
                    runTagWrites(todo, unchanged, result)
                    return@runOnUiThread
                }
                pendingTagWrite = Triple(todo, unchanged, result)
                @Suppress("DEPRECATION")
                startIntentSenderForResult(
                    MediaStore.createWriteRequest(contentResolver, media).intentSender,
                    WRITE_REQUEST, null, 0, 0, 0
                )
            }
        }
    }

    /**
     * Answers how many files were written, how many already had it all, and
     * the first error, if any; reports each file done as "writeProgress".
     */
    private fun runTagWrites(todo: List<TagWrite>, unchanged: Int, result: MethodChannel.Result) {
        libraryExecutor.execute {
            var written = 0
            var error: String? = null
            val paths = mutableListOf<String>()
            for ((index, song) in todo.withIndex()) {
                runOnUiThread {
                    musicChannel?.invokeMethod("writeProgress", mapOf("done" to index, "total" to todo.size))
                }
                try {
                    TagWriter.write(
                        this, Uri.parse(song.uri), song.fileName!!, song.lyrics, song.cover,
                        song.set, song.fill, song.clearLyrics,
                        path = song.path?.takeIf {
                            it.isNotEmpty() && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
                                Environment.isExternalStorageManager()
                        },
                    )
                    written++
                    song.path?.takeIf { it.isNotEmpty() }?.let(paths::add)
                } catch (e: Exception) {
                    if (error == null) error = "${song.fileName}: ${e.message ?: e.javaClass.simpleName}"
                }
            }
            // Lets other apps see the new tags.
            if (paths.isNotEmpty()) MediaScannerConnection.scanFile(this, paths.toTypedArray(), null, null)
            runOnUiThread {
                result.success(mapOf("written" to written, "unchanged" to unchanged, "error" to error))
            }
        }
    }

    @Deprecated("Deprecated in Android; still the FlutterActivity callback")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == IMAGE_REQUEST) {
            val result = pendingImage ?: return
            pendingImage = null
            val uri = data?.data
            if (resultCode != RESULT_OK || uri == null) {
                result.success(null) // cancelled
                return
            }
            libraryExecutor.execute {
                val bytes = runCatching { coverFromImage(uri) }.getOrNull()
                runOnUiThread {
                    if (bytes == null) result.error("IMAGE", "Could not read that image.", null)
                    else result.success(bytes)
                }
            }
            return
        }
        if (requestCode == WRITE_REQUEST) {
            val (todo, unchanged, result) = pendingTagWrite ?: return
            pendingTagWrite = null
            if (resultCode == RESULT_OK) runTagWrites(todo, unchanged, result) else result.success(null)
            return
        }
        if (requestCode == BACKUP_FOLDER_REQUEST) {
            val result = pendingBackupFolderResult ?: return
            pendingBackupFolderResult = null
            val uri = data?.data
            try {
                if (resultCode == RESULT_OK && uri != null) backupFolder.set(uri)
                result.success(backupFolder.displayName())
            } catch (error: SecurityException) {
                result.error("PERMISSION_DENIED", error.message, null)
            }
            return
        }
        if (requestCode == TRASH_REQUEST) {
            pendingTrashResult?.success(resultCode == RESULT_OK)
            pendingTrashResult = null
            return
        }
        if (requestCode == FILE_REQUEST) {
            val (result, text) = pendingFile ?: return
            pendingFile = null
            val uri = data?.data
            if (resultCode != RESULT_OK || uri == null) {
                result.success(null) // cancelled
                return
            }
            libraryExecutor.execute {
                try {
                    val answer = if (text != null) {
                        contentResolver.openOutputStream(uri, "wt")!!.use { it.write(text.toByteArray()) }
                        "saved"
                    } else {
                        contentResolver.openInputStream(uri)!!.use { it.readBytes().toString(Charsets.UTF_8) }
                    }
                    runOnUiThread { result.success(answer) }
                } catch (error: Exception) {
                    runOnUiThread { result.error("FILE_ERROR", error.message, null) }
                }
            }
            return
        }
        if (requestCode == MUSIC_FOLDER_REQUEST) {
            val result = pendingMusicFolderResult ?: return
            pendingMusicFolderResult = null
            val uri = data?.data
            try {
                if (resultCode == RESULT_OK && uri != null) musicFolders.add(uri)
                result.success(resultCode == RESULT_OK && uri != null)
            } catch (error: SecurityException) {
                result.error("PERMISSION_DENIED", error.message, null)
            }
            return
        }
        if (requestCode != LYRICS_FOLDER_REQUEST) return
        val result = pendingFolderResult ?: return
        pendingFolderResult = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            result.success(lrcFolder.displayName()) // cancelled: keep the old folder
            return
        }
        try {
            lrcFolder.set(uri)
            lyricsExecutor.execute { lrcFolder.rebuild() } // build the new folder's index
            result.success(lrcFolder.displayName())
        } catch (error: SecurityException) {
            result.error("PERMISSION_DENIED", error.message, null)
        }
    }

    private fun loadLyrics(uriText: String?, fileName: String?, result: MethodChannel.Result) {
        if (uriText.isNullOrBlank()) {
            result.error("INVALID_URI", "A song URI is required", null)
            return
        }
        lyricsExecutor.execute {
            val embedded = try {
                contentResolver.openInputStream(Uri.parse(uriText))?.use(LyricsReader::read)
            } catch (_: Exception) {
                null
            }
            val lrc = try {
                fileName?.let(lrcFolder::lyricsFor)
            } catch (_: Exception) {
                null
            }
            // The .lrc (e.g. one edited in Nova) beats the tags, unless only the tags are synced.
            val synced = Regex("""\[\d+:\d""")
            val lyrics = when {
                embedded.isNullOrBlank() -> lrc
                lrc.isNullOrBlank() -> embedded
                synced.containsMatchIn(embedded) && !synced.containsMatchIn(lrc) -> embedded
                else -> lrc
            }
            runOnUiThread { result.success(lyrics) }
        }
    }

    private fun audioInfo(uri: Uri): Map<String, Int> {
        val info = mutableMapOf<String, Int>()
        val extractor = MediaExtractor()
        try {
            extractor.setDataSource(this, uri, null)
            if (extractor.trackCount > 0) {
                val format = extractor.getTrackFormat(0)
                if (format.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                    info["sampleRate"] = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                }
                if (format.containsKey("bits-per-sample")) {
                    info["bits"] = format.getInteger("bits-per-sample")
                }
            }
        } catch (_: Exception) {
        } finally {
            extractor.release()
        }
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(this, uri)
            fun read(key: Int) = retriever.extractMetadata(key)?.toIntOrNull()
            read(MediaMetadataRetriever.METADATA_KEY_BITRATE)?.let { info["bitrate"] = it }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                read(MediaMetadataRetriever.METADATA_KEY_BITS_PER_SAMPLE)?.let { info["bits"] = it }
            }
        } catch (_: Exception) {
        } finally {
            retriever.release()
        }
        return info
    }

    private fun thumbnail(bytes: ByteArray, size: Int): ByteArray? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        var sample = 1
        while (minOf(bounds.outWidth, bounds.outHeight) / (sample * 2) >= size) sample *= 2
        val options = BitmapFactory.Options().apply { inSampleSize = sample }
        val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, options) ?: return null
        return ByteArrayOutputStream().use { out ->
            bitmap.compress(Bitmap.CompressFormat.JPEG, 85, out)
            bitmap.recycle()
            out.toByteArray()
        }
    }

    private fun loadSongs(quick: Boolean, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M ||
            checkSelfPermission(requiredPermission()) == PackageManager.PERMISSION_GRANTED
        ) {
            querySongs(quick, result)
            return
        }
        if (pendingResult != null) {
            result.error("REQUEST_IN_PROGRESS", "Audio permission request already in progress", null)
            return
        }
        pendingResult = result
        requestPermissions(arrayOf(requiredPermission()), AUDIO_PERMISSION_REQUEST)
    }

    private fun requiredPermission(): String =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            Manifest.permission.READ_MEDIA_AUDIO
        } else {
            Manifest.permission.READ_EXTERNAL_STORAGE
        }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == CAPTURE_PERMISSION_REQUEST) {
            pendingCaptureResult?.success(
                grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED
            )
            pendingCaptureResult = null
            return
        }
        if (requestCode != AUDIO_PERMISSION_REQUEST) return
        val result = pendingResult ?: return
        pendingResult = null
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            querySongs(false, result)
        } else {
            result.error("PERMISSION_DENIED", "Audio permission was denied", null)
        }
    }

    /** [quick] takes extra folders' songs from their last scan instead of walking them again. */
    private fun querySongs(quick: Boolean, result: MethodChannel.Result) {
        val projection = mutableListOf(
            MediaStore.Audio.Media._ID,
            MediaStore.Audio.Media.TITLE,
            MediaStore.Audio.Media.ARTIST,
            MediaStore.Audio.Media.ALBUM,
            MediaStore.Audio.Media.DURATION,
            MediaStore.Audio.Media.DISPLAY_NAME,
            MediaStore.Audio.Media.MIME_TYPE,
            MediaStore.Audio.Media.YEAR,
            MediaStore.Audio.Media.TRACK,
            MediaStore.Audio.Media.SIZE,
            MediaStore.Audio.Media.DATE_ADDED
        )
        // The genre and album artist columns only exist on Android 11+.
        val hasGenre = Build.VERSION.SDK_INT >= Build.VERSION_CODES.R
        if (hasGenre) {
            projection += MediaStore.Audio.Media.GENRE
            projection += MediaStore.Audio.Media.ALBUM_ARTIST
        }
        // The file path (deprecated for writing, still filled in for reading),
        // and its folder: RELATIVE_PATH from Android 10, else from the path.
        @Suppress("DEPRECATION")
        projection += MediaStore.Audio.Media.DATA
        val hasRelativePath = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
        if (hasRelativePath) projection += MediaStore.Audio.Media.RELATIVE_PATH
        // Audiobooks (e.g. in the Audiobooks folder) are flagged apart from music, from Android 10.
        val hasAudiobooks = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
        if (hasAudiobooks) projection += MediaStore.Audio.Media.IS_AUDIOBOOK
        val selection = (if (hasAudiobooks) {
            "(${MediaStore.Audio.Media.IS_MUSIC} != 0 OR ${MediaStore.Audio.Media.IS_AUDIOBOOK} != 0)"
        } else {
            "${MediaStore.Audio.Media.IS_MUSIC} != 0"
        }) + " AND ${MediaStore.Audio.Media.DURATION} > 0"

        libraryExecutor.execute {
        try {
            val songs = mutableListOf<Map<String, Any?>>()
            val indexed = HashSet<Pair<String, Long>>()
            contentResolver.query(
                MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                projection.toTypedArray(),
                selection,
                null,
                "${MediaStore.Audio.Media.TITLE} COLLATE NOCASE ASC"
            )?.use { cursor ->
                val idIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media._ID)
                val titleIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.TITLE)
                val artistIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ARTIST)
                val albumIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM)
                val durationIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DURATION)
                val fileNameIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DISPLAY_NAME)
                val mimeTypeIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.MIME_TYPE)
                val yearIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.YEAR)
        val trackIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.TRACK)
                val sizeIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.SIZE)
                val addedIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DATE_ADDED)
                val genreIndex =
                    if (hasGenre) cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.GENRE) else -1
                val albumArtistIndex =
                    if (hasGenre) cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.ALBUM_ARTIST) else -1
                @Suppress("DEPRECATION")
                val pathIndex = cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.DATA)
                val relativePathIndex =
                    if (hasRelativePath) cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.RELATIVE_PATH) else -1
                val audiobookIndex =
                    if (hasAudiobooks) cursor.getColumnIndexOrThrow(MediaStore.Audio.Media.IS_AUDIOBOOK) else -1

                while (cursor.moveToNext()) {
                    val id = cursor.getLong(idIndex)
                    indexed += (cursor.getString(fileNameIndex) ?: "") to cursor.getLong(sizeIndex)
                    songs += mapOf(
                        "id" to id.toString(),
                        "title" to cursor.getString(titleIndex),
                        "artist" to cursor.getString(artistIndex),
                        "album" to cursor.getString(albumIndex),
                        "albumArtist" to if (albumArtistIndex >= 0) cursor.getString(albumArtistIndex) else null,
                        "duration" to cursor.getLong(durationIndex),
                        "fileName" to cursor.getString(fileNameIndex),
                        "mimeType" to cursor.getString(mimeTypeIndex),
                        "year" to cursor.getInt(yearIndex),
                        "track" to cursor.getInt(trackIndex),
                        "genre" to if (genreIndex >= 0) cursor.getString(genreIndex) else null,
                        "dateAdded" to cursor.getLong(addedIndex) * 1000, // seconds to ms
                        "size" to cursor.getLong(sizeIndex),
                        "audiobook" to (audiobookIndex >= 0 && cursor.getInt(audiobookIndex) != 0),
                        "path" to cursor.getString(pathIndex),
                        "folder" to if (relativePathIndex >= 0) {
                            (cursor.getString(relativePathIndex) ?: "").trimEnd('/')
                        } else {
                            (cursor.getString(pathIndex) ?: "").substringBeforeLast('/', "")
                        },
                        "uri" to ContentUris.withAppendedId(
                            MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
                            id
                        ).toString()
                    )
                }
            }
            val known = { name: String, size: Long -> (name to size) in indexed }
            val extra = (if (quick) runCatching { musicFolders.lastScan(known) }.getOrNull() else null)
                ?: musicFolders.scan(known)
            if (extra.isNotEmpty()) {
                songs += extra
                songs.sortBy { (it["title"] as? String)?.lowercase() ?: "" }
            }
            runOnUiThread { result.success(songs) }
        } catch (error: SecurityException) {
            runOnUiThread { result.error("PERMISSION_DENIED", error.message, null) }
        } catch (error: Exception) {
            runOnUiThread { result.error("LIBRARY_ERROR", error.message, null) }
        }
        }
    }

    companion object {
        private const val AUDIO_PERMISSION_REQUEST = 1001
        private const val LYRICS_FOLDER_REQUEST = 1002
        private const val MUSIC_FOLDER_REQUEST = 1003
        private const val FILE_REQUEST = 1004
        private const val TRASH_REQUEST = 1005
        private const val CAPTURE_PERMISSION_REQUEST = 1006
        private const val WRITE_REQUEST = 1007
        private const val BACKUP_FOLDER_REQUEST = 1008
        private const val IMAGE_REQUEST = 1009
    }

    private val appIcons = listOf(
        "Default", "Daylight", "Ember", "Ocean", "Vinyl", "Equalizer", "Note", "Play", "Ripple", "Cassette",
    )

    private fun iconComponent(name: String) =
        android.content.ComponentName(this, "$packageName.Icon$name")

    private fun iconEnabled(name: String): Boolean =
        when (packageManager.getComponentEnabledSetting(iconComponent(name))) {
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED -> true
            PackageManager.COMPONENT_ENABLED_STATE_DEFAULT -> name == "Default"
            else -> false
        }

    private fun setIconEnabled(name: String, enabled: Boolean) =
        packageManager.setComponentEnabledSetting(
            iconComponent(name),
            if (enabled) PackageManager.COMPONENT_ENABLED_STATE_ENABLED
            else PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
            PackageManager.DONT_KILL_APP,
        )
}
