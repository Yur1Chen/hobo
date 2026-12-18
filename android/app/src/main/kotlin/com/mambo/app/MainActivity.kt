package com.mambo.app

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipboardManager
import android.content.ComponentName
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Bitmap
import android.media.AudioAttributes
import android.media.SoundPool
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.SystemClock
import android.provider.MediaStore
import android.view.Surface
import android.view.SurfaceHolder
import android.webkit.CookieManager
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterSurfaceView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedOutputStream
import java.io.File
import java.io.OutputStream
import java.lang.ref.WeakReference
import java.nio.ByteBuffer
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * 登录 WebView 与 App 共用系统 CookieManager，所以登录态的真源是它：
 * 登录完成后把整表读出来落盘，之后每次新建 WebView 再把本地那份补回去。
 * 对应 Kotlin 版 CookieVault.readDomains / inject / plant。
 *
 * 另外挂几条通道：
 *  - `hobo/sound`：双击底栏「微博」刷新信息流时播放短音效；
 *  - `hobo/media`：把图片 / 视频写进系统相册（MediaStore），Android 10 起不需要权限；
 *  - `hobo/icon`：切换桌面图标形状。两套图标是已经画好形状的位图，分别挂在
 *    `.IconRounded` / `.IconCircle` 两个 activity-alias 上，这里只负责开关它们；
 *  - `hobo/browser`：把网址交给系统浏览器（`Intent.ACTION_VIEW`），给内置网页的
 *    「用浏览器打开」按钮用；
 *  - `hobo/share`：卡片图片复制到剪贴板 / 调起系统分享（缓存文件走 FileProvider）。
 */
class MainActivity : FlutterActivity() {
    private val channelName = "hobo/cookies"
    private val mediaChannelName = "hobo/media"
    private val iconChannelName = "hobo/icon"
    private val browserChannelName = "hobo/browser"
    private val shareChannelName = "hobo/share"
    private val networkChannelName = "hobo/network"
    private val soundChannelName = "hobo/sound"
    private val storageRequestCode = 0x4d44
    private val shareExecutor = Executors.newSingleThreadExecutor()
    private val mediaExecutor = Executors.newSingleThreadExecutor()
    private val shareFileSeq = AtomicInteger(0)

    /** 形状 → activity-alias 后缀；`.IconRounded` 是 AndroidManifest 里的默认入口。 */
    private val iconAliases = listOf(
        "rounded" to ".IconRounded",
        "circle" to ".IconCircle",
    )

    private var pendingSave: (() -> Unit)? = null
    private var pendingSaveFailure: ((String) -> Unit)? = null
    private var soundPool: SoundPool? = null
    private var refreshSoundId = 0
    private var flutterSurfaceViewRef: WeakReference<FlutterSurfaceView>? = null
    private var targetRefreshRate = 0f
    private var lastXiaomiOverrideAtMs = 0L

    private val surfaceRateCallback = object : SurfaceHolder.Callback {
        override fun surfaceCreated(holder: SurfaceHolder) {
            applySurfaceFrameRate(holder.surface, targetRefreshRate)
        }

        override fun surfaceChanged(
            holder: SurfaceHolder,
            format: Int,
            width: Int,
            height: Int,
        ) {
            applySurfaceFrameRate(holder.surface, targetRefreshRate)
        }

        override fun surfaceDestroyed(holder: SurfaceHolder) = Unit
    }

