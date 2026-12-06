package com.eslamx.feedbackduck

import org.json.JSONObject

/** A neutral https base URL for tests. Tests use a fake transport and never call a real network. */
internal const val TEST_ENDPOINT: String = "https://feedback.example.com"

internal class MultipartPart(
    val name: String,
    val filename: String?,
    val contentType: String,
    val data: ByteArray,
)

internal fun parseMultipart(request: FeedbackHttpRequest): List<MultipartPart> {
    val prefix = "multipart/form-data; boundary="
    check(request.contentType.startsWith(prefix)) { "Unexpected Content-Type: ${request.contentType}" }
    val boundary = request.contentType.removePrefix(prefix).trim()
    val body = request.body
    val boundaryMarker = "--$boundary\r\n".toByteArray(Charsets.UTF_8)
    val closingMarker = "--$boundary--\r\n".toByteArray(Charsets.UTF_8)
    val headerSeparator = "\r\n\r\n".toByteArray(Charsets.UTF_8)
    val nextPartMarker = "\r\n--$boundary".toByteArray(Charsets.UTF_8)

    var cursor = 0
    val parts = mutableListOf<MultipartPart>()
    while (cursor < body.size) {
        if (startsWithAt(body, cursor, closingMarker)) {
            check(cursor + closingMarker.size == body.size) { "Trailing bytes after closing boundary" }
            return parts
        }
        check(startsWithAt(body, cursor, boundaryMarker)) { "Expected boundary marker at offset $cursor" }
        cursor += boundaryMarker.size
        val headerEnd = indexOfBytes(body, headerSeparator, cursor)
        check(headerEnd >= cursor) { "Missing header separator" }
        val headerText = body.copyOfRange(cursor, headerEnd).toString(Charsets.UTF_8)
        val dataStart = headerEnd + headerSeparator.size
        val nextBoundary = indexOfBytes(body, nextPartMarker, dataStart)
        check(nextBoundary >= dataStart) { "Missing next boundary terminator" }
        val data = body.copyOfRange(dataStart, nextBoundary)
        cursor = nextBoundary + 2 // skip trailing \r\n before --boundary
        parts += parseMultipartHeaders(headerText, data)
    }
    error("Missing closing multipart boundary")
}

internal fun reportJsonString(request: FeedbackHttpRequest): String {
    val parts = parseMultipart(request)
    val reportPart = parts.firstOrNull { it.name == "report" } ?: error("Missing report part")
    return reportPart.data.toString(Charsets.UTF_8)
}

internal fun reportJsonObject(request: FeedbackHttpRequest): JSONObject = JSONObject(reportJsonString(request))

private fun parseMultipartHeaders(headerText: String, data: ByteArray): MultipartPart {
    var name: String? = null
    var filename: String? = null
    var contentType: String? = null
    for (line in headerText.split("\r\n")) {
        if (line.startsWith("Content-Disposition:", ignoreCase = true)) {
            name = extractQuotedHeaderParam("name", line)
            filename = extractQuotedHeaderParam("filename", line)
        } else if (line.startsWith("Content-Type:", ignoreCase = true)) {
            contentType = line.substringAfter(':').trim()
        }
    }
    return MultipartPart(
        name = requireNotNull(name) { "Missing part name in headers: $headerText" },
        filename = filename,
        contentType = requireNotNull(contentType) { "Missing part Content-Type in headers: $headerText" },
        data = data,
    )
}

private fun extractQuotedHeaderParam(param: String, line: String): String? {
    val token = "$param=\""
    val start = line.indexOf(token)
    if (start < 0) return null
    val valueStart = start + token.length
    val valueEnd = line.indexOf('"', valueStart)
    if (valueEnd < valueStart) return null
    return line.substring(valueStart, valueEnd)
}

private fun startsWithAt(haystack: ByteArray, offset: Int, needle: ByteArray): Boolean {
    if (offset + needle.size > haystack.size) return false
    for (i in needle.indices) {
        if (haystack[offset + i] != needle[i]) return false
    }
    return true
}

private fun indexOfBytes(haystack: ByteArray, needle: ByteArray, fromIndex: Int): Int {
    val limit = haystack.size - needle.size
    for (i in fromIndex..limit) {
        if (startsWithAt(haystack, i, needle)) return i
    }
    return -1
}
