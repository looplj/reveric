package ai.reveric

import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.InterruptedIOException

internal class GlbSelectionError(val code: String) : IOException(code)

// DISPLAY_NAME is metadata only. The cache target is derived from the request UUID.
internal fun copyDirectorGlb(
    name: String?,
    reportedSize: Long?,
    target: File,
    maxBytes: Long,
    closed: () -> Boolean,
    open: () -> InputStream?,
): Map<String, Any> {
    if (name == null || !name.endsWith(".glb", ignoreCase = true)) {
        throw GlbSelectionError("glb_invalid")
    }
    if (reportedSize != null && reportedSize > maxBytes) {
        throw GlbSelectionError("glb_too_large")
    }
    if (closed()) throw InterruptedIOException("GLB import closed")
    if (!target.createNewFile()) throw IOException("GLB cache collision")
    var total = 0L
    try {
        val stream = open() ?: throw IOException("GLB provider returned no stream")
        stream.use { input ->
            target.outputStream().use { output ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    if (closed()) throw InterruptedIOException("GLB import closed")
                    // Providers may omit SIZE or report an inaccurate value.
                    val count = input.read(buffer, 0, minOf(buffer.size.toLong(), maxBytes - total + 1).toInt())
                    if (count < 0) break
                    if (count == 0) throw IOException("GLB provider stalled")
                    total += count
                    if (total > maxBytes) throw GlbSelectionError("glb_too_large")
                    output.write(buffer, 0, count)
                }
            }
        }
        if (total == 0L) throw GlbSelectionError("glb_invalid")
        return mapOf("name" to name, "bytes" to total)
    } catch (error: Exception) {
        if (target.exists() && !target.delete()) {
            error.addSuppressed(IOException("Partial GLB cache cleanup failed"))
        }
        throw error
    }
}
