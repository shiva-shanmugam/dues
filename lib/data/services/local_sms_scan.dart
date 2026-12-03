import 'package:dues/data/database/app_database.dart';
import 'package:dues/data/services/local_settings_service.dart';
import 'package:dues/domain/services/sms_import_service.dart';

const lastSmsScanSetting = 'lastSmsScanAt';
const dailySmsScanHour = 6;

DateTime dailySmsScanTime(DateTime now, {int daysFromToday = 0}) =>
    DateTime(now.year, now.month, now.day + daysFromToday, dailySmsScanHour);

class LocalSmsScan {
  LocalSmsScan(this.database, this.settings, this.importer);

  final AppDatabase database;
  final LocalSettingsService settings;
  final SmsImportService importer;

  Future<SmsImportResult> scanNow() => database.serializedUpdate(_scan);

  Future<void> scanIfDue() async {
    if (!await importer.inbox.hasPermission()) return;
    await database.serializedUpdate(() async {
      final now = DateTime.now();
      final today = dailySmsScanTime(now);
      final latestSlot = now.isBefore(today)
          ? dailySmsScanTime(now, daysFromToday: -1)
          : today;
      final lastScan = DateTime.tryParse(
        await settings.getString(lastSmsScanSetting, fallback: ''),
      );
      if (lastScan == null ||
          lastScan.isBefore(latestSlot) ||
          lastScan.isAfter(now)) {
        await _scan();
      }
    });
  }

  Future<SmsImportResult> _scan() async {
    final started = DateTime.now();
    final result = await importer.import();
    await settings.setString(
      lastSmsScanSetting,
      started.toUtc().toIso8601String(),
    );
    return result;
  }
}
