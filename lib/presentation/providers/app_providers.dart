import 'package:dues/data/database/app_database.dart'
    hide Subscription, ReviewCandidate, ChangeEvent;
import 'package:dues/data/repositories/drift_subscription_repository.dart';
import 'package:dues/data/repositories/drift_review_repository.dart';
import 'package:dues/data/services/local_settings_service.dart';
import 'package:dues/data/services/local_sms_scan.dart';
import 'package:dues/data/services/notification_service.dart';
import 'package:dues/data/services/sms_inbox_service.dart';
import 'package:dues/domain/models/subscription.dart';
import 'package:dues/domain/models/transaction_record.dart';
import 'package:dues/domain/repositories/subscription_repository.dart';
import 'package:dues/domain/repositories/review_repository.dart';
import 'package:dues/domain/models/review_candidate.dart';
import 'package:dues/domain/models/change_event.dart';
import 'package:dues/domain/services/sms_import_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final clockProvider = Provider<DateTime>((ref) => DateTime.now());

final databaseProvider = Provider<AppDatabase>((ref) {
  final database = AppDatabase();
  ref.onDispose(database.close);
  return database;
});

final repositoryProvider = Provider<SubscriptionRepository>((ref) {
  return DriftSubscriptionRepository(ref.watch(databaseProvider));
});

final reviewRepositoryProvider = Provider<ReviewRepository>((ref) {
  return DriftReviewRepository(ref.watch(databaseProvider));
});

final localSettingsProvider = Provider(
  (ref) => LocalSettingsService(ref.watch(databaseProvider)),
);
final smsInboxProvider = Provider((ref) => const SmsInboxService());
final notificationServiceProvider = Provider((ref) => NotificationService());
final smsImportServiceProvider = Provider(
  (ref) => SmsImportService(
    inbox: ref.watch(smsInboxProvider),
    repository: ref.watch(repositoryProvider),
    reviewRepository: ref.watch(reviewRepositoryProvider),
  ),
);

final localSmsScanProvider = Provider(
  (ref) => LocalSmsScan(
    ref.watch(databaseProvider),
    ref.watch(localSettingsProvider),
    ref.watch(smsImportServiceProvider),
  ),
);

final lastSmsScanProvider = StreamProvider<DateTime?>(
  (ref) => ref
      .watch(localSettingsProvider)
      .watchString(lastSmsScanSetting)
      .map((value) => DateTime.tryParse(value ?? '')?.toLocal()),
);

final renewalNotificationsAllowedProvider = FutureProvider<bool>(
  (ref) =>
      ref.watch(notificationServiceProvider).areRenewalNotificationsEnabled(),
);

final subscriptionsProvider = StreamProvider<List<Subscription>>((ref) {
  return ref.watch(repositoryProvider).watchSubscriptions();
});

final transactionsProvider = FutureProvider<List<TransactionRecord>>((ref) {
  return ref.watch(repositoryProvider).getTransactions();
});

final reviewCandidatesProvider = StreamProvider<List<ReviewCandidate>>((ref) {
  return ref.watch(reviewRepositoryProvider).watchCandidates();
});

final changeEventsProvider = StreamProvider<List<ChangeEvent>>((ref) {
  return ref.watch(reviewRepositoryProvider).watchChangeEvents();
});

class SelectedTabController extends Notifier<int> {
  @override
  int build() => 0;

  void select(int index) => state = index;
}

final selectedTabProvider = NotifierProvider<SelectedTabController, int>(
  SelectedTabController.new,
);
