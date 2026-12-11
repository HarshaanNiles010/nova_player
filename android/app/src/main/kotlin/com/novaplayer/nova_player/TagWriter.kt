package com.novaplayer.nova_player

import android.content.Context
import android.graphics.BitmapFactory
import android.net.Uri
import android.util.Base64
import org.jaudiotagger.audio.AudioFileIO
import org.jaudiotagger.audio.flac.metadatablock.MetadataBlockDataPicture
import org.jaudiotagger.tag.FieldKey
import org.jaudiotagger.tag.Tag
import org.jaudiotagger.tag.TagOptionSingleton
import org.jaudiotagger.tag.flac.FlacTag
import org.jaudiotagger.tag.images.ArtworkFactory
import org.jaudiotagger.tag.vorbiscomment.VorbisCommentFieldKey
import org.jaudiotagger.tag.vorbiscomment.VorbisCommentTag
import java.io.File

/** Writes lyrics, a cover and text tags into an audio file's own tags. */
object TagWriter {
    private val fields = mapOf(
        "title" to FieldKey.TITLE,
        "artist" to FieldKey.ARTIST,
        "album" to FieldKey.ALBUM,
        "albumArtist" to FieldKey.ALBUM_ARTIST,
        "year" to FieldKey.YEAR,
        "genre" to FieldKey.GENRE,
        "track" to FieldKey.TRACK,
    )

    /**
     * Edits a copy in the cache and only overwrites the song once that copy is
     * written and reads back, so a failed edit never damages the original.
     */
    /**
     * The Android build of jaudiotagger cannot measure images, and FLAC and
     * Ogg need the size in their picture block, so those blocks are built
     * here; it threw for them before, so their covers were never written.
     */
    private fun setCover(tag: Tag, cover: ByteArray) {
        tag.deleteArtworkField()
        val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(cover, 0, cover.size, size)
        val png = cover.size > 3 && cover[0] == 0x89.toByte() && cover[1] == 'P'.code.toByte()
        val mime = if (png) "image/png" else "image/jpeg"
        val front = 3
        when (tag) {
            is FlacTag -> tag.setField(
                tag.createArtworkField(cover, front, mime, "", size.outWidth, size.outHeight, 24, 0)
            )
            is VorbisCommentTag -> {
                val block = MetadataBlockDataPicture(cover, front, mime, "", size.outWidth, size.outHeight, 24, 0).bytes
                val raw = ByteArray(block.remaining()).also { block.get(it) }
                tag.setField(
                    tag.createField(VorbisCommentFieldKey.METADATA_BLOCK_PICTURE, Base64.encodeToString(raw, Base64.NO_WRAP))
                )
            }
            else -> tag.setField(ArtworkFactory.getNew().apply {
                binaryData = cover
                mimeType = mime
                pictureType = front
            })
        }
    }

    /**
     * Whether [write] would change the file at [path], read in place; true
     * when it cannot be read that way, so the full write decides.
     */
    fun wouldChange(
        path: String?,
        lyrics: String?,
        clearLyrics: Boolean,
        cover: ByteArray?,
        set: Map<String, String>,
        fill: Map<String, String>,
    ): Boolean {
        if (path.isNullOrEmpty()) return true
        return try {
            TagOptionSingleton.getInstance().isAndroid = true
            val tag = AudioFileIO.read(File(path)).tag ?: return true
            val current = tag.getFirst(FieldKey.LYRICS).orEmpty()
            (!lyrics.isNullOrBlank() && current != lyrics) ||
                (clearLyrics && current.isNotEmpty()) ||
                (cover != null && tag.firstArtwork?.binaryData?.contentEquals(cover) != true) ||
                set.any { (name, value) ->
                    val key = fields[name]
                    key != null && value.isNotBlank() && tag.getFirst(key) != value
                } ||
                fill.any { (name, value) ->
                    val key = fields[name]
                    key != null && value.isNotBlank() && tag.getFirst(key).isNullOrBlank()
                }
        } catch (_: Exception) {
            true
        }
    }

    /** [set] tags are always written; [fill] ones only where the file has none. */
    fun write(
        context: Context,
        uri: Uri,
        fileName: String,
        lyrics: String?,
        cover: ByteArray?,
        set: Map<String, String> = emptyMap(),
        fill: Map<String, String> = emptyMap(),
        clearLyrics: Boolean = false,
        path: String? = null,
    ) {
        TagOptionSingleton.getInstance().isAndroid = true
        val extension = fileName.substringAfterLast('.', "").lowercase()
        require(extension.isNotEmpty()) { "Unknown file type" }
        val copy = File(context.cacheDir, "tag-edit.$extension")
        try {
            context.contentResolver.openInputStream(uri)!!.use { input ->
                copy.outputStream().use { input.copyTo(it) }
            }
            val audio = AudioFileIO.read(copy)
            val tag = audio.tagOrCreateAndSetDefault
            if (!lyrics.isNullOrBlank()) tag.setField(FieldKey.LYRICS, lyrics)
            if (clearLyrics) tag.deleteField(FieldKey.LYRICS)
            for ((name, value) in set) {
                fields[name]?.let { if (value.isNotBlank()) tag.setField(it, value) }
            }
            for ((name, value) in fill) {
                val key = fields[name] ?: continue
                if (value.isNotBlank() && tag.getFirst(key).isNullOrBlank()) tag.setField(key, value)
            }
            if (cover != null) setCover(tag, cover)
            audio.commit()
            AudioFileIO.read(copy) // throws if the edited copy is unreadable
            // With "All files access" the file is written by its path, which
            // needs no per-file permission from Android.
            val out = if (path != null) File(path).outputStream() else context.contentResolver.openOutputStream(uri, "wt")!!
            out.use { stream -> copy.inputStream().use { it.copyTo(stream) } }
        } finally {
            copy.delete()
        }
    }
}
