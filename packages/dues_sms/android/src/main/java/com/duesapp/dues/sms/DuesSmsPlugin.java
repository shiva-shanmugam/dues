package com.duesapp.dues.sms;

import android.Manifest;
import android.app.Activity;
import android.content.Context;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.provider.Telephony.Sms;

import io.flutter.embedding.engine.plugins.FlutterPlugin;
import io.flutter.embedding.engine.plugins.activity.ActivityAware;
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding;
import io.flutter.plugin.common.MethodCall;
import io.flutter.plugin.common.MethodChannel;
import io.flutter.plugin.common.PluginRegistry;

import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public final class DuesSmsPlugin implements FlutterPlugin, ActivityAware,
        MethodChannel.MethodCallHandler, PluginRegistry.RequestPermissionsResultListener {
    private static final String CHANNEL_NAME = "com.duesapp.dues/sms";
    private static final int SMS_PERMISSION_REQUEST = 9012;
    private static final int DEFAULT_LIMIT = 2000;
    private static final int MAX_LIMIT = 5000;

    private Context context;
    private MethodChannel channel;
    private ExecutorService inboxReader;
    private ActivityPluginBinding activityBinding;
    private MethodChannel.Result permissionResult;

    @Override
    public void onAttachedToEngine(FlutterPluginBinding binding) {
        context = binding.getApplicationContext();
        inboxReader = Executors.newSingleThreadExecutor();
        channel = new MethodChannel(binding.getBinaryMessenger(), CHANNEL_NAME);
        channel.setMethodCallHandler(this);
    }

    @Override
    public void onDetachedFromEngine(FlutterPluginBinding binding) {
        channel.setMethodCallHandler(null);
        inboxReader.shutdown();
        completePermissionRequest(false);
        context = null;
        channel = null;
        inboxReader = null;
    }

    @Override
    public void onAttachedToActivity(ActivityPluginBinding binding) {
        activityBinding = binding;
        binding.addRequestPermissionsResultListener(this);
    }

    @Override
    public void onReattachedToActivityForConfigChanges(ActivityPluginBinding binding) {
        onAttachedToActivity(binding);
    }

    @Override
    public void onDetachedFromActivityForConfigChanges() {
        activityBinding.removeRequestPermissionsResultListener(this);
        activityBinding = null;
    }

    @Override
    public void onDetachedFromActivity() {
        onDetachedFromActivityForConfigChanges();
        completePermissionRequest(false);
    }

    @Override
    public void onMethodCall(MethodCall call, MethodChannel.Result result) {
        switch (call.method) {
            case "hasPermission":
                result.success(hasSmsPermission(context));
                break;
            case "requestPermission":
                requestSmsPermission(result);
                break;
            case "readInbox":
                Integer limit = call.argument("limit");
                Context applicationContext = context;
                inboxReader.execute(() ->
                        readInbox(applicationContext, limit == null ? DEFAULT_LIMIT : limit, result));
                break;
            default:
                result.notImplemented();
        }
    }

    private static boolean hasSmsPermission(Context context) {
        return context.checkSelfPermission(Manifest.permission.READ_SMS)
                == PackageManager.PERMISSION_GRANTED;
    }

    private void requestSmsPermission(MethodChannel.Result result) {
        if (hasSmsPermission(context)) {
            result.success(true);
            return;
        }
        if (activityBinding == null) {
            result.success(false);
            return;
        }
        if (permissionResult != null) {
            result.error("REQUEST_IN_PROGRESS", "An SMS permission request is already active", null);
            return;
        }
        Activity activity = activityBinding.getActivity();
        permissionResult = result;
        try {
            activity.requestPermissions(new String[] { Manifest.permission.READ_SMS },
                    SMS_PERMISSION_REQUEST);
        } catch (RuntimeException error) {
            permissionResult = null;
            result.error("REQUEST_FAILED", error.getMessage(), null);
        }
    }

    @Override
    public boolean onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
        if (requestCode != SMS_PERMISSION_REQUEST || permissionResult == null) {
            return false;
        }
        completePermissionRequest(
                grantResults.length > 0 && grantResults[0] == PackageManager.PERMISSION_GRANTED);
        return true;
    }

    private void completePermissionRequest(boolean granted) {
        if (permissionResult != null) {
            MethodChannel.Result result = permissionResult;
            permissionResult = null;
            result.success(granted);
        }
    }

    private static void readInbox(Context context, int limit, MethodChannel.Result result) {
        if (!hasSmsPermission(context)) {
            result.error("PERMISSION_DENIED", "READ_SMS permission is required", null);
            return;
        }

        int maxRows = Math.max(1, Math.min(limit, MAX_LIMIT));
        String[] columns = { Sms._ID, Sms.ADDRESS, Sms.BODY, Sms.DATE };
        List<Map<String, Object>> messages = new ArrayList<>();
        try (Cursor cursor = context.getContentResolver().query(
                Sms.Inbox.CONTENT_URI, columns, null, null, Sms.DATE + " DESC, " + Sms._ID + " DESC")) {
            if (cursor == null) {
                result.error("SMS_READ_FAILED", "Android did not return an SMS inbox cursor", null);
                return;
            }
            int idIndex = cursor.getColumnIndexOrThrow(Sms._ID);
            int senderIndex = cursor.getColumnIndexOrThrow(Sms.ADDRESS);
            int bodyIndex = cursor.getColumnIndexOrThrow(Sms.BODY);
            int dateIndex = cursor.getColumnIndexOrThrow(Sms.DATE);

            while (messages.size() < maxRows && cursor.moveToNext()) {
                Map<String, Object> message = new HashMap<>();
                message.put("id", cursor.getString(idIndex));
                message.put("sender", cursor.isNull(senderIndex) ? "Unknown" : cursor.getString(senderIndex));
                message.put("body", cursor.isNull(bodyIndex) ? "" : cursor.getString(bodyIndex));
                message.put("date", cursor.getLong(dateIndex));
                messages.add(message);
            }
        } catch (SecurityException error) {
            result.error("PERMISSION_DENIED", "READ_SMS permission is required", null);
            return;
        } catch (RuntimeException error) {
            result.error("SMS_READ_FAILED", error.getMessage(), null);
            return;
        }
        result.success(messages);
    }
}
