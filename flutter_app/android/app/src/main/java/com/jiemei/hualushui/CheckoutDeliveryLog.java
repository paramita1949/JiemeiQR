package com.jiemei.hualushui;

import android.app.AlarmManager;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Build;
import android.os.PowerManager;
import android.service.notification.StatusBarNotification;
import androidx.core.app.NotificationManagerCompat;
import com.dexterous.flutterlocalnotifications.models.NotificationDetails;
import org.json.JSONObject;
import java.time.LocalDateTime;
import java.time.ZoneId;
import java.util.LinkedHashMap;
import java.util.Map;

/** Compact durable diagnostics. No payload/account, scheduling, notification or attendance writes. */
public final class CheckoutDeliveryLog {
    private static final int ID = 20261120;
    private static final String PREFS = "checkout_delivery_diagnostics";
    private static final String KEY = "events";
    private static final int MAX_LINES = 80;

    private CheckoutDeliveryLog() {}

    public static void receiver(Context context, Intent intent, String event, Throwable error) {
        try {
            String raw = intent.getStringExtra("notificationDetails");
            JSONObject details = raw == null ? new JSONObject() : new JSONObject(raw);
            int id = details.optInt("id", intent.getIntExtra("notification_id", -1));
            if (id != ID) return;
            add(context, id, details.optString("scheduledDateTime", ""),
                    details.optString("timeZoneName", ""), event, "receiver", error);
        } catch (Throwable ignored) {
            // A logger failure must NEVER block the original receiver, even on corrupt input.
        }
    }

    public static void post(Context context, NotificationDetails details, String event, Throwable error) {
        try {
            if (details == null || details.id == null || details.id != ID) return;
            add(context, details.id, details.scheduledDateTime, details.timeZoneName, event, "post", error);
        } catch (Throwable ignored) {
            // Keep original notification behavior if logging or public system queries fail.
        }
    }

    private static synchronized void add(Context context, int id, String due, String zone,
                                          String event, String stage, Throwable error) throws Exception {
        JSONObject row = new JSONObject();
        row.put("time", LocalDateTime.now().toString());
        row.put("event", event);
        row.put("id", id);
        row.put("due", due);
        try {
            row.put("dueUtc", LocalDateTime.parse(due).atZone(
                    zone == null || zone.isEmpty() ? ZoneId.systemDefault() : ZoneId.of(zone))
                    .toInstant().toString());
        } catch (Throwable ignored) { }
        row.put("stage", stage);
        if ("receiver_enter".equals(event)) {
            try {
                long dueMs = LocalDateTime.parse(due).atZone(
                        zone == null || zone.isEmpty() ? ZoneId.systemDefault() : ZoneId.of(zone))
                        .toInstant().toEpochMilli();
                row.put("lateSeconds", (System.currentTimeMillis() - dueMs) / 1000);
            } catch (Throwable ignored) { }
            row.put("state", new JSONObject(state(context)));
        }
        if ("post_returned".equals(event)) row.put("active", active(context));
        if (error != null) {
            String message = error.getClass().getSimpleName() + ": " + String.valueOf(error.getMessage());
            message = message.split("[\\r\\n]", 2)[0];
            row.put("error", message.substring(0, Math.min(message.length(), 100)));
        }
        SharedPreferences prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        String[] previous = prefs.getString(KEY, "").split("\n");
        StringBuilder lines = new StringBuilder();
        for (int i = Math.max(0, previous.length - MAX_LINES + 1); i < previous.length; i++) {
            if (!previous[i].isEmpty()) lines.append(previous[i]).append('\n');
        }
        lines.append(row);
        // BroadcastReceiver may run without a Flutter engine. Flush before it returns.
        prefs.edit().putString(KEY, lines.toString()).commit();
    }

    private static Object active(Context context) {
        try {
            if (Build.VERSION.SDK_INT < 23) return "unavailable";
            NotificationManager manager = (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
            for (StatusBarNotification n : manager.getActiveNotifications()) {
                if (n.getId() == ID) return true;
            }
            return false;
        } catch (Throwable ignored) { return "query_failed"; }
    }

    private static Map<String, Object> state(Context context) {
        Map<String, Object> result = new LinkedHashMap<>();
        try {
            PowerManager power = (PowerManager) context.getSystemService(Context.POWER_SERVICE);
            result.put("powerSave", power.isPowerSaveMode());
            if (Build.VERSION.SDK_INT >= 23) {
                result.put("idle", power.isDeviceIdleMode());
                result.put("batteryExempt", power.isIgnoringBatteryOptimizations(context.getPackageName()));
            }
        } catch (Throwable ignored) { }
        try {
            result.put("permission", NotificationManagerCompat.from(context).areNotificationsEnabled());
            if (Build.VERSION.SDK_INT >= 26) {
                NotificationManager manager = (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
                NotificationChannel channel = manager.getNotificationChannel("attendance_checkout_channel");
                result.put("channelImportance", channel == null ? "missing" : channel.getImportance());
            }
            AlarmManager alarms = (AlarmManager) context.getSystemService(Context.ALARM_SERVICE);
            result.put("exactAlarmAllowed", Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms());
            result.put("active", active(context));
            result.put("version", context.getPackageManager().getPackageInfo(context.getPackageName(), 0).versionName);
        } catch (Throwable ignored) { }
        return result;
    }

    public static synchronized Map<String, Object> read(Context context) {
        Map<String, Object> report = new LinkedHashMap<>();
        report.put("log", context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, ""));
        report.put("state", state(context));
        return report;
    }
}
