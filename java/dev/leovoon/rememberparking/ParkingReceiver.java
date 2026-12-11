// The receiver Android wakes when the car's Bluetooth leaves. Public,
// because Android's AppComponentFactory instantiates it by name.

package dev.leovoon.rememberparking;

import android.Manifest;
import android.app.AlarmManager;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.RemoteInput;
import android.bluetooth.BluetoothDevice;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.location.Location;
import android.location.LocationManager;
import android.os.Build;
import android.os.Bundle;
import android.os.ParcelFileDescriptor;
import android.util.Log;

import java.io.File;
import java.io.FileOutputStream;

/** Wakes when the car's Bluetooth leaves, saves the spot, and keeps it in the shade. */
public class ParkingReceiver extends BroadcastReceiver {
    static final String TAG = "rememberparking";
    static final String CHANNEL = "parking";
    static final int NOTIFICATION_ID = 41;
    static final String NOTE_KEY = "note";
    static final String ACTION_NOTE = "dev.leovoon.rememberparking.NOTE";
    static final String ACTION_CLEAR = "dev.leovoon.rememberparking.CLEAR";
    static final String ACTION_DEBUG = "dev.leovoon.rememberparking.DEBUG_PARK";
    static final String ACTION_RENUDGE = "dev.leovoon.rememberparking.RENUDGE";

    static boolean loaded = false;

    static {
        try {
            System.loadLibrary("rememberparking");
            loaded = true;
        } catch (Throwable t) {
            Log.e(TAG, "the Zig library did not load", t);
        }
    }

    private static native void nativeParked(int fd, double lat, double lon, float acc, double alt, long at);
    private static native void nativeCleared(int fd, long at);
    private static native void nativeNote(int noteFd, int storeFd, long at);

    @Override public void onReceive(Context ctx, Intent intent) {
        String action = intent.getAction();
        Log.i(TAG, "receiver got " + action);
        if (action == null) return;
        try {
            if (BluetoothDevice.ACTION_ACL_DISCONNECTED.equals(action)) {
                if (!isCar(ctx, intent)) return;
                onPark(ctx, bestLocation(ctx));
            } else if (BluetoothDevice.ACTION_ACL_CONNECTED.equals(action)) {
                if (!isCar(ctx, intent)) return;
                prefs(ctx).edit().putBoolean("parked", false).apply();
                clearSpot(ctx);
                cancel(ctx);
            } else if (ACTION_NOTE.equals(action)) {
                CharSequence text = noteFrom(intent);
                if (text == null || text.length() == 0) return;
                saveNote(ctx, text.toString());
                post(ctx, clock(ctx) + " · " + text, false);
            } else if (ACTION_CLEAR.equals(action)) {
                prefs(ctx).edit().putBoolean("parked", false).apply();
                clearSpot(ctx);
                cancel(ctx);
            } else if (ACTION_DEBUG.equals(action)) {
                float lat = intent.getFloatExtra("lat", 0);
                float lon = intent.getFloatExtra("lon", 0);
                Location mock = null;
                if (lat != 0 || lon != 0) {
                    mock = new Location("debug");
                    mock.setLatitude(lat);
                    mock.setLongitude(lon);
                    mock.setAccuracy(8);
                    mock.setTime(System.currentTimeMillis());
                }
                onPark(ctx, mock != null ? mock : bestLocation(ctx));
            } else if (ACTION_RENUDGE.equals(action)) {
                if (prefs(ctx).getBoolean("parked", false)) post(ctx, "Still parked. Tap to note the level.", true);
            }
        } catch (Throwable t) {
            Log.e(TAG, "receiver " + action, t);
        }
    }

    static SharedPreferences prefs(Context ctx) {
        return ctx.getSharedPreferences(MainActivity.PREFS, Context.MODE_PRIVATE);
    }

