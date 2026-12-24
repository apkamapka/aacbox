package pl.akapp.aacbox_native;

import android.app.Activity;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.view.WindowManager;

import androidx.annotation.NonNull;

import java.io.File;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;

/** Opis metod: lib/aacbox_native.dart */
public class AacboxNativePlugin implements FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler {
    private MethodChannel channel;
    private Context context;
    private Activity activity;
    private boolean screenOn;
    private volatile boolean cancelled;
    private ExecutorService worker;
    private final Handler main = new Handler(Looper.getMainLooper());

    @Override
    public void onAttachedToEngine(@NonNull FlutterPluginBinding binding) {
        context = binding.getApplicationContext();
        worker = Executors.newSingleThreadExecutor();
        channel = new MethodChannel(binding.getBinaryMessenger(), "aacbox_native");
        channel.setMethodCallHandler(this);
    }

    @Override
    public void onDetachedFromEngine(@NonNull FlutterPluginBinding binding) {
        cancelled = true;
        worker.shutdown();
        channel.setMethodCallHandler(null);
    }

    @Override
    public void onMethodCall(@NonNull MethodCall call, @NonNull MethodChannel.Result result) {
        switch (call.method) {
            case "duration":
                duration(call.argument("source"), result);
                break;
            case "decode":
                decode(call, result);
                break;
            case "cancel":
                cancelled = true;
                result.success(null);
                break;
            case "keepScreenOn":
                screenOn = Boolean.TRUE.equals(call.argument("on"));
                applyScreenOn();
                result.success(null);
                break;
            case "channels":
                createChannels(call.argument("channels"));
                result.success(null);
                break;
            case "notify":
                showNotification(call);
                result.success(null);
                break;
            case "unnotify":
                // Firebase pokazuje powiadomienia z tagiem i numerem 0, więc zdejmuje też tamte.
                notifications().cancel(call.argument("tag"), 0);
                result.success(null);
                break;
            default:
                result.notImplemented();
        }
    }

    private void duration(String source, MethodChannel.Result result) {
        worker.execute(() -> {
            try {
                long ms = AudioImporter.durationMs(source);
                main.post(() -> result.success(ms));
            } catch (Exception e) {
                main.post(() -> result.error("audio", String.valueOf(e.getMessage()), null));
            }
        });
    }

    private void decode(MethodCall call, MethodChannel.Result result) {
        String source = call.argument("source");
        String target = call.argument("target");
        long startMs = number(call.argument("startMs"));
        long endMs = number(call.argument("endMs"));
        cancelled = false;
        worker.execute(() -> {
            try {
                long samples = AudioImporter.decode(source, target, startMs, endMs, new AudioImporter.Listener() {
                    private long lastReport;

                    @Override
                    public void onProgress(double progress) {
                        long now = System.currentTimeMillis();
                        if (now - lastReport < 100) return;
                        lastReport = now;
                        main.post(() -> channel.invokeMethod("progress", progress));
                    }

                    @Override
                    public boolean isCancelled() {
                        return cancelled;
                    }
                });
                main.post(() -> result.success(samples));
            } catch (Exception e) {
                //noinspection ResultOfMethodCallIgnored
                new File(target).delete();
                String code = e instanceof AudioImporter.CancelledException ? "cancelled" : "audio";
                main.post(() -> result.error(code, String.valueOf(e.getMessage()), null));
            }
        });
    }

    private static long number(Object value) {
        return value instanceof Number ? ((Number) value).longValue() : 0;
    }

    private void applyScreenOn() {
        if (activity == null) return;
        if (screenOn) {
            activity.getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        } else {
            activity.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        }
    }

    private NotificationManager notifications() {
        return (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
    }

    @SuppressWarnings("deprecation") // Android 7 nie ma kanałów powiadomień
    private void showNotification(MethodCall call) {
        Notification.Builder builder = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                ? new Notification.Builder(context, (String) call.argument("channel"))
                : new Notification.Builder(context).setPriority(Notification.PRIORITY_HIGH).setDefaults(Notification.DEFAULT_ALL);
        int icon = context.getResources().getIdentifier("ic_notification", "drawable", context.getPackageName());
        Intent open = context.getPackageManager().getLaunchIntentForPackage(context.getPackageName());
        if (open != null) {
            builder.setContentIntent(PendingIntent.getActivity(
                    context, 0, open, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE));
        }
        builder.setSmallIcon(icon != 0 ? icon : context.getApplicationInfo().icon)
                .setContentTitle(call.argument("title"))
                .setContentText(call.argument("body"))
                .setAutoCancel(true);
        notifications().notify(call.argument("tag"), 0, builder.build());
    }

    private void createChannels(List<Map<String, Object>> channels) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || channels == null) return;
        NotificationManager manager = notifications();
        for (Map<String, Object> c : channels) {
            boolean loud = Boolean.TRUE.equals(c.get("loud"));
            NotificationChannel item = new NotificationChannel(
                    (String) c.get("id"),
                    (String) c.get("name"),
                    loud ? NotificationManager.IMPORTANCE_HIGH : NotificationManager.IMPORTANCE_LOW);
            item.setDescription((String) c.get("description"));
            item.enableVibration(loud);
            manager.createNotificationChannel(item);
        }
    }

    @Override
    public void onAttachedToActivity(@NonNull ActivityPluginBinding binding) {
        activity = binding.getActivity();
        applyScreenOn();
    }

    @Override
    public void onDetachedFromActivityForConfigChanges() {
        activity = null;
    }

    @Override
    public void onReattachedToActivityForConfigChanges(@NonNull ActivityPluginBinding binding) {
        onAttachedToActivity(binding);
    }

    @Override
    public void onDetachedFromActivity() {
        activity = null;
    }
}
