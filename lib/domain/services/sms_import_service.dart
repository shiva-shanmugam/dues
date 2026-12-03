import 'package:dues/domain/models/subscription.dart';
import 'package:dues/domain/models/transaction_record.dart';
import 'package:dues/domain/repositories/subscription_repository.dart';
import 'package:dues/domain/repositories/review_repository.dart';
import 'package:dues/domain/models/review_candidate.dart';
import 'package:dues/parser/recurrence_detector.dart';
import 'package:dues/parser/models/parsed_transaction.dart';
import 'package:dues/parser/sms_transaction_parser.dart';
import 'package:dues/data/services/sms_inbox_service.dart';

class SmsImportResult {
  const SmsImportResult({
    required this.messagesRead,
    required this.transactionsFound,
    required this.subscriptionsFound,
  });
  final int messagesRead;
  final int transactionsFound;
  final int subscriptionsFound;
}

class SmsImportService {
  SmsImportService({
    required this.inbox,
    required this.repository,
    required this.reviewRepository,
    this.parser = const SmsTransactionParser(),
    this.detector = const RecurrenceDetector(),
  });

  final SmsInboxService inbox;
  final SubscriptionRepository repository;
  final ReviewRepository reviewRepository;
  final SmsTransactionParser parser;
  final RecurrenceDetector detector;

  Future<SmsImportResult> import() async {
    final messages = await inbox.readInbox();
    final ignored = await repository.getIgnoredMerchants();
    final parsed = messages
        .map(parser.parse)
        .whereType<ParsedTransaction>()
        .where((item) => !ignored.contains(item.merchant.toLowerCase()))
        .toList();

    await repository.saveTransactions(
      parsed.map(
        (item) => TransactionRecord(
          id: item.messageId,
          sender: item.sender,
          body: item.rawBody,
          merchant: item.merchant,
          amount: item.amount,
          currency: item.currency,
          occurredAt: item.occurredAt,
          isDebit: item.isDebit,
          signal: item.signal?.name,
        ),
      ),
    );

    final history = await repository.getTransactions();
    final candidates =
        detector.detect(
          history
              .where(
                (item) =>
                    !ignored.contains(item.merchant.toLowerCase()) &&
                    !SmsTransactionParser.isUnconfirmedDebit(item.body),
              )
              .map(_fromRecord),
        )..sort(
          (a, b) =>
              b.latestCharge.occurredAt.compareTo(a.latestCharge.occurredAt),
        );
    final existing = await repository.getSubscriptions();
    final existingByMerchant = {
      for (final item in existing)
        if (item.normalizedMerchant != null)
          (item.normalizedMerchant!.toLowerCase(), item.currency): item,
    };
    final manuallyEditedMerchants = {
      for (final item in existing)
        if (item.normalizedMerchant != null && !item.isAutoDetected)
          item.normalizedMerchant!.toLowerCase(),
    };
    final claimedSubscriptionIds = <String>{};
    final reviewedIds = <String>{};
    for (final candidate in candidates) {
      final merchantKey = (
        candidate.merchant.toLowerCase(),
        candidate.currency,
      );
      final current =
          existingByMerchant[merchantKey] ??
          _legacyMetadataMatch(candidate, existing, claimedSubscriptionIds);
      if (current == null) {
        if (manuallyEditedMerchants.contains(merchantKey.$1)) continue;
        final id =
            'review:${_slug(candidate.merchant)}:${candidate.cycle.name}';
        if (!reviewedIds.add(id)) continue;
        await reviewRepository.saveCandidate(
          ReviewCandidate(
            id: id,
            merchant: candidate.merchant,
            amount: candidate.amount,
            currency: candidate.currency,
            cycle: candidate.cycle,
            nextDueDate: candidate.nextDueDate,
            occurrences: candidate.occurrences,
            signal: candidate.signal?.name,
          ),
        );
        continue;
      }
      existingByMerchant[merchantKey] = current;
      // A single trial verification charge cannot reset a tracked renewal.
      if (candidate.occurrences == 1 &&
          candidate.signal == RecurringSignal.freeTrial) {
        continue;
      }
      // A manually adjusted subscription retains its SMS history and custom
      // fields. Apply only the newest valid evidence to a tracked subscription.
      if (!claimedSubscriptionIds.add(current.id) || !current.isAutoDetected) {
        continue;
      }
      final cycle = candidate.occurrences == 1
          ? current.cycle
          : candidate.cycle;
      final charge = candidate.latestCharge;
      final nextDueDate = cycle.dateFrom(charge.occurredAt, 1);
      if (current.name == candidate.merchant &&
          current.normalizedMerchant == candidate.merchant &&
          current.amount == charge.amount &&
          current.cycle == cycle &&
          current.nextDueDate == nextDueDate) {
        continue;
      }
      await repository.saveSubscription(
        current.copyWith(
          name: candidate.merchant,
          normalizedMerchant: candidate.merchant,
          amount: charge.amount,
          cycle: cycle,
          nextDueDate: nextDueDate,
        ),
      );
    }

    return SmsImportResult(
      messagesRead: messages.length,
      transactionsFound: parsed.length,
      subscriptionsFound: candidates.length,
    );
  }

  ParsedTransaction _fromRecord(TransactionRecord record) => ParsedTransaction(
    messageId: record.id,
    sender: record.sender,
    rawBody: record.body,
    rawMerchant: record.merchant,
    merchant: record.merchant,
    amount: record.amount,
    currency: record.currency,
    occurredAt: record.occurredAt,
    isDebit: record.isDebit,
    signal: RecurringSignal.values.asNameMap()[record.signal],
  );

  Subscription? _legacyMetadataMatch(
    RecurringCandidate candidate,
    List<Subscription> existing,
    Set<String> claimedIds,
  ) {
    final candidateKey = candidate.merchant.toLowerCase();
    final possible = existing.where((item) {
      if (!item.isAutoDetected || claimedIds.contains(item.id)) return false;
      final oldKey = (item.normalizedMerchant ?? item.name).toLowerCase();
      final withoutMetadata = oldKey
          .replaceFirst(RegExp(r'\s+(?:info|p2[am])(?:\s+p2[am])?$'), '')
          .trim();
      final metadataOnly = RegExp(r'^(?:info\s+)?p2[am]$').hasMatch(oldKey);
      final sameIdentity = withoutMetadata == candidateKey || metadataOnly;
      final amountClose =
          (item.amount - candidate.amount).abs() <= candidate.amount * .02;
      return sameIdentity &&
          amountClose &&
          item.currency == candidate.currency &&
          item.cycle == candidate.cycle;
    }).toList();
    return possible.length == 1 ? possible.single : null;
  }

  String _slug(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-|-$'), '');
}
