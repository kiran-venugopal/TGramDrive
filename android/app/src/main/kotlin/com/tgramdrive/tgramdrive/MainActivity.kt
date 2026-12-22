package com.tgramdrive.tgramdrive

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.UUID

class MainActivity : FlutterFragmentActivity() {
    private val shareChannelName = "com.tgramdrive/share"
    private val appLinkChannelName = "com.tgramdrive/app_links"

    private var shareChannel: MethodChannel? = null
    private var appLinkChannel: MethodChannel? = null

    private val pendingSharedPaths = mutableListOf<String>()
    private val pendingAppLinks = mutableListOf<String>()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleIncomingIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingIntent(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        shareChannel = MethodChannel(messenger, shareChannelName).apply {
            setMethodCallHandler { call, result ->
                if (call.method == "consumeSharedFiles") {
                    val paths = pendingSharedPaths.toList()
                    pendingSharedPaths.clear()
                    result.success(paths)
                } else {
                    result.notImplemented()
                }
            }
        }

        appLinkChannel = MethodChannel(messenger, appLinkChannelName).apply {
            setMethodCallHandler { call, result ->
                if (call.method == "consumeAppLinks") {
                    val links = pendingAppLinks.toList()
                    pendingAppLinks.clear()
                    result.success(links)
                } else {
                    result.notImplemented()
                }
            }
        }
    }

    private fun handleIncomingIntent(intent: Intent?) {
        if (intent == null) return
        val action = intent.action ?: return

        when (action) {
            Intent.ACTION_VIEW -> {
                val uri = intent.data ?: return
                val scheme = uri.scheme?.lowercase()
                if (scheme == "content" || scheme == "file") {
                    val copied = copyUriToShareCache(uri)
                    if (copied != null) {
                        dispatchSharedFiles(listOf(copied))
                    }
                } else {
                    val link = uri.toString()
                    if (link.isNotBlank()) {
                        dispatchAppLink(link)
                    }
                }
            }
            Intent.ACTION_SEND -> {
                val uris = linkedSetOf<Uri>()
                val streamUri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableExtra(Intent.EXTRA_STREAM)
                }
                if (streamUri != null) uris.add(streamUri)
                collectClipDataUris(intent, uris)

                if (uris.isNotEmpty()) {
                    val resolved = uris.mapNotNull { copyUriToShareCache(it) }
                    if (resolved.isNotEmpty()) {
                        dispatchSharedFiles(resolved)
                    }
                }
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                val uris = linkedSetOf<Uri>()
                val list = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    @Suppress("DEPRECATION")
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
                }
                if (list != null) uris.addAll(list)
                collectClipDataUris(intent, uris)

                if (uris.isNotEmpty()) {
                    val resolved = uris.mapNotNull { copyUriToShareCache(it) }
                    if (resolved.isNotEmpty()) {
                        dispatchSharedFiles(resolved)
                    }
                }
            }
        }
    }

    private fun collectClipDataUris(intent: Intent, target: MutableSet<Uri>) {
        val clip = intent.clipData ?: return
        for (i in 0 until clip.itemCount) {
            val uri = clip.getItemAt(i)?.uri
            if (uri != null) {
                target.add(uri)
            }
        }
    }

    private fun dispatchSharedFiles(paths: List<String>) {
        pendingSharedPaths.addAll(paths)
        shareChannel?.invokeMethod("onSharedFiles", paths)
    }

    private fun dispatchAppLink(link: String) {
        pendingAppLinks.add(link)
        appLinkChannel?.invokeMethod("onAppLink", link)
    }

    private fun isPrivateAppUri(uri: Uri): Boolean {
        val scheme = uri.scheme?.lowercase()
        if (scheme == "file") {
            val rawPath = uri.path ?: return true
            return try {
                val target = File(rawPath).canonicalPath
                val dataDir = File(applicationInfo.dataDir).canonicalPath
                target == dataDir || target.startsWith(dataDir + File.separator)
            } catch (_: Exception) {
                true
            }
        }
        if (scheme == "content") {
            val authority = uri.authority?.lowercase() ?: return false
            val pkg = packageName.lowercase()
            return authority == pkg || authority.startsWith("$pkg.")
        }
        return true
    }

    private fun copyUriToShareCache(uri: Uri): String? {
        if (isPrivateAppUri(uri)) return null
        return try {
            val rawName = resolveDisplayName(uri) ?: "shared_${System.currentTimeMillis()}"
            val safeName = ensureSafeFileName(rawName, uri)
            val batchDir = File(cacheDir, "incoming_shares/${UUID.randomUUID()}").apply {
                mkdirs()
            }
            val destFile = File(batchDir, safeName)
            val canonicalBatch = batchDir.canonicalPath
            val canonicalDest = destFile.canonicalPath
            if (!canonicalDest.startsWith(canonicalBatch + File.separator)) {
                batchDir.deleteRecursively()
                return null
            }
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(destFile).use { output ->
                    input.copyTo(output)
                }
            } ?: run {
                batchDir.deleteRecursively()
                return null
            }
            destFile.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    private fun ensureSafeFileName(rawName: String, uri: Uri): String {
        val base = rawName.substringAfterLast('/').substringAfterLast('\\')
            .replace(Regex("[\\u0000-\\u001F\\u007F:]"), "_")
            .trim()
            .let { if (it.isEmpty() || it == "." || it == "..") "shared_${System.currentTimeMillis()}" else it }

        if (base.contains('.')) {
            return base
        }

        val mime = contentResolver.getType(uri)
        val ext = if (mime != null) {
            MimeTypeMap.getSingleton().getExtensionFromMimeType(mime)
        } else {
            null
        }
        return if (!ext.isNullOrBlank()) "$base.$ext" else base
    }

    private fun resolveDisplayName(uri: Uri): String? {
        try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (idx >= 0) {
                            val name = cursor.getString(idx)
                            if (!name.isNullOrBlank()) return name
                        }
                    }
                }
        } catch (_: Exception) {
            // Fall back to URI segment below
        }
        return uri.lastPathSegment
    }
}
