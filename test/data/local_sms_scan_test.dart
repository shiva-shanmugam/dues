import 'package:drift/native.dart';
import 'package:dues/data/database/app_database.dart';
import 'package:dues/data/repositories/drift_review_repository.dart';
import 'package:dues/data/repositories/drift_subscription_repository.dart';
import 'package:dues/data/services/local_settings_service.dart';
import 'package:dues/data/services/local_sms_scan.dart';
import 'package:dues/data/services/sms_inbox_service.dart';
import 'package:dues/domain/services/sms_import_service.dart';
import 'package:dues/parser/models/sms_message.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the daily slot stays at 6 a.m. across a calendar boundary', () {
    final now = DateTime(2026, 12, 31, 19);
    expect(dailySmsScanTime(now), DateTime(2026, 12, 31, 6));
    expect(dailySmsScanTime(now, daysFromToday: 1), DateTime(2027, 1, 1, 6));
  });

  test(
    'a missed scan is retried and saved once after permission is granted',
    () async {
      final database = AppDatabase(executor: NativeDatabase.memory());
      addTearDown(database.close);
      final settings = LocalSettingsService(database);
      final inbox = _Inbox();
      final scan = LocalSmsScan(
        database,
        settings,
        SmsImportService(
          inbox: inbox,
          repository: DriftSubscriptionRepository(database),
          reviewRepository: DriftReviewRepository(database),
        ),
      );

      await scan.scanIfDue();
      expect(inbox.reads, 0);
      inbox.granted = true;
      inbox.fails = true;
      await expectLater(scan.scanIfDue(), throwsStateError);
      expect(
        await settings.getString(lastSmsScanSetting, fallback: ''),
        isEmpty,
      );

      inbox.fails = false;
      await scan.scanIfDue();
      expect(
        await settings.getString(lastSmsScanSetting, fallback: ''),
        isNotEmpty,
      );
      await scan.scanIfDue();
      expect(inbox.reads, 2);
    },
  );
}

class _Inbox extends SmsInboxService {
  int reads = 0;
  bool granted = false;
  bool fails = false;

  @override
  Future<bool> hasPermission() async => granted;

  @override
  Future<List<SmsMessage>> readInbox({int limit = 2000}) async {
    reads++;
    if (fails) throw StateError('No inbox available');
    return const [];
  }
}
