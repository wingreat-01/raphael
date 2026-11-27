package com.raphael.raphael

import android.app.Notification
import android.app.RemoteInput
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification

/**
 * Reads message-like notifications (Messenger, Gmail, SMS, WhatsApp, …) when
 * the user allows "Notification access" for RAPHAEL, and replies through a
 * notification's own Reply action. Nothing is stored: RAPHAEL asks for the
 * notifications that are showing right now.
 */
class RaphaelNotificationListener : NotificationListenerService() {
    companion object {
        @Volatile
        var instance: RaphaelNotificationListener? = null
            private set

        /** Apps whose notifications count as messages even without a category. */
        private val messagingApps = setOf(
            "com.facebook.orca",              // Messenger
            "com.facebook.mlite",             // Messenger Lite
            "com.google.android.gm",          // Gmail
            "com.google.android.apps.messaging", // Google Messages
            "com.samsung.android.messaging",
            "com.android.mms",
            "com.vivo.message",               // vivo Messages
            "com.whatsapp",
            "com.whatsapp.w4b",
            "org.telegram.messenger",
            "com.viber.voip",
            "com.instagram.android",
            "com.microsoft.office.outlook",
            "com.discord",
            "jp.naver.line.android",
        )

        fun isAllowed(context: Context): Boolean {
            val flat = Settings.Secure.getString(context.contentResolver, "enabled_notification_listeners") ?: return false
            val me = ComponentName(context, RaphaelNotificationListener::class.java).flattenToString()
            return flat.split(":").any { it == me || it.startsWith("${context.packageName}/") }
        }
    }

    override fun onListenerConnected() {
        instance = this
    }

    override fun onListenerDisconnected() {
        instance = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            requestRebind(ComponentName(this, RaphaelNotificationListener::class.java))
        }
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        super.onDestroy()
    }

    /** Message notifications showing now, newest first. */
    fun messages(): List<Map<String, Any?>> {
        val active = try {
            activeNotifications ?: emptyArray()
        } catch (e: SecurityException) {
            emptyArray()
        }
        val pm = packageManager
        return active
            .filter { isMessage(it) }
            .sortedByDescending { it.postTime }
            .take(30)
            .map { sbn ->
                val n = sbn.notification
                val extras = n.extras
                val label = try {
                    pm.getApplicationLabel(pm.getApplicationInfo(sbn.packageName, 0)).toString()
                } catch (e: Exception) {
                    sbn.packageName
                }
                mapOf(
                    "key" to sbn.key,
                    "package" to sbn.packageName,
                    "app" to label,
                    "title" to (extras.getCharSequence(Notification.EXTRA_CONVERSATION_TITLE)
                        ?: extras.getCharSequence(Notification.EXTRA_TITLE))?.toString(),
                    "text" to textOf(extras),
                    "time" to sbn.postTime,
                    "canReply" to (replyAction(n) != null),
                )
            }
    }

    private fun isMessage(sbn: StatusBarNotification): Boolean {
        val n = sbn.notification
        if (sbn.packageName == packageName) return false
        if (n.flags and Notification.FLAG_GROUP_SUMMARY != 0) return false
        if (n.flags and Notification.FLAG_ONGOING_EVENT != 0) return false
        val category = n.category
        return category == Notification.CATEGORY_MESSAGE ||
            category == Notification.CATEGORY_EMAIL ||
            sbn.packageName in messagingApps ||
            n.extras.containsKey(Notification.EXTRA_MESSAGES)
    }

    /** The visible text: chat messages ("Ana: hi"), inbox lines or body. */
    private fun textOf(extras: Bundle): String {
        @Suppress("DEPRECATION")
        val messages = extras.getParcelableArray(Notification.EXTRA_MESSAGES)
        if (!messages.isNullOrEmpty()) {
            return messages.takeLast(6).mapNotNull { p ->
                val b = p as? Bundle ?: return@mapNotNull null
                val text = b.getCharSequence("text")?.toString() ?: return@mapNotNull null
                val sender = b.getCharSequence("sender")?.toString()
                if (sender.isNullOrBlank()) text else "$sender: $text"
            }.joinToString("\n")
        }
        val lines = extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES)
        if (!lines.isNullOrEmpty()) return lines.take(6).joinToString("\n")
        return (extras.getCharSequence(Notification.EXTRA_BIG_TEXT)
            ?: extras.getCharSequence(Notification.EXTRA_TEXT))?.toString() ?: ""
    }

    private fun replyAction(n: Notification): Notification.Action? =
        n.actions?.firstOrNull { a -> a.remoteInputs?.any { it.allowFreeFormInput } == true }

    /** Sends [text] through the notification's Reply action. */
    fun reply(key: String, text: String): Boolean {
        val sbn = activeNotifications?.firstOrNull { it.key == key } ?: return false
        val action = replyAction(sbn.notification) ?: return false
        val inputs = action.remoteInputs ?: return false
        val intent = Intent()
        val results = Bundle()
        for (input in inputs) results.putCharSequence(input.resultKey, text)
        RemoteInput.addResultsToIntent(inputs, intent, results)
        return try {
            action.actionIntent.send(this, 0, intent)
            true
        } catch (e: Exception) {
            false
        }
    }
}
