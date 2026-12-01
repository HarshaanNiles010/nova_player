package com.novaplayer.nova_player

import android.content.Context
import android.net.Uri
import org.jaudiotagger.audio.AudioFileIO
import org.jaudiotagger.tag.FieldKey
import org.jaudiotagger.tag.TagOptionSingleton
import org.jaudiotagger.tag.images.ArtworkFactory
import java.io.File

/** Writes lyrics and a cover into an audio file's own tags. */
object TagWriter {
    /**
     * Edits a copy in the cache and only overwrites the song once that copy is
     * written and reads back, so a failed edit never damages the original.
     */
    fun write(context: Context, uri: Uri, fileName: String, lyrics: String?, cover: ByteArray?) {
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
            if (cover != null) {
                tag.deleteArtworkField()
                tag.setField(ArtworkFactory.getNew().apply {
                    binaryData = cover
                    mimeType = "image/jpeg"
                    pictureType = 3 // front cover
                })
            }
            audio.commit()
            AudioFileIO.read(copy) // throws if the edited copy is unreadable
            context.contentResolver.openOutputStream(uri, "wt")!!.use { out ->
                copy.inputStream().use { it.copyTo(out) }
            }
        } finally {
            copy.delete()
        }
    }
}
