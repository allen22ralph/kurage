package app.kurage

import android.content.ContentResolver
import android.net.Uri
import android.provider.DocumentsContract
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.InputStream
import java.io.OutputStream
import java.util.concurrent.atomic.AtomicInteger

/**
 * Downloads into a folder picked with Android's own picker (a document tree):
 * files are made, written, read, measured and deleted through the system, so
 * the app needs no storage permission. Runs off the main thread.
 */
class DownloadFolder(messenger: BinaryMessenger, private val resolver: ContentResolver) {
    private val writers = HashMap<Int, OutputStream>()
    private val readers = HashMap<Int, InputStream>()
    private val nextHandle = AtomicInteger(1)

    init {
        MethodChannel(
            messenger,
            "jellyfin_client/saf",
            StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue(),
        ).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    // The file [name] in [sub] (folders made as needed) of the
                    // picked [tree]: found, or made empty. Its document address.
                    "place" -> {
                        val tree = Uri.parse(call.argument<String>("tree"))
                        var dir = DocumentsContract.buildDocumentUriUsingTree(
                            tree, DocumentsContract.getTreeDocumentId(tree),
                        )
                        for (part in call.argument<String>("sub")!!.split('/').filter { it.isNotEmpty() }) {
                            dir = child(tree, dir, part)
                                ?: DocumentsContract.createDocument(
                                    resolver, dir, DocumentsContract.Document.MIME_TYPE_DIR, part,
                                ) ?: throw IllegalStateException("Couldn't make the folder $part")
                        }
                        val name = call.argument<String>("name")!!
                        val file = child(tree, dir, name)
                            ?: DocumentsContract.createDocument(resolver, dir, "application/octet-stream", name)
                            ?: throw IllegalStateException("Couldn't make $name")
                        result.success(file.toString())
                    }
                    "length" -> result.success(length(Uri.parse(call.arguments as String)))
                    "openWrite" -> {
                        val uri = Uri.parse(call.argument<String>("uri"))
                        // wa: add to the end (resuming); wt: start again.
                        val mode = if (call.argument<Boolean>("append") == true) "wa" else "wt"
                        val stream = resolver.openOutputStream(uri, mode)
                            ?: throw IllegalStateException("Couldn't open the file")
                        val handle = nextHandle.getAndIncrement()
                        synchronized(writers) { writers[handle] = stream }
                        result.success(handle)
                    }
                    "write" -> {
                        val stream = synchronized(writers) { writers[call.argument<Int>("handle")] }
                            ?: throw IllegalStateException("Not open")
                        stream.write(call.argument<ByteArray>("bytes"))
                        result.success(null)
                    }
                    "closeWrite" -> {
                        val stream = synchronized(writers) { writers.remove(call.arguments as Int) }
                        stream?.flush()
                        stream?.close()
                        result.success(null)
                    }
                    "openRead" -> {
                        val stream = resolver.openInputStream(Uri.parse(call.arguments as String))
                            ?: throw IllegalStateException("Couldn't open the file")
                        val handle = nextHandle.getAndIncrement()
                        synchronized(readers) { readers[handle] = stream }
                        result.success(handle)
                    }
                    // Up to 1 MB; null at the end.
                    "read" -> {
                        val stream = synchronized(readers) { readers[call.arguments as Int] }
                            ?: throw IllegalStateException("Not open")
                        val buffer = ByteArray(1 shl 20)
                        val n = stream.read(buffer)
                        result.success(if (n < 0) null else buffer.copyOf(n))
                    }
                    "closeRead" -> {
                        synchronized(readers) { readers.remove(call.arguments as Int) }?.close()
                        result.success(null)
                    }
                    "delete" -> {
                        val uri = Uri.parse(call.arguments as String)
                        result.success(try { DocumentsContract.deleteDocument(resolver, uri) } catch (e: Exception) { false })
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("saf", e.message ?: e.javaClass.simpleName, null)
            }
        }
    }

    /** The child of [dir] called [name], if there is one. */
    private fun child(tree: Uri, dir: Uri, name: String): Uri? {
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, DocumentsContract.getDocumentId(dir))
        resolver.query(
            children,
            arrayOf(DocumentsContract.Document.COLUMN_DOCUMENT_ID, DocumentsContract.Document.COLUMN_DISPLAY_NAME),
            null, null, null,
        )?.use { c ->
            while (c.moveToNext()) {
                if (c.getString(1) == name) return DocumentsContract.buildDocumentUriUsingTree(tree, c.getString(0))
            }
        }
        return null
    }

    /** Its size in bytes; 0 when it isn't there. */
    private fun length(uri: Uri): Long = try {
        resolver.query(uri, arrayOf(DocumentsContract.Document.COLUMN_SIZE), null, null, null)?.use { c ->
            if (c.moveToFirst() && !c.isNull(0)) c.getLong(0) else 0L
        } ?: 0L
    } catch (e: Exception) {
        0L
    }
}
