package com.raphael.raphael

import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.provider.CalendarContract
import java.util.TimeZone

/**
 * The phone's calendars (Google Calendar and others synced to the phone),
 * through Android's calendar provider. Needs READ_CALENDAR / WRITE_CALENDAR.
 */
object PhoneCalendar {
    /** Event occurrences (recurring events expanded) between two times. */
    fun events(context: Context, startMs: Long, endMs: Long): List<Map<String, Any?>> {
        val uri = CalendarContract.Instances.CONTENT_URI.buildUpon().also {
            ContentUris.appendId(it, startMs)
            ContentUris.appendId(it, endMs)
        }.build()
        val projection = arrayOf(
            CalendarContract.Instances.EVENT_ID,
            CalendarContract.Instances.TITLE,
            CalendarContract.Instances.BEGIN,
            CalendarContract.Instances.END,
            CalendarContract.Instances.ALL_DAY,
            CalendarContract.Instances.EVENT_LOCATION,
            CalendarContract.Instances.CALENDAR_DISPLAY_NAME,
        )
        val out = mutableListOf<Map<String, Any?>>()
        context.contentResolver.query(
            uri, projection,
            "${CalendarContract.Instances.VISIBLE} = 1", null,
            "${CalendarContract.Instances.BEGIN} ASC",
        )?.use { c ->
            while (c.moveToNext() && out.size < 200) {
                out += mapOf(
                    "id" to c.getLong(0),
                    "title" to (c.getString(1) ?: "(No title)"),
                    "start" to c.getLong(2),
                    "end" to c.getLong(3),
                    "allDay" to (c.getInt(4) == 1),
                    "location" to c.getString(5),
                    "calendar" to c.getString(6),
                )
            }
        }
        return out
    }

    /** The calendar new events go to: the primary Google calendar if any. */
    private fun defaultCalendar(context: Context): Pair<Long, String>? {
        val projection = arrayOf(
            CalendarContract.Calendars._ID,
            CalendarContract.Calendars.CALENDAR_DISPLAY_NAME,
            CalendarContract.Calendars.IS_PRIMARY,
            CalendarContract.Calendars.ACCOUNT_TYPE,
        )
        var best: Pair<Long, String>? = null
        var bestScore = -1
        context.contentResolver.query(
            CalendarContract.Calendars.CONTENT_URI, projection,
            "${CalendarContract.Calendars.VISIBLE} = 1 AND " +
                "${CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL} >= ${CalendarContract.Calendars.CAL_ACCESS_CONTRIBUTOR}",
            null, null,
        )?.use { c ->
            while (c.moveToNext()) {
                val score = (if (c.getInt(2) == 1) 2 else 0) +
                    (if (c.getString(3) == "com.google") 1 else 0)
                if (score > bestScore) {
                    bestScore = score
                    best = c.getLong(0) to (c.getString(1) ?: "Calendar")
                }
            }
        }
        return best
    }

    /** Adds an event; returns its calendar's name, or null if none is writable. */
    fun insert(
        context: Context,
        title: String,
        startMs: Long,
        endMs: Long,
        allDay: Boolean,
        location: String?,
    ): String? {
        val (calendarId, name) = defaultCalendar(context) ?: return null
        val values = ContentValues().apply {
            put(CalendarContract.Events.CALENDAR_ID, calendarId)
            put(CalendarContract.Events.TITLE, title)
            put(CalendarContract.Events.DTSTART, startMs)
            put(CalendarContract.Events.DTEND, endMs)
            put(CalendarContract.Events.ALL_DAY, if (allDay) 1 else 0)
            put(CalendarContract.Events.EVENT_TIMEZONE, if (allDay) "UTC" else TimeZone.getDefault().id)
            if (!location.isNullOrBlank()) put(CalendarContract.Events.EVENT_LOCATION, location)
        }
        return context.contentResolver.insert(CalendarContract.Events.CONTENT_URI, values)?.let { name }
    }
}
