import 'package:dues/domain/models/subscription.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/services.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

class NotificationService {
  NotificationService({
    FlutterLocalNotificationsPlugin? plugin,
    DateTime Function()? clock,
  }) : _plugin = plugin ?? FlutterLocalNotificationsPlugin(),
       _clock = clock ?? DateTime.now;

  final FlutterLocalNotificationsPlugin _plugin;
  final DateTime Function() _clock;
  bool _initialized = false;
  int _generation = 0;
  Future<void> _pendingMutation = Future.value();

  Future<void> _enqueue(Future<void> Function() mutation) {
    final next = _pendingMutation.then((_) => mutation());
    _pendingMutation = next.catchError((Object _) {});
    return next;
  }

  static const _icon = 'ic_dues_reminder';
  static const _channelId = 'renewals';
  static const _channelName = 'Renewal reminders';
  static const _channelDescription =
      'Reminders before recurring subscription renewals';
  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      _channelId,
      _channelName,
      channelDescription: _channelDescription,
      icon: _icon,
      importance: Importance.high,
      priority: Priority.high,
      color: Color(0xFFD71921),
    ),
  );

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  Future<void> initialize() async {
    if (_initialized) return;
    await _initializeNotificationChannel();
    tz_data.initializeTimeZones();
    final timezone = await FlutterTimezone.getLocalTimezone();
    try {
      tz.setLocalLocation(tz.getLocation(timezone.identifier));
    } on ArgumentError {
      tz.setLocalLocation(tz.UTC);
    }
    _initialized = true;
  }

  Future<void> _initializeNotificationChannel() async {
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings(_icon),
      ),
    );
    await _android?.createNotificationChannel(
      const AndroidNotificationChannel(
        _channelId,
        _channelName,
        description: _channelDescription,
        importance: Importance.high,
      ),
    );
  }

  Future<bool> requestPermission() async {
    // Permission prompting does not depend on timezone lookup or scheduling
    // initialization. A failure there must not block re-enabling alerts.
    final android = _android;
    if (android == null) return true;
    if (await android.areNotificationsEnabled() != true &&
        await android.requestNotificationsPermission() != true) {
      return false;
    }
    return _isRenewalChannelEnabled(android);
  }

  Future<bool> areRenewalNotificationsEnabled() async {
    final android = _android;
    if (android == null) return true;
    if (await android.areNotificationsEnabled() != true) return false;
    return _isRenewalChannelEnabled(android);
  }

  Future<bool> _isRenewalChannelEnabled(
    AndroidFlutterLocalNotificationsPlugin android,
  ) async {
    final channels = await android.getNotificationChannels();
    return !(channels ?? []).any(
      (channel) =>
          channel.id == _channelId && channel.importance == Importance.none,
    );
  }

  Future<bool> sendTestNotification() async {
    if (!await areRenewalNotificationsEnabled()) return false;
    await _initializeNotificationChannel();
    await _plugin.show(
      id: -1,
      title: 'Dues test reminder',
      body: 'Android is allowing renewal reminders on this device.',
      notificationDetails: _details,
    );
    return true;
  }

  Future<void> openSettings() =>
      const MethodChannel('com.duesapp.dues/notifications')
          .invokeMethod<void>('openSettings');

  Future<void> scheduleRenewals(Iterable<Subscription> subscriptions) {
    final generation = ++_generation;
    final snapshot = subscriptions.toList();
    return _enqueue(() => _scheduleRenewals(snapshot, generation));
  }

  Future<void> _scheduleRenewals(
    List<Subscription> subscriptions,
    int generation,
  ) async {
    if (generation != _generation) return;
    await initialize();
    if (generation != _generation) return;
    final pending = {
      for (final request in await _plugin.pendingNotificationRequests())
        request.id: request,
    };
    var mode = await _android?.canScheduleExactNotifications() == true
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle;
    if (generation != _generation) return;
    final now = tz.TZDateTime.from(_clock(), tz.local);
    for (final subscription in subscriptions.where((item) => !item.isPaused)) {
      final due = subscription.nextDueDate;
      final dueDay = tz.TZDateTime(tz.local, due.year, due.month, due.day);
      for (final daysBefore in const [3, 1]) {
        if (generation != _generation) return;
        final id = _notificationId(subscription.id, daysBefore);
        final scheduled = tz.TZDateTime(
          tz.local,
          due.year,
          due.month,
          due.day - daysBefore,
          9,
        );
        final title =
            '$daysBefore day${daysBefore == 1 ? '' : 's'} until ${subscription.name}';
        final body =
            '${subscription.currency == 'INR' ? '₹' : subscription.currency} ${subscription.amount.toStringAsFixed(subscription.amount % 1 == 0 ? 0 : 2)} renews soon.';
        String payloadFor(AndroidScheduleMode scheduleMode) =>
            '${subscription.id}:${scheduled.millisecondsSinceEpoch}:${scheduleMode.name}';
        final previous = pending[id];
        if (previous?.payload == payloadFor(mode) &&
            previous?.title == title &&
            previous?.body == body &&
            dueDay.isAfter(now)) {
          // Android can defer inexact alarms. Preserve a still-relevant alarm
          // even when its nominal time has passed.
          pending.remove(id);
          continue;
        }
        if (!scheduled.isAfter(now)) continue;

        Future<void> schedule(AndroidScheduleMode scheduleMode) =>
            _plugin.zonedSchedule(
              id: id,
              title: title,
              body: body,
              scheduledDate: scheduled,
              notificationDetails: _details,
              androidScheduleMode: scheduleMode,
              payload: payloadFor(scheduleMode),
            );
        try {
          await schedule(mode);
        } on PlatformException catch (error) {
          if (error.code != 'exact_alarms_not_permitted' ||
              mode != AndroidScheduleMode.exactAllowWhileIdle) {
            rethrow;
          }
          if (generation != _generation) return;
          mode = AndroidScheduleMode.inexactAllowWhileIdle;
          await schedule(mode);
        }
        pending.remove(id);
      }
    }
    for (final id in pending.keys) {
      if (generation != _generation) return;
      await _plugin.cancel(id: id);
    }
  }

  Future<void> cancelRenewals() {
    ++_generation;
    return _enqueue(_plugin.cancelAllPendingNotifications);
  }

  int _notificationId(String id, int daysBefore) {
    var hash = 0x811c9dc5;
    for (final code in '$id:$daysBefore'.codeUnits) {
      hash = ((hash ^ code) * 0x01000193) & 0x7fffffff;
    }
    return hash;
  }
}
