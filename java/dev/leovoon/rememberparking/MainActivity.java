// The Android side of Remember Parking. nanoui draws the app; this file is
// only what Android makes Java: the activity's permission, Bluetooth and
// location calls, and the receiver that wakes on the car's Bluetooth, saves
// the spot through the Zig library, and keeps the reminder on screen.

package dev.leovoon.rememberparking;

import android.Manifest;
import android.app.Activity;
import android.app.AlarmManager;
import android.app.AlertDialog;
import android.app.NativeActivity;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.RemoteInput;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothDevice;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.hardware.Sensor;
import android.hardware.SensorEvent;
import android.hardware.SensorEventListener;
import android.hardware.SensorManager;
import android.location.Location;
import android.location.LocationManager;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.ParcelFileDescriptor;
import android.provider.Settings;
import android.util.Log;

import java.io.File;
import java.io.FileOutputStream;
import java.util.ArrayList;
import java.util.List;
import java.util.Set;
import java.util.TimeZone;

public class MainActivity extends NativeActivity implements SensorEventListener {
    static final String TAG = "rememberparking";
    static final String PREFS = "remember";
    static final int REQ_PERMISSIONS = 1001;

    private float azimuth = 0;
    private SensorManager sensors;

    SharedPreferences prefs() {
        return getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }

    /** Where the parking log lives, for Zig. */
    public String filesPath() {
        return getFilesDir().getAbsolutePath();
    }

    public String carName() {
        return prefs().getString("car_name", "");
    }

    public String carMac() {
        return prefs().getString("car_mac", "");
    }

    public boolean hasFineLocation() {
        return checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED;
    }

    public boolean hasBackgroundLocation() {
        return checkSelfPermission(Manifest.permission.ACCESS_BACKGROUND_LOCATION) == PackageManager.PERMISSION_GRANTED;
    }

    public boolean hasBluetoothConnect() {
        if (Build.VERSION.SDK_INT < 31) return true;
        return checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED;
    }

    public boolean hasNotifications() {
        if (Build.VERSION.SDK_INT < 33) return true;
        return checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED;
    }

    /** Asks for whatever is missing, one system dialog at a time. */
    public boolean requestNextPermission() {
        List<String> missing = new ArrayList<>();
        if (!hasFineLocation()) missing.add(Manifest.permission.ACCESS_FINE_LOCATION);
        if (!hasBluetoothConnect()) missing.add(Manifest.permission.BLUETOOTH_CONNECT);
        if (!hasNotifications()) missing.add(Manifest.permission.POST_NOTIFICATIONS);
        if (missing.isEmpty()) return false;
        requestPermissions(missing.toArray(new String[0]), REQ_PERMISSIONS);
        return true;
    }

    /** Background location is a settings trip on Android 11 and later. */
    public boolean openBackgroundLocationSettings() {
        if (Build.VERSION.SDK_INT >= 30) {
            startActivity(new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:" + getPackageName())));
        } else if (!hasBackgroundLocation()) {
            requestPermissions(new String[]{Manifest.permission.ACCESS_BACKGROUND_LOCATION}, REQ_PERMISSIONS);
        }
        return true;
    }

    /** Picks the car from the paired Bluetooth devices. */
    public boolean pickCar() {
        if (!hasBluetoothConnect()) {
            requestNextPermission();
            return true;
        }
        final BluetoothAdapter adapter = BluetoothAdapter.getDefaultAdapter();
        if (adapter == null) return false;
        final List<BluetoothDevice> devices = new ArrayList<>();
        try {
            Set<BluetoothDevice> bonded = adapter.getBondedDevices();
            if (bonded != null) devices.addAll(bonded);
        } catch (SecurityException e) {
            return false;
        }
        if (devices.isEmpty()) return false;
        final String[] items = new String[devices.size() + 1];
        items[0] = "None (manual only)";
        for (int i = 0; i < devices.size(); i++) {
            BluetoothDevice d = devices.get(i);
            items[i + 1] = name(d) + "  ·  " + d.getAddress();
        }
        runOnUiThread(new Runnable() {
            @Override public void run() {
                new AlertDialog.Builder(MainActivity.this)
                    .setTitle("Which Bluetooth is your car?")
                    .setItems(items, (dialog, which) -> {
                        SharedPreferences p = prefs();
                        if (which == 0) {
                            p.edit().remove("car_mac").remove("car_name").apply();
                        } else {
                            BluetoothDevice d = devices.get(which - 1);
                            p.edit().putString("car_mac", d.getAddress()).putString("car_name", name(d)).apply();
                        }
                    })
                    .show();
            }
        });
        return true;
    }

    static String name(BluetoothDevice d) {
        try {
            String n = d.getName();
            return n == null || n.isEmpty() ? "Bluetooth device" : n;
        } catch (SecurityException e) {
            return "Bluetooth device";
        }
    }

    /** Where the phone is now, as JSON, or "" without a fix. */
    public String locationJson() {
        if (!hasFineLocation()) return "";
        LocationManager lm = (LocationManager) getSystemService(LOCATION_SERVICE);
        Location best = bestLocation(lm);
        if (best == null) return "";
        return "{\"lat\":" + best.getLatitude()
            + ",\"lon\":" + best.getLongitude()
            + ",\"acc\":" + best.getAccuracy()
            + ",\"bearing\":" + best.getBearing()
            + ",\"speed\":" + best.getSpeed()
            + ",\"at\":" + best.getTime() + "}";
    }

    static Location bestLocation(LocationManager lm) {
        if (lm == null) return null;
        Location best = null;
        try {
            for (String provider : lm.getProviders(true)) {
                Location l = lm.getLastKnownLocation(provider);
                if (l == null) continue;
                if (l.getLatitude() == 0 && l.getLongitude() == 0) continue;
                if (best == null || l.getTime() > best.getTime()
                    || (l.getTime() == best.getTime() && l.getAccuracy() < best.getAccuracy())) best = l;
            }
        } catch (SecurityException e) {
            return null;
        }
        return best;
    }

    /** Which way the phone points, clockwise from north, in degrees. */
    public String heading() {
        return Float.toString(azimuth);
    }

    public String timezoneOffsetMinutes() {
        return Integer.toString(TimeZone.getDefault().getOffset(System.currentTimeMillis()) / 60000);
    }

    @Override protected void onResume() {
        super.onResume();
        sensors = (SensorManager) getSystemService(SENSOR_SERVICE);
        if (sensors != null) {
            Sensor rot = sensors.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR);
            if (rot != null) sensors.registerListener(this, rot, SensorManager.SENSOR_DELAY_UI);
        }
    }

    @Override protected void onPause() {
        if (sensors != null) sensors.unregisterListener(this);
        super.onPause();
    }

    @Override public void onSensorChanged(SensorEvent event) {
        if (event.sensor.getType() != Sensor.TYPE_ROTATION_VECTOR) return;
        float[] rotation = new float[9];
        float[] orientation = new float[3];
        SensorManager.getRotationMatrixFromVector(rotation, event.values);
        SensorManager.getOrientation(rotation, orientation);
        float deg = (float) Math.toDegrees(orientation[0]);
        azimuth = deg < 0 ? deg + 360 : deg;
    }

    @Override public void onAccuracyChanged(Sensor sensor, int accuracy) {}
}
