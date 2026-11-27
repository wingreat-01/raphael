package com.raphael.raphael

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.Manifest
import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.graphics.drawable.GradientDrawable
import android.text.TextUtils
import android.widget.TextView
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.RadialGradient
import android.graphics.Shader
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewConfiguration
import android.view.WindowManager
import android.view.animation.AccelerateDecelerateInterpolator
import android.view.animation.DecelerateInterpolator
import android.util.Log
import android.view.HapticFeedbackConstants
import android.widget.ImageView
import android.widget.Toast
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.random.Random

/**
 * Floating RAPHAEL orb drawn over other apps ("Display over other apps").
 *
 * Runs as a foreground service with a permanent notification, as Android
 * requires for a window that outlives the activity. The orb is hidden while
 * RAPHAEL itself is on screen. Tap: opens RAPHAEL in voice mode. Drag: move;
 * it snaps to the nearest screen edge, or, with "wander" on, it drifts slowly
 * to random spots and rests between moves. The notification has a Hide action.
 *
 * Hold the orb to talk without opening RAPHAEL: the touch is passed to the
 * app (listening, the AI and the voice all run there); this service only
 * shows the orb's state and a caption. It declares microphone use so the
 * app may listen while it is in the background.
 */
class BubbleService : Service() {
    companion object {
        const val ACTION_SHOW = "com.raphael.raphael.bubble.SHOW"
        const val ACTION_HIDE = "com.raphael.raphael.bubble.HIDE"
        const val ACTION_STOP = "com.raphael.raphael.bubble.STOP"
        const val EXTRA_OPEN_VOICE = "raphael.openVoice"
        const val EXTRA_WANDER = "raphael.wander"
        const val EXTRA_FRAMES = "raphael.frames"
        const val EXTRA_IDLE = "raphael.frames.idle"
        const val EXTRA_LISTEN = "raphael.frames.listen"
        const val EXTRA_FPS = "raphael.frames.fps"
        const val EXTRA_THINK = "raphael.frames.think"
        const val EXTRA_SPEAK = "raphael.frames.speak"

        /** The running service, for state updates from the app. */
        @Volatile
        var instance: BubbleService? = null
            private set

        /** Sends "press" / "release" to RAPHAEL (null when it is not running). */
        var events: ((String) -> Unit)? = null
        private const val CHANNEL = "raphael_bubble"
        private const val NOTIFICATION_ID = 7031

        @Volatile
        var running = false
            private set

        fun canDraw(context: Context): Boolean =
            Build.VERSION.SDK_INT < Build.VERSION_CODES.M || Settings.canDrawOverlays(context)
    }

    private lateinit var windowManager: WindowManager
    private var orb: ImageView? = null
    private var params: WindowManager.LayoutParams? = null
    private val handler = Handler(Looper.getMainLooper())
    private var wander = false
    private var mover: ValueAnimator? = null
    private var glow: View? = null
    private var glowParams: WindowManager.LayoutParams? = null
    private var pulse: ValueAnimator? = null

    // The living avatar: frames rendered by RAPHAEL from its real avatar.
    private var framesDir: String? = null
    private var idleFrames: List<Bitmap> = emptyList()
    private var listenFrames: List<Bitmap> = emptyList()
    private var thinkFrames: List<Bitmap> = emptyList()
    private var speakFrames: List<Bitmap> = emptyList()

    // A hold-to-talk turn: orb look and caption.
    private var mode = "idle"
    private var session = false
    private var caption: TextView? = null
    private var captionParams: WindowManager.LayoutParams? = null
    private var frameMs = 66L
    private var frame = 0
    private var held = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        windowManager = getSystemService(WINDOW_SERVICE) as WindowManager
        startInForeground()
        running = true
        instance = this
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        intent?.getStringExtra(EXTRA_FRAMES)?.let {
            loadFrames(
                it, intent.getIntExtra(EXTRA_IDLE, 0),
                intent.getIntExtra(EXTRA_LISTEN, 0), intent.getIntExtra(EXTRA_FPS, 15),
                intent.getIntExtra(EXTRA_THINK, 0), intent.getIntExtra(EXTRA_SPEAK, 0)
            )
        }
        if (intent?.hasExtra(EXTRA_WANDER) == true) {
            val w = intent.getBooleanExtra(EXTRA_WANDER, false)
            if (w != wander) {
                wander = w
                if (w) scheduleWander(1_000) else stopWander()
            }
        }
        when (intent?.action) {
            ACTION_STOP -> {
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_HIDE -> removeOrb()
            else -> showOrb() // ACTION_SHOW, or restart after the process died
        }
        return START_STICKY
    }

