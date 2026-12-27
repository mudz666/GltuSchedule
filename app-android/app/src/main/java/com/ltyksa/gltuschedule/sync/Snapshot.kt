package com.ltyksa.gltuschedule.sync

import android.content.Context
import com.ltyksa.gltuschedule.GltuScheduleApp
import com.ltyksa.gltuschedule.calendar.CalendarSync
import com.ltyksa.gltuschedule.data.*
import com.ltyksa.gltuschedule.database.AppDatabase
import com.ltyksa.gltuschedule.notification.ReminderPreference
import kotlinx.coroutines.flow.first
import org.json.JSONArray
import org.json.JSONObject
import java.time.*

internal fun owner(context: Context) = context.getSharedPreferences("campus", 0).getString("owner", "local")!!

internal suspend fun snapshot(context: Context, account: String): JSONObject {
    val zone = ZoneId.systemDefault()
    fun epoch(date: LocalDateTime) = date.atZone(zone).toEpochSecond()
    val monday = SemesterStore.firstWeekMonday(context)
    val rules = HolidayManager.makeupRules(context).values.sortedBy { it.date }
    val moved = rules.reversed().associate { it.sourceDate to it.date }
    val days = rules.map { it.date }.toSet()
    val settings = HolidayManager.blockSettings(context)
    val holidays = HolidayManager.allHolidays(context)
    val reminder = ReminderPreference.settings(context)
    val events = JSONArray()
    val repository = (context.applicationContext as GltuScheduleApp).container.scheduleRepository
    for (course in repository.getWeekCoursesSync().sortedBy { it.id }) {
        val start = LocalTime.parse(requireNotNull(GltuTimeTable.byIndex(course.startIndex)).startTime)
        val end = LocalTime.parse(requireNotNull(GltuTimeTable.byIndex(course.endIndex)).endTime)
        val weeks = course.weeks.ifEmpty { (course.startWeek..course.endWeek).filter(course::occursOnWeek) }
        val dates = CalendarSync.classDatesOf(monday, weeks.distinct(), course.dayOfWeek, moved, days) {
            HolidayManager.isBlockedPure(it, settings, holidays)
        }
        val notify = reminder.preClassEnabled && course.startIndex >= reminder.preClassStartSection &&
            (reminder.preClassEndSection == 0 || course.startIndex <= reminder.preClassEndSection)
        for ((date, _) in dates) {
            events.put(JSONObject().put("key","c"+course.id).put("title",course.name)
                .put("teacher",course.teacher).put("room",course.location).put("exam",false)
                .put("slot","${course.startIndex}–${course.endIndex}").put("weeks",course.displayWeeks)
                .put("start",epoch(date.atTime(start))).put("end",epoch(date.atTime(end)))
                .put("minutes",if (notify) reminder.preClassMinutes else -1))
        }
    }
    val dao = AppDatabase.getInstance(context).campusDao()
    for (exam in dao.exams(account).first().sortedBy { it.key }) {
        val start = epoch(LocalDateTime.parse(exam.start))
        val end = runCatching { epoch(LocalDateTime.parse(exam.end)) }.getOrNull()?.takeIf { it > start }
        events.put(JSONObject().put("key","e"+exam.key).put("title",exam.subject)
            .put("exam",true).put("room",exam.room).put("seat",exam.seat).put("term",exam.term)
            .put("start",start).put("end",end).put("minutes",exam.minutes))
    }
    check(owner(context) == account)
    return JSONObject().put("type","snapshot").put("version",1).put("timeZone",zone.id)
        .put("termId",monday.toString()).put("monday",epoch(monday.atStartOfDay()))
        .put("tomorrow",if (reminder.nextDayEnabled) reminder.nextDayHour*60+reminder.nextDayMinute else -1)
        .put("events",events)
}
