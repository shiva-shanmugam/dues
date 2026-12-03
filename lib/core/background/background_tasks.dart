import 'dart:io';

import 'package:dues/data/database/app_database.dart';
import 'package:dues/data/repositories/drift_review_repository.dart';
import 'package:dues/data/repositories/drift_subscription_repository.dart';
import 'package:dues/data/services/local_settings_service.dart';
import 'package:dues/data/services/local_sms_scan.dart';
import 'package:dues/data/services/notification_service.dart';
import 'package:dues/data/services/sms_inbox_service.dart';
import 'package:dues/domain/services/sms_import_service.dart';
import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

const _dailyScanTask = 'daily-sms-scan';
const _legacyReconciliationTask = 'renewal-reconciliation';

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    if (task != _dailyScanTask && task != _legacyReconciliationTask) {
      return true;
    }
    final database = AppDatabase();
    try {
      final slot = inputData?['slot'] as int?;
      await _scheduleNextScan(
        DateTime.now(),
        after: slot == null ? null : DateTime.fromMillisecondsSinceEpoch(slot),
      );
      final settings = LocalSettingsService(database);
      final subscriptions = DriftSubscriptionRepository(database);
      final sms = LocalSmsScan(
        database,
        settings,
        SmsImportService(
          inbox: const SmsInboxService(),
          repository: subscriptions,
          reviewRepository: DriftReviewRepository(database),
        ),
      );
      var scanned = true;
      try {
        await sms.scanIfDue();
      } catch (error) {
        debugPrint('Dues background SMS scan failed: ${error.runtimeType}');
        scanned = false;
      }
      await database.serializedUpdate(() async {
        final enabled = await settings.getBool(
          'renewalAlertsEnabled',
          fallback: true,
        );
        final notifications = NotificationService();
        if (enabled) {
          await notifications.scheduleRenewals(
            await subscriptions.getSubscriptions(),
          );
        } else {
          await notifications.cancelRenewals();
        }
      });
      return scanned;
    } catch (error) {
      debugPrint('Dues background task failed: ${error.runtimeType}');
      return false; // WorkManager retries transient failures.
    } finally {
      await database.close();
    }
  });
}

Future<void> initializeBackgroundTasks() async {
  if (!Platform.isAndroid) return;
  await Workmanager().initialize(callbackDispatcher);
  await _scheduleNextScan(DateTime.now());
  await Workmanager().cancelByUniqueName('dues-renewal-reconciliation');
}

Future<void> _scheduleNextScan(DateTime now, {DateTime? after}) {
  final boundary = after != null && after.isAfter(now) ? after : now;
  final today = dailySmsScanTime(boundary);
  final next = today.isAfter(boundary)
      ? today
      : dailySmsScanTime(boundary, daysFromToday: 1);
  final slot = next.millisecondsSinceEpoch;
  return Workmanager().registerOneOffTask(
    'dues-daily-sms-$slot',
    _dailyScanTask,
    inputData: {'slot': slot},
    initialDelay: next.difference(now) + const Duration(seconds: 1),
    existingWorkPolicy: ExistingWorkPolicy.keep,
  );
}