    override fun onDestroy() {
        removeOrb()
        running = false
        if (instance === this) instance = null
        super.onDestroy()
    }

    private fun startInForeground() {
        val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            nm.createNotificationChannel(
                NotificationChannel(CHANNEL, "Floating bubble", NotificationManager.IMPORTANCE_MIN).apply {
                    description = "Shown while the RAPHAEL bubble is enabled."
                    setShowBadge(false)
                }
            )
        }
        val immutable = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
        val open = PendingIntent.getActivity(
            this, 1, openVoiceIntent(), PendingIntent.FLAG_UPDATE_CURRENT or immutable
        )
        val stop = PendingIntent.getService(
            this, 2, Intent(this, BubbleService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_UPDATE_CURRENT or immutable
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this).setPriority(Notification.PRIORITY_MIN)
        }
        val notification = builder
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("RAPHAEL bubble is on")
            .setContentText("Hold the orb to talk. Tap it to open RAPHAEL.")
            .setContentIntent(open)
            .setOngoing(true)
            .addAction(Notification.Action.Builder(null, "Hide bubble", stop).build())
            .build()
        // Microphone use lets RAPHAEL listen while it is in the background
        // (hold to talk). Only when the user already allowed the microphone.
        val mic = Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
            checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val special = ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
            try {
                startForeground(NOTIFICATION_ID, notification,
                    if (mic) special or ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE else special)
            } catch (e: Exception) {
                startForeground(NOTIFICATION_ID, notification, special)
            }
        } else if (mic) {
            try {
                startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
            } catch (e: Exception) {
                startForeground(NOTIFICATION_ID, notification)
            }
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun openVoiceIntent() = Intent(this, MainActivity::class.java).apply {
        action = Intent.ACTION_MAIN
        putExtra(EXTRA_OPEN_VOICE, true)
        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
    }

    @SuppressLint("ClickableViewAccessibility")
    private fun showOrb() {
        if (orb != null || !canDraw(this)) return
        val density = resources.displayMetrics.density
        val size = (64 * density).toInt()
        val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        } else {
            @Suppress("DEPRECATION")
            WindowManager.LayoutParams.TYPE_PHONE
        }
        val p = WindowManager.LayoutParams(
            size, size, type,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = resources.displayMetrics.widthPixels - size
            y = resources.displayMetrics.heightPixels / 3
        }
        val view = ImageView(this).apply {
            setImageResource(R.mipmap.ic_launcher)
            contentDescription = "Talk to RAPHAEL"
            scaleType = ImageView.ScaleType.FIT_CENTER
            elevation = 8 * density
        }
        val slop = ViewConfiguration.get(this).scaledTouchSlop
        var downX = 0f
        var downY = 0f
        var startX = 0
        var startY = 0
        var dragging = false
        var opened = false
        var pressed = false
        // Hold (without dragging) = talk: RAPHAEL listens while it stays in
        // the background. Without the app running, opens voice mode instead.
        val holdToTalk = Runnable {
            if (!dragging && orb != null) {
                view.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
                val send = events
                if (send != null) {
                    pressed = true
                    send("press")
                } else {
                    opened = true
                    openVoice()
                }
            }
        }
        view.setOnTouchListener { v, e ->
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    held = true // "Listening" look while touched
                    downX = e.rawX; downY = e.rawY
                    startX = p.x; startY = p.y
                    dragging = false
                    opened = false
                    pressed = false
                    stopWander()
                    handler.postDelayed(holdToTalk, 450)
                    v.animate().scaleX(0.9f).scaleY(0.9f).setDuration(80).start()
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = e.rawX - downX
                    val dy = e.rawY - downY
                    if (!pressed && !dragging && (abs(dx) > slop || abs(dy) > slop)) {
                        dragging = true
                        handler.removeCallbacks(holdToTalk)
                    }
                    if (dragging && !pressed) {
                        p.x = startX + dx.toInt()
                        p.y = startY + dy.toInt()
                        place(v, p)
                    }
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    held = false
                    handler.removeCallbacks(holdToTalk)
                    v.animate().scaleX(1f).scaleY(1f).setDuration(80).start()
                    if (pressed) {
                        pressed = false
                        events?.invoke("release")
                    } else if (dragging) {
                        // Wandering: stay where dropped for a while, then drift on.
                        if (wander) scheduleWander(10_000) else snapToEdge(v, p)
                    } else if (e.actionMasked == MotionEvent.ACTION_UP && !opened) {
                        v.performClick()
                        openVoice()
                    }
                    // Hidden when RAPHAEL opens; otherwise carry on drifting.
                    if (!dragging && !session) scheduleWander(4_000)
                }
            }
            true
        }
        addGlow(p, type) // under the orb: added first
        windowManager.addView(view, p)
        orb = view
        params = p
        scheduleWander(2_000)
        startFrames()
    }

    // ------------------------------------------------------------ living avatar

    /** Loads the avatar frames RAPHAEL rendered (off the main thread). */
    private fun loadFrames(dir: String, idle: Int, listen: Int, fps: Int, think: Int, speak: Int) {
        if (dir == framesDir) return
        framesDir = dir
        Thread {
            fun load(name: String, n: Int) = (0 until n).mapNotNull {
                runCatching { BitmapFactory.decodeFile("$dir/${name}_$it.png") }.getOrNull()
            }
            val a = load("idle", idle)
            val b = load("listening", listen)
            val c = load("thinking", think)
            val s = load("speaking", speak)
            handler.post {
                if (framesDir != dir || a.isEmpty()) return@post
                idleFrames = a
                listenFrames = b.ifEmpty { a }
                thinkFrames = c.ifEmpty { a }
                speakFrames = s.ifEmpty { a }
                frameMs = (1000L / fps.coerceIn(5, 30))
                startFrames()
            }
        }.start()
    }

    private val frameStep = Runnable { nextFrame() }

    private fun startFrames() {
        handler.removeCallbacks(frameStep)
        if (orb != null && idleFrames.isNotEmpty()) handler.post(frameStep)
    }

    private fun nextFrame() {
        val v = orb ?: return
        val power = getSystemService(POWER_SERVICE) as PowerManager
        if (!power.isInteractive) {
            handler.postDelayed(frameStep, 1_000) // screen off: no drawing
            return
        }
        val frames = when {
            held || mode == "listening" -> listenFrames
            mode == "thinking" -> thinkFrames
            mode == "speaking" -> speakFrames
            else -> idleFrames
        }.ifEmpty { idleFrames }
        if (frames.isEmpty()) return
        frame = (frame + 1) % frames.size
        v.setImageBitmap(frames[frame])
        handler.postDelayed(frameStep, frameMs)
    }

    // ------------------------------------------------------------ wandering

    /** Glides to a random spot, rests 3–8 s, repeats. Pauses with the screen off. */
    private fun scheduleWander(delayMs: Long) {
        handler.removeCallbacks(wanderStep)
        if (wander && orb != null) handler.postDelayed(wanderStep, delayMs)
    }

    private fun stopWander() {
        handler.removeCallbacks(wanderStep)
        mover?.cancel()
        mover = null
    }

    private val wanderStep = Runnable { wanderOnce() }

    private fun wanderOnce() {
        val v = orb ?: return
        val p = params ?: return
        if (!wander) return
        val power = getSystemService(POWER_SERVICE) as PowerManager
        if (!power.isInteractive) {
            scheduleWander(10_000)
            return
        }
        val dm = resources.displayMetrics
        val density = dm.density
        val size = v.width.takeIf { it > 0 } ?: (56 * density).toInt()
        // Keep clear of the status bar and the navigation bar.
        val top = (48 * density).toInt()
        val bottom = (dm.heightPixels - size - 96 * density).toInt().coerceAtLeast(top + 1)
        val right = (dm.widthPixels - size).coerceAtLeast(1)
        val toX = Random.nextInt(0, right + 1)
        val toY = Random.nextInt(top, bottom + 1)
        val fromX = p.x
        val fromY = p.y
        // About 90 dp per second: a calm drift, not a dash.
        val dist = hypot((toX - fromX).toDouble(), (toY - fromY).toDouble()) / density
        mover = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = (dist / 90 * 1000).toLong().coerceIn(1500, 6000)
            interpolator = AccelerateDecelerateInterpolator()
            addUpdateListener {
                if (orb == null) return@addUpdateListener
                val f = it.animatedValue as Float
                p.x = (fromX + (toX - fromX) * f).toInt()
                p.y = (fromY + (toY - fromY) * f).toInt()
                place(v, p)
            }
            addListener(object : AnimatorListenerAdapter() {
                private var cancelled = false
                override fun onAnimationCancel(animation: Animator) { cancelled = true }
                override fun onAnimationEnd(animation: Animator) {
                    if (!cancelled) scheduleWander(Random.nextLong(3_000, 8_000))
                }
            })
            start()
        }
    }

    private fun snapToEdge(v: View, p: WindowManager.LayoutParams) {
        val width = resources.displayMetrics.widthPixels
        val target = if (p.x + v.width / 2 < width / 2) 0 else width - v.width
        ValueAnimator.ofInt(p.x, target).apply {
            duration = 180
            interpolator = DecelerateInterpolator()
            addUpdateListener {
                if (orb == null) return@addUpdateListener
                p.x = it.animatedValue as Int
                place(v, p)
            }
            start()
        }
    }

    private fun removeOrb() {
        removeCaption()
        handler.removeCallbacks(launchCheck)
        handler.removeCallbacks(frameStep)
        stopWander()
        removeGlow()
        orb?.let { runCatching { windowManager.removeView(it) } }
        orb = null
        params = null
    }

    // ------------------------------------------------------------ gold aura

    /** Moves the orb and keeps the aura centred on it. */
    private fun place(v: View, p: WindowManager.LayoutParams) {
        runCatching { windowManager.updateViewLayout(v, p) }
        val g = glow ?: return
        val gp = glowParams ?: return
        gp.x = p.x - (gp.width - p.width) / 2
        gp.y = p.y - (gp.height - p.height) / 2
        runCatching { windowManager.updateViewLayout(g, gp) }
        caption?.let {
            positionCaption()
            runCatching { windowManager.updateViewLayout(it, captionParams) }
        }
    }

    /** A soft gold halo in its own window that ignores touches. */
    private fun addGlow(orbParams: WindowManager.LayoutParams, type: Int) {
        val density = resources.displayMetrics.density
        val size = (orbParams.width + 2 * 26 * density).toInt()
        val gp = WindowManager.LayoutParams(
            size, size, type,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            x = orbParams.x - (size - orbParams.width) / 2
            y = orbParams.y - (size - orbParams.height) / 2
        }
        val view = GlowView(this)
        runCatching { windowManager.addView(view, gp) }.onFailure { return }
        glow = view
        glowParams = gp
        // Slow "breathing": brighter and wider, then softer.
        pulse = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 2400
            repeatMode = ValueAnimator.REVERSE
            repeatCount = ValueAnimator.INFINITE
            interpolator = AccelerateDecelerateInterpolator()
            addUpdateListener {
                val f = it.animatedValue as Float
                view.alpha = 0.55f + 0.45f * f
                view.scaleX = 0.86f + 0.14f * f
                view.scaleY = view.scaleX
            }
            start()
        }
    }

    private fun removeGlow() {
        pulse?.cancel()
        pulse = null
        glow?.let { runCatching { windowManager.removeView(it) } }
        glow = null
        glowParams = null
    }

    /** Radial gold gradient: bright near the orb, fading to nothing. */
    private class GlowView(context: Context) : View(context) {
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
            paint.shader = RadialGradient(
                w / 2f, h / 2f, w / 2f,
                intArrayOf(
                    0xFFFFE9A8.toInt(), 0xCCFFC447.toInt(), 0x66FFB300.toInt(), 0x00FFB300
                ),
                floatArrayOf(0f, 0.42f, 0.68f, 1f),
                Shader.TileMode.CLAMP
            )
        }
        override fun onDraw(canvas: Canvas) {
            canvas.drawCircle(width / 2f, height / 2f, width / 2f, paint)
        }
    }


    // ------------------------------------------------------------ opening

    /**
     * Brings RAPHAEL forward in voice mode, listening. Some phones (vivo,
     * Xiaomi, Oppo) silently block apps from opening from the background
     * unless the user allows it; when RAPHAEL has not appeared shortly
     * after, say so instead of failing quietly.
     */
    private fun openVoice() {
        try {
            startActivity(openVoiceIntent())
            Log.i("RaphaelBubble", "open voice requested")
        } catch (e: Exception) {
            Log.w("RaphaelBubble", "open voice failed", e)
        }
        handler.removeCallbacks(launchCheck)
        handler.postDelayed(launchCheck, 2_500)
    }

    /** Still showing = RAPHAEL did not open (it hides the orb when it does). */
    private val launchCheck = Runnable {
        if (orb != null) {
            Log.w("RaphaelBubble", "RAPHAEL did not open: background start blocked?")
            Toast.makeText(
                this,
                "Your phone blocked RAPHAEL from opening. Allow \"Display pop-up windows " +
                    "while running in background\" for RAPHAEL in its app permissions.",
                Toast.LENGTH_LONG
            ).show()
        }
    }

    // ------------------------------------------------------------ hold to talk

    /** RAPHAEL reports a bubble turn: listening, thinking, speaking, idle, error, done, open. */
    fun onState(phase: String, text: String, linger: Long) {
        handler.post {
            when (phase) {
                "open" -> openVoice()
                "done" -> {
                    session = false
                    mode = "idle"
                    showCaption(text, false)
                    val wait = if (linger > 0) linger else 5_000L
                    handler.removeCallbacks(hideCaption)
                    handler.postDelayed(hideCaption, wait)
                    scheduleWander(wait + 2_000)
                }
                else -> {
                    session = true
                    mode = phase
                    stopWander()
                    handler.removeCallbacks(hideCaption)
                    showCaption(text, phase == "error")
                }
            }
        }
    }

    private val hideCaption = Runnable { removeCaption() }

    /** A small gold caption beside the orb (ignores touches). */
    private fun showCaption(text: String, error: Boolean) {
        val o = params ?: return
        if (text.isBlank()) {
            removeCaption()
            return
        }
        val d = resources.displayMetrics.density
        val tv = caption ?: TextView(this).apply {
            setPadding((12 * d).toInt(), (8 * d).toInt(), (12 * d).toInt(), (8 * d).toInt())
            textSize = 14f
            maxWidth = (260 * d).toInt()
            maxLines = 6
            ellipsize = TextUtils.TruncateAt.END
            background = GradientDrawable().apply {
                cornerRadius = 14 * d
                setColor(0xEE0B1220.toInt())
                setStroke(d.toInt().coerceAtLeast(1), 0xAAFFC447.toInt())
            }
        }
        tv.setTextColor(if (error) 0xFFFF8A80.toInt() else 0xFFFFE9A8.toInt())
        tv.text = text
        if (caption == null) {
            val cp = WindowManager.LayoutParams(
                WindowManager.LayoutParams.WRAP_CONTENT, WindowManager.LayoutParams.WRAP_CONTENT, o.type,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                    WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                    WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
                PixelFormat.TRANSLUCENT
            ).apply { gravity = Gravity.TOP or Gravity.START }
            caption = tv
            captionParams = cp
            positionCaption()
            runCatching { windowManager.addView(tv, cp) }.onFailure {
                caption = null
                captionParams = null
            }
        } else {
            positionCaption()
            runCatching { windowManager.updateViewLayout(tv, captionParams) }
        }
    }

    /** Above the orb when there is room, otherwise below; kept on screen. */
    private fun positionCaption() {
        val tv = caption ?: return
        val cp = captionParams ?: return
        val o = params ?: return
        val dm = resources.displayMetrics
        val d = dm.density
        tv.measure(
            View.MeasureSpec.makeMeasureSpec((260 * d).toInt(), View.MeasureSpec.AT_MOST),
            View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED)
        )
        val w = tv.measuredWidth
        val h = tv.measuredHeight
        val margin = (8 * d).toInt()
        cp.x = (o.x + o.width / 2 - w / 2).coerceIn(margin, (dm.widthPixels - w - margin).coerceAtLeast(margin))
        val gap = (14 * d).toInt()
        cp.y = if (o.y - h - gap > 48 * d) o.y - h - gap else o.y + o.height + gap
    }

    private fun removeCaption() {
        handler.removeCallbacks(hideCaption)
        caption?.let { runCatching { windowManager.removeView(it) } }
        caption = null
        captionParams = null
    }
}
