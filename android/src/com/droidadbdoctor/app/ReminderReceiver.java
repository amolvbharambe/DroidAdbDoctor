package com.droidadbdoctor.app;

import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.os.Build;

public final class ReminderReceiver extends BroadcastReceiver {

    public static final String CHANNEL_ID = "dad_reminders";

    @Override
    public void onReceive(Context context, Intent intent) {
        showNotification(context, "DroidAdbDoctor Audit Reminder", "Tap to run an AOSP multi-user or ADB diagnostic check.");
    }

    public static void showNotification(Context ctx, String title, String body) {
        NotificationManager nm = (NotificationManager) ctx.getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm == null) return;
        if (Build.VERSION.SDK_INT >= 26) {
            nm.createNotificationChannel(new NotificationChannel(CHANNEL_ID, "Audit Reminders", NotificationManager.IMPORTANCE_DEFAULT));
        }
        PendingIntent pi = PendingIntent.getActivity(ctx, 0, new Intent(ctx, MainActivity.class),
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
        android.app.Notification.Builder b = (Build.VERSION.SDK_INT >= 26)
                ? new android.app.Notification.Builder(ctx, CHANNEL_ID)
                : new android.app.Notification.Builder(ctx);
        b.setSmallIcon(android.R.drawable.stat_sys_warning).setContentTitle(title).setContentText(body).setContentIntent(pi).setAutoCancel(true);
        try { nm.notify(4202, b.build()); } catch (SecurityException ignored) {}
    }
}
