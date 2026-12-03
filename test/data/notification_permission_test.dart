import 'package:dues/data/services/notification_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'permission can be re-enabled without timezone initialization',
    () async {
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      final calls = <String>[];
      const channel = MethodChannel(
        'dexterous.com/flutter/local_notifications',
      );
      var granted = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call.method);
            if (call.method == 'areNotificationsEnabled') return granted;
            if (call.method == 'requestNotificationsPermission') {
              return granted = true;
            }
            if (call.method == 'getNotificationChannels') return [];
            throw StateError('Unexpected setup ${call.method}');
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final service = NotificationService();
      expect(await service.requestPermission(), isTrue);
      expect(calls, [
        'areNotificationsEnabled',
        'requestNotificationsPermission',
        'getNotificationChannels',
      ]);
      calls.clear();
      expect(await service.requestPermission(), isTrue);
      expect(calls, ['areNotificationsEnabled', 'getNotificationChannels']);
    },
  );

  test('test reminder checks and posts through the renewal channel', () async {
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var renewalChannelBlocked = true;
    final sent = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      return switch (call.method) {
        'areNotificationsEnabled' => true,
        'getNotificationChannels' => [
          {
            'id': 'renewals',
            'name': 'Renewal reminders',
            'showBadge': true,
            'importance': renewalChannelBlocked ? 0 : 4,
            'bypassDnd': false,
            'playSound': false,
            'enableLights': false,
            'enableVibration': false,
            'ledColor': 0,
          },
        ],
        'initialize' => true,
        'createNotificationChannel' => null,
        'show' => sent.add(call),
        _ => throw StateError('Unexpected setup ${call.method}'),
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final service = NotificationService();

    expect(await service.areRenewalNotificationsEnabled(), isFalse);
    expect(await service.requestPermission(), isFalse);
    expect(await service.sendTestNotification(), isFalse);
    expect(sent, isEmpty);

    renewalChannelBlocked = false;
    expect(await service.sendTestNotification(), isTrue);
    final details = sent.single.arguments['platformSpecifics'] as Map;
    expect(details['channelId'], 'renewals');
    expect(details['icon'], 'ic_dues_reminder');
  });
}
