package com.persistsoft.pingstow;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;

/** Runs in the standalone test package without the host application's libraries. */
public final class FixtureReceiver extends BroadcastReceiver {
    @Override public void onReceive(Context context, Intent intent) {
        if (!"ranchu".equals(Build.HARDWARE) && !Build.MODEL.contains("sdk_gphone")) return;
        String type = intent.getStringExtra("scenario");
        if (type == null) return;
        int id;
        switch (type) {
            case "QuickTest": id = 41; break;
            case "SleepTest": id = 42; break;
            case "RebootTest": id = 43; break;
            default: return;
        }
        NotificationManager manager = context.getSystemService(NotificationManager.class);
        manager.createNotificationChannel(new NotificationChannel("test", "Test",
            NotificationManager.IMPORTANCE_DEFAULT));
        manager.notify(id, new Notification.Builder(context, "test").setContentTitle("PingStow QA")
            .setSmallIcon(android.R.drawable.ic_dialog_info).setContentText(type).build());
        if (id == 41) {
            PendingResult pending = goAsync();
            new Handler(Looper.getMainLooper()).postDelayed(() -> {
                try { manager.cancel(41); } finally { pending.finish(); }
            }, 300);
        }
    }
}
