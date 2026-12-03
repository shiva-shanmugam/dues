import 'dart:async';

import 'package:dues/data/services/notification_service.dart';
import 'package:dues/domain/models/subscription.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/timezone.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('flutter_timezone'),
          (_) async => 'America/New_York',
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('flutter_timezone'),
            null,
          ),
    );
  });

  test('turning reminders off during scheduling leaves no alarms', () async {
    final plugin = _HeldNotificationPlugin();
    final service = NotificationService(plugin: plugin);
    final saving = service.scheduleRenewals([
      Subscription(
        id: 'netflix',
        name: 'Netflix',
        amount: 649,
        cycle: BillingCycle.monthly,
        nextDueDate: DateTime.now().add(const Duration(days: 10)),
      ),
    ]);
    await plugin.scheduleStarted.future;
    final disabling = service.cancelRenewals();
    plugin.releaseSchedule.complete();
    await saving;
    await disabling;

    expect(plugin.pending, isEmpty);
    expect(plugin.scheduled, hasLength(1));
    expect(plugin.cancellationCalls, 1);
  });

  test(
    'reconciliation keeps delayed alerts and removes paused alarms',
    () async {
      final plugin = _HeldNotificationPlugin()..releaseSchedule.complete();
      var now = DateTime.utc(2027, 3, 10, 12);
      final service = NotificationService(plugin: plugin, clock: () => now);
      final subscription = Subscription(
        id: 'netflix',
        name: 'Netflix',
        amount: 649,
        cycle: BillingCycle.monthly,
        nextDueDate: DateTime(2027, 3, 16),
      );

      await service.scheduleRenewals([subscription]);

      // New York switches to daylight saving on March 14, 2027. Both
      // reminders should still be at 9 a.m. on their local calendar dates.
      expect(plugin.scheduled.map((date) => date.day), [13, 15]);
      expect(plugin.scheduled.map((date) => date.hour), [9, 9]);
      expect(plugin.scheduled.map((date) => date.timeZoneOffset.inHours), [
        -5,
        -4,
      ]);

      now = DateTime.utc(2027, 3, 13, 15);
      await service.scheduleRenewals([subscription]);
      expect(plugin.scheduled, hasLength(2));
      expect(plugin.pending, hasLength(2));

      await service.scheduleRenewals([subscription.copyWith(isPaused: true)]);
      expect(plugin.pending, isEmpty);
      expect(plugin.cancellationCalls, 0);
    },
  );
}

class _HeldNotificationPlugin implements FlutterLocalNotificationsPlugin {
  final scheduleStarted = Completer<void>();
  final releaseSchedule = Completer<void>();
  final pending = <int, PendingNotificationRequest>{};
  final scheduled = <TZDateTime>[];
  int cancellationCalls = 0;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<bool?> initialize({
    required InitializationSettings settings,
    DidReceiveNotificationResponseCallback? onDidReceiveNotificationResponse,
    DidReceiveBackgroundNotificationResponseCallback?
    onDidReceiveBackgroundNotificationResponse,
  }) async => true;

  @override
  T? resolvePlatformSpecificImplementation<
    T extends FlutterLocalNotificationsPlatform
  >() => null;

  @override
  Future<List<PendingNotificationRequest>>
  pendingNotificationRequests() async => pending.values.toList();

  @override
  Future<void> cancelAllPendingNotifications() async {
    cancellationCalls++;
    pending.clear();
  }

  @override
  Future<void> cancel({required int id, String? tag}) async =>
      pending.remove(id);

  @override
  Future<void> zonedSchedule({
    required int id,
    required TZDateTime scheduledDate,
    required NotificationDetails notificationDetails,
    required AndroidScheduleMode androidScheduleMode,
    String? title,
    String? body,
    String? payload,
    DateTimeComponents? matchDateTimeComponents,
  }) async {
    scheduled.add(scheduledDate);
    if (!scheduleStarted.isCompleted) scheduleStarted.complete();
    await releaseSchedule.future;
    pending[id] = PendingNotificationRequest(id, title, body, payload);
  }
}