    private val cookieUrls = linkedMapOf(
        "https://m.weibo.cn" to ".weibo.cn",
        "https://weibo.com" to ".weibo.com",
        "https://passport.weibo.cn" to "passport.weibo.cn",
    )

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        requestHighRefreshRate()
        initRefreshSound()
    }

    override fun onResume() {
        super.onResume()
        requestHighRefreshRate()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            requestHighRefreshRate()
        }
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        requestHighRefreshRate()
    }

    override fun onFlutterSurfaceViewCreated(flutterSurfaceView: FlutterSurfaceView) {
        super.onFlutterSurfaceViewCreated(flutterSurfaceView)
        flutterSurfaceViewRef?.get()?.holder?.removeCallback(surfaceRateCallback)
        flutterSurfaceViewRef = WeakReference(flutterSurfaceView)
        val holder = flutterSurfaceView.holder
        holder.addCallback(surfaceRateCallback)
        applySurfaceFrameRate(holder.surface, targetRefreshRate)
    }

    override fun onDestroy() {
        flutterSurfaceViewRef?.get()?.holder?.removeCallback(surfaceRateCallback)
        flutterSurfaceViewRef = null
        soundPool?.release()
        soundPool = null
        refreshSoundId = 0
        shareExecutor.shutdown()
        mediaExecutor.shutdown()
        super.onDestroy()
    }

    private fun initRefreshSound() {
        val attrs = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
        val pool = SoundPool.Builder()
            .setMaxStreams(1)
            .setAudioAttributes(attrs)
            .build()
        refreshSoundId = pool.load(this, R.raw.mambo_refresh, 1)
        soundPool = pool
    }

    private fun playRefreshSound(): Boolean {
        val pool = soundPool ?: return false
        val soundId = refreshSoundId
        if (soundId == 0) return false
        return pool.play(soundId, 1f, 1f, 1, 0, 1f) != 0
    }

    /**
     * 主动向系统申请当前分辨率下的最高刷新率（如 120Hz），
     * 避免 HyperOS / MIUI 等系统将未声明高刷的 Flutter 页面默认锁在 60Hz。
     */
    private fun requestHighRefreshRate() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        try {
            val currentDisplay = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                display
            } else {
                @Suppress("DEPRECATION")
                windowManager.defaultDisplay
            } ?: return
            val currentMode = currentDisplay.mode
            val bestMode = currentDisplay.supportedModes
                .filter {
                    it.physicalWidth == currentMode.physicalWidth &&
                        it.physicalHeight == currentMode.physicalHeight
                }
                .maxByOrNull { it.refreshRate }
            if (bestMode != null) {
                targetRefreshRate = bestMode.refreshRate
                val attrs = window.attributes
                // 同时写入 preferredDisplayModeId 与 preferredRefreshRate：
                // Android 12+ / HyperOS LTPO 面板在仅设 modeId 时容易在退出视频、
                // 弹窗或返回桌面后再回来时掉回 60Hz，显式补齐帧率偏好更稳。
                val modeChanged = attrs.preferredDisplayModeId != bestMode.modeId
                val rateChanged = abs(attrs.preferredRefreshRate - bestMode.refreshRate) > 0.5f
                if (modeChanged || rateChanged) {
                    attrs.preferredDisplayModeId = bestMode.modeId
                    attrs.preferredRefreshRate = bestMode.refreshRate
                    window.attributes = attrs
                }
                applySurfaceFrameRate(
                    flutterSurfaceViewRef?.get()?.holder?.surface,
                    bestMode.refreshRate,
                )
                requestXiaomiHighRefreshRate(bestMode.refreshRate.roundToInt())
            }
        } catch (_: Throwable) {
            // 个别定制 ROM 若不支持动态切档则安全回退系统默认。
        }
    }

    /**
     * 通过 Android 11+/12+ 的 Surface.setFrameRate 直接向 SurfaceFlinger 投票申请高刷，
     * 使用 DEFAULT + ONLY_IF_SEAMLESS，确保空闲时 LTPO 仍可自动降频省电、
     * 滑动与动画期间立即锁定 120Hz，且不触发黑屏闪切。
     */
    private fun applySurfaceFrameRate(surface: Surface?, fps: Float) {
        if (surface == null || !surface.isValid || fps <= 60f) return
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                surface.setFrameRate(
                    fps,
                    Surface.FRAME_RATE_COMPATIBILITY_DEFAULT,
                    Surface.CHANGE_FRAME_RATE_ONLY_IF_SEAMLESS,
                )
            } else {
                surface.setFrameRate(fps, Surface.FRAME_RATE_COMPATIBILITY_DEFAULT)
            }
        } catch (_: Throwable) {
            // 部分 ROM 对 Surface 帧率投票有额外限制时静默回退窗口级偏好。
        }
    }

    /**
     * HyperOS / MIUI 的 PowerKeeper 会把未声明 appCategory 的 Flutter 应用误放进
     * mDefaultGameApp(60)，以高于窗口偏好的优先级强制 60Hz。新版清单已用
     * android:appCategory="social" 避免被误分类；对已经进入旧名单的安装包，
     * 按小米游戏服务同样的广播把自己的刷新率白名单覆盖为屏幕最高档。
     */
    private fun requestXiaomiHighRefreshRate(fps: Int) {
        if (fps <= 60) return
        val maker = Build.MANUFACTURER.lowercase()
        val brand = Build.BRAND.lowercase()
        if (maker != "xiaomi" && brand != "xiaomi" && brand != "redmi" && brand != "poco") {
            return
        }
        val now = SystemClock.elapsedRealtime()
        if (now - lastXiaomiOverrideAtMs < 2000L) return
        lastXiaomiOverrideAtMs = now
        try {
            val intent = Intent("com.xiaomi.joyose.OVERRIDE_GAME_FRESHRATE").apply {
                setPackage("com.miui.powerkeeper")
                putExtra("override_pkg_name", packageName)
                putExtra("override_freshrate", fps)
                addFlags(Intent.FLAG_RECEIVER_FOREGROUND)
            }
            sendBroadcast(intent)
        } catch (_: Throwable) {
            // 非 HyperOS / PowerKeeper 被裁剪时静默忽略。
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "read" -> result.success(readCookies())
                        "inject" -> {
                            @Suppress("UNCHECKED_CAST")
                            val cookies = call.argument<Map<String, String>>("cookies").orEmpty()
                            replaceCookies(cookies) { result.success(null) }
                        }
                        "plant" -> {
                            @Suppress("UNCHECKED_CAST")
                            val cookies = call.argument<Map<String, String>>("cookies").orEmpty()
                            plant(cookies)
                            result.success(null)
                        }
                        "clear" -> {
                            clearCookies { result.success(null) }
                        }
                        else -> result.notImplemented()
                    }
                } catch (t: Throwable) {
                    result.error("cookie_failed", t.message, null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, mediaChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "saveImage" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val name = call.argument<String>("name") ?: defaultName("jpg")
                        if (bytes == null || bytes.isEmpty()) {
                            result.error("save_failed", "图片内容为空", null)
                            return@setMethodCallHandler
                        }
                        saveToGallery(result) { insertImage(bytes, name) }
                    }
                    "saveRgbaImage" -> {
                        val rgba = call.argument<ByteArray>("rgba")
                        val width = call.argument<Int>("width")
                        val height = call.argument<Int>("height")
                        val name = call.argument<String>("name") ?: defaultName("jpg")
                        val quality = call.argument<Int>("quality") ?: 95
                        if (rgba == null || rgba.isEmpty() ||
                            width == null || width <= 0 ||
                            height == null || height <= 0
                        ) {
                            result.error("save_failed", "图片内容为空", null)
                            return@setMethodCallHandler
                        }
                        saveToGallery(result) {
                            insertRgbaImage(rgba, width, height, name, quality)
                        }
                    }
                    "saveVideo" -> {
                        val path = call.argument<String>("path").orEmpty()
                        val name = call.argument<String>("name") ?: defaultName("mp4")
                        val mime = call.argument<String>("mime") ?: "video/mp4"
                        if (path.isEmpty()) {
                            result.error("save_failed", "视频路径为空", null)
                            return@setMethodCallHandler
                        }
                        saveToGallery(result) { insertVideo(File(path), name, mime) }
                    }
                    "saveLivePhoto" -> {
                        val imageBytes = call.argument<ByteArray>("imageBytes")
                        val videoPath = call.argument<String>("videoPath").orEmpty()
                        val name = call.argument<String>("name")
                            ?: "MVIMG_${System.currentTimeMillis()}.jpg"
                        if (imageBytes == null || imageBytes.isEmpty()) {
                            result.error("save_failed", "实况静图内容为空", null)
                            return@setMethodCallHandler
                        }
                        if (videoPath.isEmpty()) {
                            result.error("save_failed", "实况视频路径为空", null)
                            return@setMethodCallHandler
                        }
                        saveToGallery(result) {
                            insertLivePhoto(imageBytes, File(videoPath), name)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, iconChannelName)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "currentShape" -> result.success(currentIconShape())
                        "applyShape" -> {
                            val shape = call.argument<String>("shape") ?: "rounded"
                            result.success(applyIconShape(shape))
                        }
                        else -> result.notImplemented()
                    }
                } catch (t: Throwable) {
                    result.error("icon_failed", t.message, null)
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, browserChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openUrl" -> {
                        val url = call.argument<String>("url").orEmpty()
                        result.success(openInBrowser(url))
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, networkChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "activeNetworkKind" -> result.success(activeNetworkKind())
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, shareChannelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "copyImage" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        if (bytes == null || bytes.isEmpty()) {
                            result.error("copy_image_failed", "图片内容为空", null)
                            return@setMethodCallHandler
                        }
                        val fileName = call.argument<String>("fileName")
                        copyImageToClipboard(bytes, fileName, result)
                    }
                    "shareImage" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        if (bytes == null || bytes.isEmpty()) {
                            result.error("share_image_failed", "图片内容为空", null)
                            return@setMethodCallHandler
                        }
                        val fileName = call.argument<String>("fileName")
                        val text = call.argument<String>("text")
                        shareImageWithSystem(bytes, fileName, text, result)
                    }
                    "copyRgbaImage" -> {
                        val rgba = call.argument<ByteArray>("rgba")
                        val width = call.argument<Int>("width")
                        val height = call.argument<Int>("height")
                        if (rgba == null || rgba.isEmpty() ||
                            width == null || width <= 0 ||
                            height == null || height <= 0
                        ) {
                            result.error("copy_image_failed", "图片内容为空", null)
                            return@setMethodCallHandler
                        }
                        val fileName = call.argument<String>("fileName")
                        val quality = call.argument<Int>("quality") ?: 95
                        copyRgbaImageToClipboard(
                            rgba,
                            width,
                            height,
                            fileName,
                            quality,
                            result,
                        )
                    }
                    "shareRgbaImage" -> {
                        val rgba = call.argument<ByteArray>("rgba")
                        val width = call.argument<Int>("width")
                        val height = call.argument<Int>("height")
                        if (rgba == null || rgba.isEmpty() ||
                            width == null || width <= 0 ||
                            height == null || height <= 0
                        ) {
                            result.error("share_image_failed", "图片内容为空", null)
                            return@setMethodCallHandler
                        }
                        val fileName = call.argument<String>("fileName")
                        val text = call.argument<String>("text")
                        val quality = call.argument<Int>("quality") ?: 95
                        shareRgbaImageWithSystem(
                            rgba,
                            width,
                            height,
                            fileName,
                            text,
                            quality,
                            result,
                        )
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, soundChannelName)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "playRefresh" -> result.success(playRefreshSound())
                        else -> result.notImplemented()
                    }
                } catch (t: Throwable) {
                    result.error("sound_failed", t.message, null)
                }
            }
    }

    /** 后台线程原子落盘，主线程通过 FileProvider content:// URI 写入系统剪贴板。 */
    private fun copyImageToClipboard(
        bytes: ByteArray,
        fileName: String?,
        result: MethodChannel.Result,
    ) {
        val replied = AtomicBoolean(false)
        fun replySuccess(value: Boolean) {
            if (replied.compareAndSet(false, true)) result.success(value)
        }
        fun replyError(message: String) {
            if (replied.compareAndSet(false, true)) {
                result.error("copy_image_failed", message, null)
            }
        }
        shareExecutor.execute {
            try {
                val file = writeSharedImage(bytes, fileName)
                val contentUri = FileProvider.getUriForFile(
                    this,
                    "$packageName.share.fileprovider",
                    file,
                )
                runOnUiThread {
                    if (isFinishing || isDestroyed) {
                        replyError("页面已关闭")
                        return@runOnUiThread
                    }
                    try {
                        val clipboard =
                            getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                        val clip = ClipData.newUri(contentResolver, "微博卡片", contentUri)
                        clipboard.setPrimaryClip(clip)
                    } catch (t: Throwable) {
                        replyError(t.message ?: "复制图片失败")
                        return@runOnUiThread
                    }
                    replySuccess(true)
                }
                scheduleSharedCardsCleanup(file.parentFile, file.name)
            } catch (t: Throwable) {
                runOnUiThread {
                    replyError(t.message ?: "复制图片失败")
                }
            }
        }
    }

    private fun copyRgbaImageToClipboard(
        rgba: ByteArray,
        width: Int,
        height: Int,
        fileName: String?,
        quality: Int,
        result: MethodChannel.Result,
    ) {
        val replied = AtomicBoolean(false)
        fun replySuccess(value: Boolean) {
            if (replied.compareAndSet(false, true)) result.success(value)
        }
        fun replyError(message: String) {
            if (replied.compareAndSet(false, true)) {
                result.error("copy_image_failed", message, null)
            }
        }
        shareExecutor.execute {
            try {
                val file = writeSharedRgbaImage(rgba, width, height, fileName, quality)
                val contentUri = FileProvider.getUriForFile(
                    this,
                    "$packageName.share.fileprovider",
                    file,
                )
                runOnUiThread {
                    if (isFinishing || isDestroyed) {
                        replyError("页面已关闭")
                        return@runOnUiThread
                    }
                    try {
                        val clipboard =
                            getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                        val clip = ClipData.newUri(contentResolver, "微博卡片", contentUri)
                        clipboard.setPrimaryClip(clip)
                    } catch (t: Throwable) {
                        replyError(t.message ?: "复制图片失败")
                        return@runOnUiThread
                    }
                    replySuccess(true)
                }
                scheduleSharedCardsCleanup(file.parentFile, file.name)
            } catch (t: Throwable) {
                runOnUiThread {
                    replyError(t.message ?: "复制图片失败")
                }
            }
        }
    }

    /** 后台线程原子落盘，主线程调起系统分享面板。 */
    private fun shareImageWithSystem(
        bytes: ByteArray,
        fileName: String?,
        text: String?,
        result: MethodChannel.Result,
    ) {
        val replied = AtomicBoolean(false)
        fun replySuccess(value: Boolean) {
            if (replied.compareAndSet(false, true)) result.success(value)
        }
        fun replyError(message: String) {
            if (replied.compareAndSet(false, true)) {
                result.error("share_image_failed", message, null)
            }
        }
        shareExecutor.execute {
            try {
                val file = writeSharedImage(bytes, fileName)
                val contentUri = FileProvider.getUriForFile(
                    this,
                    "$packageName.share.fileprovider",
                    file,
                )
                val mime = mimeOf(file.name)
                runOnUiThread {
                    if (isFinishing || isDestroyed) {
                        replyError("页面已关闭")
                        return@runOnUiThread
                    }
                    try {
                        val sendIntent = Intent(Intent.ACTION_SEND).apply {
                            type = mime
                            putExtra(Intent.EXTRA_STREAM, contentUri)
                            if (!text.isNullOrBlank()) putExtra(Intent.EXTRA_TEXT, text)
                            // clipData 让 Android 10+ 分享面板能直接拿到缩略图预览，
                            // 同时把读权限正确授予目标应用。
                            clipData = ClipData.newUri(contentResolver, "微博卡片", contentUri)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        val chooser = Intent.createChooser(sendIntent, "分享微博卡片").apply {
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        startActivity(chooser)
                    } catch (e: ActivityNotFoundException) {
                        replyError("没有可用的分享应用")
                        return@runOnUiThread
                    } catch (t: Throwable) {
                        replyError(t.message ?: "分享图片失败")
                        return@runOnUiThread
                    }
                    replySuccess(true)
                }
                scheduleSharedCardsCleanup(file.parentFile, file.name)
            } catch (t: Throwable) {
                runOnUiThread {
                    replyError(t.message ?: "分享图片失败")
                }
            }
        }
    }

    private fun shareRgbaImageWithSystem(
        rgba: ByteArray,
        width: Int,
        height: Int,
        fileName: String?,
        text: String?,
        quality: Int,
        result: MethodChannel.Result,
    ) {
        val replied = AtomicBoolean(false)
        fun replySuccess(value: Boolean) {
            if (replied.compareAndSet(false, true)) result.success(value)
        }
        fun replyError(message: String) {
            if (replied.compareAndSet(false, true)) {
                result.error("share_image_failed", message, null)
            }
        }
        shareExecutor.execute {
            try {
                val file = writeSharedRgbaImage(rgba, width, height, fileName, quality)
                val contentUri = FileProvider.getUriForFile(
                    this,
                    "$packageName.share.fileprovider",
                    file,
                )
                val mime = mimeOf(file.name)
                runOnUiThread {
                    if (isFinishing || isDestroyed) {
                        replyError("页面已关闭")
                        return@runOnUiThread
                    }
                    try {
                        val sendIntent = Intent(Intent.ACTION_SEND).apply {
                            type = mime
                            putExtra(Intent.EXTRA_STREAM, contentUri)
                            if (!text.isNullOrBlank()) putExtra(Intent.EXTRA_TEXT, text)
                            // clipData 让 Android 10+ 分享面板能直接拿到缩略图预览，
                            // 同时把读权限正确授予目标应用。
                            clipData = ClipData.newUri(contentResolver, "微博卡片", contentUri)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        val chooser = Intent.createChooser(sendIntent, "分享微博卡片").apply {
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        startActivity(chooser)
                    } catch (e: ActivityNotFoundException) {
                        replyError("没有可用的分享应用")
                        return@runOnUiThread
                    } catch (t: Throwable) {
                        replyError(t.message ?: "分享图片失败")
                        return@runOnUiThread
                    }
                    replySuccess(true)
                }
                scheduleSharedCardsCleanup(file.parentFile, file.name)
            } catch (t: Throwable) {
                runOnUiThread {
                    replyError(t.message ?: "分享图片失败")
                }
            }
        }
    }

    /**
     * 先在暴露目录外写入临时文件再原子改名进入 `cacheDir/shared_cards`，每次分配唯一文件名，
     * 避免连续分享同一条微博时覆写正在被外部应用读取的 URI；清理交给后台队列，不阻塞返回。
     */
    private fun writeSharedImage(bytes: ByteArray, rawName: String?): File =
        writeSharedFile(rawName, "mambo_card.png") { it.write(bytes) }

    private fun writeSharedRgbaImage(
        rgba: ByteArray,
        width: Int,
        height: Int,
        rawName: String?,
        quality: Int,
    ): File {
        val sanitized = sanitizeShareName(rawName, "mambo_card.jpg")
        val stem = sanitized.substringBeforeLast('.', sanitized)
        return writeSharedFile("$stem.jpg", "mambo_card.jpg") { out ->
            encodeRgbaToJpeg(rgba, width, height, quality, out)
        }
    }

    private fun writeSharedFile(
        rawName: String?,
        fallbackName: String,
        writer: (OutputStream) -> Unit,
    ): File {
        val now = System.currentTimeMillis()
        val seq = shareFileSeq.incrementAndGet()
        val sanitized = sanitizeShareName(rawName, fallbackName)
        val dot = sanitized.lastIndexOf('.')
        val stem = if (dot > 0) sanitized.substring(0, dot) else sanitized
        val ext = if (dot > 0) sanitized.substring(dot) else ".png"
        val uniqueName = "${stem}_${now}_$seq$ext"

        val dir = File(cacheDir, "shared_cards")
        if (!dir.exists()) dir.mkdirs()
        val tmp = File(cacheDir, ".mambo_share_${now}_$seq.tmp")
        val target = File(dir, uniqueName)
        try {
            tmp.outputStream().use { writer(it) }
            if (!tmp.renameTo(target)) {
                tmp.copyTo(target, overwrite = true)
                tmp.delete()
            }
        } catch (t: Throwable) {
            if (tmp.exists()) tmp.delete()
            throw t
        }
        return target
    }

    private fun scheduleSharedCardsCleanup(dir: File?, keepName: String) {
        if (dir == null) return
        try {
            shareExecutor.execute { cleanupSharedCards(dir, keepName) }
        } catch (_: Throwable) {
        }
    }

    private fun cleanupSharedCards(dir: File, keepName: String) {
        try {
            val expireBefore = System.currentTimeMillis() - 60L * 60L * 1000L
            val others = dir.listFiles()
                ?.filter { it.isFile && it.name != keepName }
                ?.sortedByDescending { it.lastModified() }
                .orEmpty()
            others.drop(20).filter { it.lastModified() < expireBefore }.forEach { it.delete() }
        } catch (_: Throwable) {
        }
    }

    private fun encodeRgbaToJpeg(
        rgba: ByteArray,
        width: Int,
        height: Int,
        quality: Int,
        out: OutputStream,
    ) {
        val expected = width.toLong() * height.toLong() * 4L
        if (width <= 0 || height <= 0 || rgba.size.toLong() != expected) {
            error("卡片像素尺寸无效")
        }
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        try {
            bitmap.copyPixelsFromBuffer(ByteBuffer.wrap(rgba))
            bitmap.setHasAlpha(false)
            val buffered = BufferedOutputStream(out, 32 * 1024)
            val clampedQuality = quality.coerceIn(70, 100)
            if (!bitmap.compress(Bitmap.CompressFormat.JPEG, clampedQuality, buffered)) {
                error("编码卡片图片失败")
            }
            buffered.flush()
        } finally {
            bitmap.recycle()
        }
    }

    /** 去掉路径分隔符与非法字符，空白回退默认名，并补上合法的图片扩展名。 */
    private fun sanitizeShareName(raw: String?, fallback: String): String {
        val base = (raw ?: "")
            .substringAfterLast('/')
            .substringAfterLast('\\')
            .replace(Regex("[\\\\/:*?\"<>|\\u0000-\\u001f]"), "_")
            .trim()
            .trim('.', ' ')
        val name = if (base.isBlank()) fallback else base
        val ext = name.substringAfterLast('.', "").lowercase()
        val validExts = setOf("png", "jpg", "jpeg", "webp", "gif")
        return if (ext in validExts) name else "$name.png"
    }

    /**
     * 交由系统打开外部链接。
     *
     * 内置浏览器拦下来的地址都会走这里：`http(s)`（顶栏「用浏览器打开」）、
     * `intent://`（解析成真实 Intent）以及安全的第三方 App 自定义协议
     * （百度网盘 `bdnetdisk://`、`mailto:`、`tel:` 等）。
     *
     * 本地敏感协议（`file:` / `content:` / `chrome:` 等）直接拒绝，不让网页把用户
     * 导去读本地文件。部分国内 App 的自定义协议只声明了 DEFAULT 没声明 BROWSABLE，
     * 带 CATEGORY_BROWSABLE 找不到时降级再试一次。
     */
    private fun openInBrowser(url: String): Boolean {
        val trimmed = url.trim()
        if (trimmed.isBlank()) return false
        val parsed = try {
            Uri.parse(trimmed)
        } catch (e: Exception) {
            return false
        }
        val scheme = parsed.scheme?.lowercase() ?: return false
        if (scheme in setOf("file", "content", "javascript", "data", "blob", "about", "chrome")) {
            return false
        }
        return try {
            if (scheme == "intent") {
                val intent = Intent.parseUri(trimmed, Intent.URI_INTENT_SCHEME).apply {
                    addCategory(Intent.CATEGORY_BROWSABLE)
                    // 网页给的 component / selector 一律不认：只让它按 action+data 找应用。
                    component = null
                    selector = null
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                // 别把这条 scheme 又甩回自己。
                if (intent.`package` == packageName) return false
                startActivity(intent)
                return true
            }
            val intent = Intent(Intent.ACTION_VIEW, parsed).apply {
                addCategory(Intent.CATEGORY_BROWSABLE)
                // 从 Activity 起 Intent 本来不需要 NEW_TASK，但部分 ROM 的 chooser 会把
                // 目标放进新任务；显式加上更稳，也不会把当前 WebView 任务带过去。
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            try {
                startActivity(intent)
                true
            } catch (e: ActivityNotFoundException) {
                if (scheme == "http" || scheme == "https") {
                    false
                } else {
                    // 只声明了 DEFAULT 的应用：去掉 BROWSABLE 再来一次。
                    val fallbackIntent = Intent(Intent.ACTION_VIEW, parsed).apply {
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    startActivity(fallbackIntent)
                    true
                }
            }
        } catch (e: ActivityNotFoundException) {
            false
        } catch (e: Throwable) {
            false
        }
    }

    /**
     * 现在生效的形状。两个 alias 在没被改过时都是 COMPONENT_ENABLED_STATE_DEFAULT，
     * 这时按 AndroidManifest 里的默认值算（只有 `.IconRounded` 带 enabled="true"）。
     */
    private fun currentIconShape(): String {
        val pm = packageManager
        fun enabled(suffix: String, manifestDefault: Boolean): Boolean =
            when (pm.getComponentEnabledSetting(ComponentName(this, packageName + suffix))) {
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED -> true
                PackageManager.COMPONENT_ENABLED_STATE_DISABLED -> false
                else -> manifestDefault
            }

        val rounded = enabled(".IconRounded", manifestDefault = true)
        val circle = enabled(".IconCircle", manifestDefault = false)
        return if (circle && !rounded) "circle" else "rounded"
    }

    /**
     * 只留一个 alias 带 MAIN/LAUNCHER，桌面才会只有一枚图标。
     * DONT_KILL_APP：切图标不该把正在用的 App 杀掉（当前任务还挂着被关掉的那个 alias）。
     */
    private fun applyIconShape(shape: String): String {
        val target = if (shape == "circle") "circle" else "rounded"
        val pm = packageManager
        for ((key, suffix) in iconAliases) {
            val component = ComponentName(this, packageName + suffix)
            val wantEnabled = key == target
            val want = if (wantEnabled) {
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED
            } else {
                PackageManager.COMPONENT_ENABLED_STATE_DISABLED
            }
            val current = pm.getComponentEnabledSetting(component)
            if (current == want) continue
            // 首次安装时是 DEFAULT：默认启用的那个不用动，省得无谓地惊动桌面。
            if (current == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT &&
                wantEnabled == (key == "rounded")
            ) {
                continue
            }
            pm.setComponentEnabledSetting(component, want, PackageManager.DONT_KILL_APP)
        }
        return target
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != storageRequestCode) return
        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        val save = pendingSave
        val failure = pendingSaveFailure
        pendingSave = null
        pendingSaveFailure = null
        if (granted) save?.invoke() else failure?.invoke("没有存储权限，无法保存到相册")
    }

    /** 后台线程写相册，结果回到主线程再交给 Flutter。 */
    private fun saveToGallery(result: MethodChannel.Result, write: () -> String) {
        withStoragePermission(
            onGranted = {
                try {
                    mediaExecutor.execute {
                        try {
                            val uri = write()
                            runOnUiThread { result.success(uri) }
                        } catch (t: Throwable) {
                            runOnUiThread {
                                result.error("save_failed", t.message ?: "保存失败", null)
                            }
                        }
                    }
                } catch (t: Throwable) {
                    result.error("save_failed", t.message ?: "页面已关闭", null)
                }
            },
            onDenied = { message -> result.error("save_failed", message, null) },
        )
    }

    private fun withStoragePermission(onGranted: () -> Unit, onDenied: (String) -> Unit) {
        val granted = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q ||
            checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) ==
            PackageManager.PERMISSION_GRANTED
        if (granted) {
            onGranted()
            return
        }
        pendingSave = onGranted
        pendingSaveFailure = onDenied
        requestPermissions(
            arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
            storageRequestCode,
        )
    }

    private fun insertImage(bytes: ByteArray, name: String): String {
        val resolver = contentResolver
        val now = System.currentTimeMillis()
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, name)
            put(MediaStore.Images.Media.MIME_TYPE, mimeOf(name))
            put(MediaStore.Images.Media.DATE_TAKEN, now)
            put(MediaStore.Images.Media.DATE_MODIFIED, now / 1000)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(
                    MediaStore.Images.Media.RELATIVE_PATH,
                    Environment.DIRECTORY_PICTURES + "/Mambo",
                )
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
        }
        val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
            ?: error("无法创建相册文件")
        try {
            resolver.openOutputStream(uri)?.use { it.write(bytes) }
                ?: error("无法写入相册文件")
        } catch (t: Throwable) {
            resolver.delete(uri, null, null)
            throw t
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            values.clear()
            values.put(MediaStore.Images.Media.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
        }
        return uri.toString()
    }

    private fun insertRgbaImage(
        rgba: ByteArray,
        width: Int,
        height: Int,
        name: String,
        quality: Int,
    ): String {
        val resolver = contentResolver
        val lowerName = name.lowercase()
        val finalName = if (lowerName.endsWith(".jpg") || lowerName.endsWith(".jpeg")) {
            name
        } else {
            "$name.jpg"
        }
        val now = System.currentTimeMillis()
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, finalName)
            put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
            put(MediaStore.Images.Media.DATE_TAKEN, now)
            put(MediaStore.Images.Media.DATE_MODIFIED, now / 1000)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(
                    MediaStore.Images.Media.RELATIVE_PATH,
                    Environment.DIRECTORY_PICTURES + "/Mambo",
                )
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
        }
        val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
            ?: error("无法创建相册文件")
        try {
            resolver.openOutputStream(uri)?.use { out ->
                encodeRgbaToJpeg(rgba, width, height, quality, out)
            } ?: error("无法写入相册文件")
        } catch (t: Throwable) {
            resolver.delete(uri, null, null)
            throw t
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            values.clear()
            values.put(MediaStore.Images.Media.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
        }
        return uri.toString()
    }

    private fun insertLivePhoto(imageBytes: ByteArray, videoFile: File, name: String): String {
        if (!videoFile.isFile || videoFile.length() <= 0L) error("实况视频文件为空")
        val resolver = contentResolver
        val finalName = if (name.lowercase().endsWith(".jpg") || name.lowercase().endsWith(".jpeg")) {
            name
        } else {
            "$name.jpg"
        }
        val now = System.currentTimeMillis()
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, finalName)
            put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
            // 拍摄时间与修改时间一起写：相册按它们分组排序，缺了会掉到最前面或归到"其它"。
            put(MediaStore.Images.Media.DATE_TAKEN, now)
            put(MediaStore.Images.Media.DATE_MODIFIED, now / 1000)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(
                    MediaStore.Images.Media.RELATIVE_PATH,
                    Environment.DIRECTORY_PICTURES + "/Mambo",
                )
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
        }
        val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
            ?: error("无法创建相册文件")
        try {
            resolver.openOutputStream(uri)?.use { out ->
                MotionPhotoPacker.pack(imageBytes, videoFile, cacheDir, out)
            } ?: error("无法写入相册文件")
        } catch (t: Throwable) {
            resolver.delete(uri, null, null)
            throw t
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            values.clear()
            values.put(MediaStore.Images.Media.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
        }
        return uri.toString()
    }

    private fun insertVideo(source: File, name: String, mime: String): String {
        if (!source.isFile || source.length() <= 0L) error("视频文件为空")
        val (readyFile, shouldDelete) = if (name.lowercase().endsWith(".mov") ||
            mime.equals("video/quicktime", ignoreCase = true)
        ) {
            MotionPhotoPacker.ensureMp4(source, cacheDir)
        } else {
            source to false
        }
        val finalName = if (shouldDelete) {
            name.replace(Regex("\\.mov$", RegexOption.IGNORE_CASE), ".mp4")
        } else {
            name
        }
        val finalMime = if (shouldDelete) "video/mp4" else mime
        val resolver = contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Video.Media.DISPLAY_NAME, finalName)
            put(MediaStore.Video.Media.MIME_TYPE, finalMime)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(
                    MediaStore.Video.Media.RELATIVE_PATH,
                    Environment.DIRECTORY_MOVIES + "/Mambo",
                )
                put(MediaStore.Video.Media.IS_PENDING, 1)
            }
        }
        val uri = resolver.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values)
            ?: error("无法创建相册文件")
        try {
            resolver.openOutputStream(uri)?.use { out ->
                readyFile.inputStream().use { input -> input.copyTo(out) }
            } ?: error("无法写入相册文件")
        } catch (t: Throwable) {
            resolver.delete(uri, null, null)
            throw t
        } finally {
            if (shouldDelete && readyFile.exists()) readyFile.delete()
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            values.clear()
            values.put(MediaStore.Video.Media.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
        }
        return uri.toString()
    }

    private fun activeNetworkKind(): String {
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: return "unknown"
        val network = cm.activeNetwork ?: return "unknown"
        val caps = cm.getNetworkCapabilities(network) ?: return "unknown"
        return when {
            caps.hasCapability(NetworkCapabilities.TRANSPORT_WIFI) ||
                caps.hasCapability(NetworkCapabilities.TRANSPORT_ETHERNET) -> "wifi"
            caps.hasCapability(NetworkCapabilities.TRANSPORT_CELLULAR) -> "mobile"
            cm.isActiveNetworkMetered -> "mobile"
            else -> "wifi"
        }
    }

    private fun defaultName(ext: String): String =
        "mambo_${System.currentTimeMillis()}.$ext"

    private fun mimeOf(name: String): String = when (name.substringAfterLast('.', "").lowercase()) {
        "png" -> "image/png"
        "gif" -> "image/gif"
        "webp" -> "image/webp"
        else -> "image/jpeg"
    }

    private fun parseHeader(header: String): List<String> =
        header.split(';').map { it.trim() }.filter { it.contains('=') }

    private fun readCookies(): Map<String, String> {
        val manager = CookieManager.getInstance()
        manager.setAcceptCookie(true)
        val out = LinkedHashMap<String, String>()
        for ((url, domain) in cookieUrls) {
            val lines = parseHeader(manager.getCookie(url).orEmpty())
            if (lines.isNotEmpty()) out[domain] = lines.joinToString("\n")
        }
        return out
    }

    private fun clearCookies(onComplete: () -> Unit) {
        val manager = CookieManager.getInstance()
        manager.removeAllCookies {
            manager.flush()
            runOnUiThread { onComplete() }
        }
    }

    private fun replaceCookies(cookies: Map<String, String>, onComplete: () -> Unit) {
        val manager = CookieManager.getInstance()
        manager.removeAllCookies {
            if (cookies.isNotEmpty()) {
                plant(cookies)
            } else {
                manager.flush()
            }
            runOnUiThread { onComplete() }
        }
    }

    private fun cookieTargetUrl(domain: String): String {
        val trimmed = domain.trim()
        if (trimmed.startsWith("http://") || trimmed.startsWith("https://")) {
            return trimmed
        }
        val host = trimmed.trimStart('.')
        return if (host.isEmpty()) "https://m.weibo.cn" else "https://$host"
    }

    private fun formatCookieLine(domain: String, line: String): String {
        val trimmed = line.trim()
        val lower = trimmed.lowercase()
        val sb = StringBuilder(trimmed)
        if (!lower.contains("; domain=") && !lower.contains(";domain=")) {
            val cleanDomain = domain.trim()
            if (cleanDomain.startsWith('.')) {
                sb.append("; Domain=").append(cleanDomain)
            }
        }
        if (!lower.contains("; path=") && !lower.contains(";path=")) {
            sb.append("; Path=/")
        }
        return sb.toString()
    }

    private fun plant(cookies: Map<String, String>) {
        if (cookies.isEmpty()) return
        val manager = CookieManager.getInstance()
        manager.setAcceptCookie(true)
        for ((domain, value) in cookies) {
            val url = cookieTargetUrl(domain)
            val lines = value.split('\n').filter { it.isNotBlank() }
            if (lines.isEmpty()) {
                if (value.isNotBlank()) {
                    manager.setCookie(url, formatCookieLine(domain, value))
                }
            } else {
                for (line in lines) {
                    manager.setCookie(url, formatCookieLine(domain, line))
                }
            }
        }
        manager.flush()
    }
}
