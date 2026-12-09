package com.novaplayer.nova_player

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract

/** A folder the user picked for automatic backups, kept across restarts. */
class BackupFolder(private val context: Context) {
    private val prefs = context.getSharedPreferences("nova_backup", Context.MODE_PRIVATE)

    private val treeUri: Uri?
        get() = prefs.getString(KEY, null)?.let(Uri::parse)

    /** Path inside the storage volume, e.g. "Backups"; null when none is set. */
    fun displayName(): String? = treeUri?.let {
        DocumentsContract.getTreeDocumentId(it).substringAfter(':').ifEmpty { "Storage root" }
    }

    fun set(uri: Uri) {
        context.contentResolver.takePersistableUriPermission(
            uri,
            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
        )
        treeUri?.takeIf { it != uri }?.let(::release)
        prefs.edit().putString(KEY, uri.toString()).apply()
    }

    fun clear() {
        treeUri?.let(::release)
        prefs.edit().remove(KEY).apply()
    }

    private fun release(uri: Uri) = runCatching {
        context.contentResolver.releasePersistableUriPermission(
            uri,
            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
        )
    }

    /**
     * Writes [text] as [name], then removes the oldest automatic backups beyond [keep].
     * Only files named "nova-auto-backup-*.json" are ever removed. False when no
     * folder is set or it can't be written.
     */
    fun write(name: String, text: String, keep: Int): Boolean {
        val tree = treeUri ?: return false
        val resolver = context.contentResolver
        val dir = DocumentsContract.getTreeDocumentId(tree)
        val existing = children(tree, dir)
        val uri = existing[name] ?: DocumentsContract.createDocument(
            resolver,
            DocumentsContract.buildDocumentUriUsingTree(tree, dir),
            "application/octet-stream", // keeps the name as given
            name,
        ) ?: return false
        resolver.openOutputStream(uri, "wt")?.use { it.write(text.toByteArray()) } ?: return false
        // Dated names sort oldest first.
        val autos = (existing.keys + name)
            .filter { it.startsWith(PREFIX) && it.endsWith(".json") }
            .distinct()
            .sorted()
        for (old in autos.dropLast(keep)) {
            existing[old]?.let { runCatching { DocumentsContract.deleteDocument(resolver, it) } }
        }
        return true
    }

    /** Names and document uris of the files directly in [dir]. */
    private fun children(tree: Uri, dir: String): Map<String, Uri> {
        val result = mutableMapOf<String, Uri>()
        context.contentResolver.query(
            DocumentsContract.buildChildDocumentsUriUsingTree(tree, dir),
            arrayOf(
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            ),
            null, null, null,
        )?.use { cursor ->
            while (cursor.moveToNext()) {
                result[cursor.getString(1)] =
                    DocumentsContract.buildDocumentUriUsingTree(tree, cursor.getString(0))
            }
        }
        return result
    }

    companion object {
        private const val KEY = "tree"
        const val PREFIX = "nova-auto-backup-"
    }
}
