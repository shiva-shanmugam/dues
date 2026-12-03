import 'package:drift/native.dart';
import 'package:dues/data/database/app_database.dart' hide Subscription;
import 'package:dues/data/repositories/drift_subscription_repository.dart';
import 'package:dues/data/repositories/drift_review_repository.dart';
import 'package:dues/data/services/sms_inbox_service.dart';
import 'package:dues/domain/models/subscription.dart';
import 'package:dues/domain/services/sms_import_service.dart';
import 'package:dues/parser/models/sms_message.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'SMS rescan retains manually adjusted fields and keeps source history',
    () async {
      final database = AppDatabase(executor: NativeDatabase.memory());
      addTearDown(database.close);
      final repository = DriftSubscriptionRepository(database);
      final reviews = DriftReviewRepository(database);
      final importer = SmsImportService(
        inbox: _Inbox(),
        repository: repository,
        reviewRepository: reviews,
      );
      await importer.import();
      final pending = (await reviews.getCandidates()).single;
      await repository.saveSubscription(
        Subscription(
          id: 'sms:netflix',
          name: pending.merchant,
          normalizedMerchant: pending.merchant,
          amount: pending.amount,
          currency: pending.currency,
          cycle: pending.cycle,
          nextDueDate: pending.nextDueDate,
        ),
      );
      await reviews.removeCandidate(pending.id);
      final original = (await repository.getSubscriptions()).single;
      await repository.saveSubscription(
        original.copyWith(
          name: 'Family Netflix',
          amount: 199.75,
          currency: 'USD',
          cycle: BillingCycle.yearly,
          nextDueDate: DateTime(2027, 2, 7),
          isAutoDetected: false,
        ),
      );
      await importer.import();
      final edited = (await repository.getSubscriptions()).single;
      expect(edited.name, 'Family Netflix');
      expect(edited.amount, 199.75);
      expect(edited.currency, 'USD');
      expect(edited.cycle, BillingCycle.yearly);
      expect(edited.nextDueDate, DateTime(2027, 2, 7));
      expect(await reviews.getCandidates(), isEmpty);
      expect(
        await repository.getRecentTransactionsForMerchant(
          edited.normalizedMerchant!,
        ),
        hasLength(2),
      );
    },
  );

  test(
    'daily rescan advances a tracked due date only after new debit evidence',
    () async {
      final database = AppDatabase(executor: NativeDatabase.memory());
      addTearDown(database.close);
      final repository = DriftSubscriptionRepository(database);
      final reviews = DriftReviewRepository(database);
      final inbox = _RollingInbox([_netflixMessage(9), _netflixMessage(10)]);
      final importer = SmsImportService(
        inbox: inbox,
        repository: repository,
        reviewRepository: reviews,
      );
      await importer.import();
      final pending = (await reviews.getCandidates()).single;
      await repository.saveSubscription(
        Subscription(
          id: 'sms:netflix',
          name: pending.merchant,
          normalizedMerchant: pending.merchant,
          amount: pending.amount,
          cycle: pending.cycle,
          nextDueDate: pending.nextDueDate,
        ),
      );
      await reviews.removeCandidate(pending.id);

      inbox.messages = [
        _netflixMessage(
          11,
          body: 'INR 649 will be debited for NETFLIX.COM on 05-11-2026.',
        ),
      ];
      await importer.import();
      expect(
        (await repository.getSubscriptions()).single.nextDueDate,
        DateTime(2026, 11, 5),
      );

      // The two earlier texts have scrolled out of the bounded inbox query.
      inbox.messages = [_netflixMessage(11)];
      await importer.import();
      expect(
        (await repository.getSubscriptions()).single.nextDueDate,
        DateTime(2026, 12, 5),
      );

      inbox.messages = [
        _netflixMessage(
          12,
          body: 'Auto-debit of INR 799 to NETFLIX.COM on 05-12-2026.',
        ),
      ];
      await importer.import();
      await importer.import();
      final renewed = (await repository.getSubscriptions()).single;
      expect(renewed.nextDueDate, DateTime(2027, 1, 5));
      expect(renewed.amount, 799);
    },
  );

  test(
    'rescan repairs an old auto-detected name containing Info P2A',
    () async {
      final database = AppDatabase(executor: NativeDatabase.memory());
      addTearDown(database.close);
      final repository = DriftSubscriptionRepository(database);
      final reviews = DriftReviewRepository(database);
      await repository.saveSubscription(
        Subscription(
          id: 'sms:deva-reddy-info',
          name: 'Deva Reddy Info',
          normalizedMerchant: 'Deva Reddy Info',
          amount: 500,
          cycle: BillingCycle.monthly,
          nextDueDate: DateTime(2026, 12, 8),
          isAutoDetected: true,
        ),
      );

      final importer = SmsImportService(
        inbox: _NarrationInbox(),
        repository: repository,
        reviewRepository: reviews,
      );
      await importer.import();

      final repaired = (await repository.getSubscriptions()).single;
      expect(repaired.id, 'sms:deva-reddy-info');
      expect(repaired.name, 'Deva Reddy');
      expect(repaired.normalizedMerchant, 'Deva Reddy');
      expect(
        await repository.getRecentTransactionsForMerchant('Deva Reddy'),
        hasLength(2),
      );
    },
  );
}

class _Inbox extends SmsInboxService {
  @override
  Future<List<SmsMessage>> readInbox({int limit = 2000}) async => [
    _netflixMessage(9),
    _netflixMessage(10),
  ];
}

SmsMessage _netflixMessage(int month, {String? body}) => SmsMessage(
  id: 'netflix-$month',
  sender: 'HDFC',
  body: body ?? 'INR 649 debited at NETFLIX.COM on 05-$month-2026.',
  receivedAt: DateTime(2026, month, 5),
);

class _RollingInbox extends SmsInboxService {
  _RollingInbox(this.messages);

  List<SmsMessage> messages;

  @override
  Future<List<SmsMessage>> readInbox({int limit = 2000}) async => messages;
}

class _NarrationInbox extends SmsInboxService {
  @override
  Future<List<SmsMessage>> readInbox({int limit = 2000}) async => [
    for (final month in [10, 11])
      SmsMessage(
        id: 'deva-$month',
        sender: 'AXISBK',
        body:
            'INR 500 sent from A/c XX1234 to DEVA REDDY on 08-$month-2026. '
            'Info: P2A/63451290877$month/deva@upi/UPI',
        receivedAt: DateTime(2026, month, 8),
      ),
  ];
}