    static boolean isCar(Context ctx, Intent intent) {
        BluetoothDevice device = intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE);
        String mac = prefs(ctx).getString("car_mac", "");
        return device != null && mac.length() > 0 && mac.equals(device.getAddress());
    }

    static void onPark(Context ctx, Location loc) {
        if (loc != null && loc.getLatitude() == 0 && loc.getLongitude() == 0) loc = null;
        Log.i(TAG, "onPark loc=" + loc + " loaded=" + loaded);
        long now = System.currentTimeMillis();
        boolean saved = false;
        if (loc != null) {
            ParcelFileDescriptor log = openLog(ctx);
            if (log != null) {
                try {
                    if (loaded) {
                        nativeParked(log.getFd(), loc.getLatitude(), loc.getLongitude(),
                            loc.getAccuracy(), loc.getAltitude(), now);
                        saved = true;
                    }
                } finally {
                    close(log);
                }
            }
        }
        prefs(ctx).edit().putBoolean("parked", true).putLong("last_park_at", now).apply();
        post(ctx, saved ? clock(ctx) + " · tap to add the level" : "Parked, but I could not see where. Tap to open.", true);
        scheduleRenudge(ctx);
    }

    static Location bestLocation(Context ctx) {
        if (ctx.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) return null;
        return MainActivity.bestLocation((LocationManager) ctx.getSystemService(Context.LOCATION_SERVICE));
    }

    static void clearSpot(Context ctx) {
        ParcelFileDescriptor log = openLog(ctx);
        if (log == null) return;
        try {
            if (loaded) nativeCleared(log.getFd(), System.currentTimeMillis());
        } finally {
            close(log);
        }
    }

    static void saveNote(Context ctx, String text) {
        ParcelFileDescriptor log = openLog(ctx);
        if (log == null) return;
        File tmp = new File(ctx.getCacheDir(), "note.txt");
        try {
            FileOutputStream out = new FileOutputStream(tmp);
            out.write(text.getBytes("UTF-8"));
            out.close();
            ParcelFileDescriptor note = ParcelFileDescriptor.open(tmp, ParcelFileDescriptor.MODE_READ_ONLY);
            try {
                if (loaded) nativeNote(note.getFd(), log.getFd(), System.currentTimeMillis());
            } finally {
                close(note);
            }
        } catch (Exception e) {
            Log.e(TAG, "note", e);
        } finally {
            close(log);
            //noinspection ResultOfMethodCallIgnored
            tmp.delete();
        }
    }

    static ParcelFileDescriptor openLog(Context ctx) {
        try {
            File file = new File(ctx.getFilesDir(), "parking.jsonl");
            return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_WRITE | ParcelFileDescriptor.MODE_CREATE);
        } catch (Exception e) {
            Log.e(TAG, "log file", e);
            return null;
        }
    }

    static void close(ParcelFileDescriptor fd) {
        try {
            fd.close();
        } catch (Exception e) {
            // Nothing useful to do about it.
        }
    }

    static CharSequence noteFrom(Intent intent) {
        Bundle results = RemoteInput.getResultsFromIntent(intent);
        return results == null ? null : results.getCharSequence(NOTE_KEY);
    }

    static String clock(Context ctx) {
        return android.text.format.DateFormat.getTimeFormat(ctx)
            .format(new java.util.Date(System.currentTimeMillis()));
    }

    static void ensureChannel(Context ctx) {
        NotificationManager nm = (NotificationManager) ctx.getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm == null || nm.getNotificationChannel(CHANNEL) != null) return;
        NotificationChannel ch = new NotificationChannel(CHANNEL, "Parking", NotificationManager.IMPORTANCE_HIGH);
        ch.setDescription("The spot you parked in, and the level you noted.");
        nm.createNotificationChannel(ch);
    }

    static void post(Context ctx, String text, boolean ongoing) {
        if (Build.VERSION.SDK_INT >= 33
            && ctx.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) return;
        ensureChannel(ctx);
        NotificationManager nm = (NotificationManager) ctx.getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm == null) return;

        Intent open = new Intent(ctx, MainActivity.class);
        open.setFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        PendingIntent openPi = PendingIntent.getActivity(ctx, 1, open,
            PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

        RemoteInput input = new RemoteInput.Builder(NOTE_KEY).setLabel("Level · section · pillar").build();
        Intent note = new Intent(ctx, ParkingReceiver.class).setAction(ACTION_NOTE);
        PendingIntent notePi = PendingIntent.getBroadcast(ctx, 2, note,
            PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_MUTABLE);
        Notification.Action noteAction = new Notification.Action.Builder(
            android.R.drawable.ic_menu_edit, "Add level", notePi).addRemoteInput(input).build();

        Intent clear = new Intent(ctx, ParkingReceiver.class).setAction(ACTION_CLEAR);
        PendingIntent clearPi = PendingIntent.getBroadcast(ctx, 3, clear,
            PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

        Notification.Builder builder = new Notification.Builder(ctx, CHANNEL)
            .setSmallIcon(ctx.getApplicationInfo().icon)
            .setContentTitle("Remember Parking")
            .setContentText(text)
            .setStyle(new Notification.BigTextStyle().bigText(text))
            .setContentIntent(openPi)
            .setOngoing(ongoing)
            .setAutoCancel(!ongoing)
            .setCategory(Notification.CATEGORY_STATUS)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .addAction(noteAction)
            .addAction(new Notification.Action.Builder(
                android.R.drawable.ic_menu_close_clear_cancel, "I'm back", clearPi).build());
        nm.notify(NOTIFICATION_ID, builder.build());
    }

    static void cancel(Context ctx) {
        NotificationManager nm = (NotificationManager) ctx.getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm != null) nm.cancel(NOTIFICATION_ID);
    }

    static void scheduleRenudge(Context ctx) {
        AlarmManager am = (AlarmManager) ctx.getSystemService(Context.ALARM_SERVICE);
        if (am == null) return;
        Intent intent = new Intent(ctx, ParkingReceiver.class).setAction(ACTION_RENUDGE);
        PendingIntent pi = PendingIntent.getBroadcast(ctx, 4, intent,
            PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
        am.set(AlarmManager.RTC_WAKEUP, System.currentTimeMillis() + 10 * 60 * 1000, pi);
    }
}

// build probe 1796964224
