import 'package:dues/domain/models/subscription.dart';

class CommitmentOccurrence {
  const CommitmentOccurrence({
    required this.subscription,
    required this.dueDate,
  });

  final Subscription subscription;
  final DateTime dueDate;
}

abstract final class CommitmentSchedule {
  static List<CommitmentOccurrence> forMonth(
    Iterable<Subscription> subscriptions,
    DateTime month,
  ) {
    final start = DateTime(month.year, month.month);
    final end = DateTime(month.year, month.month + 1);
    final occurrences = <CommitmentOccurrence>[];

    for (final subscription in subscriptions.where((item) => !item.isPaused)) {
      final anchor = _dateOnly(subscription.nextDueDate);
      var index = _initialIndex(anchor, start, subscription.cycle);
      var due = subscription.cycle.dateFrom(anchor, index);

      while (due.isBefore(start)) {
        index++;
        due = subscription.cycle.dateFrom(anchor, index);
      }

      var guard = 0;
      while (due.isBefore(end) && guard++ < 8) {
        occurrences.add(
          CommitmentOccurrence(subscription: subscription, dueDate: due),
        );
        index++;
        due = subscription.cycle.dateFrom(anchor, index);
      }
    }

    occurrences.sort((a, b) {
      final byDate = a.dueDate.compareTo(b.dueDate);
      if (byDate != 0) return byDate;
      return a.subscription.name.compareTo(b.subscription.name);
    });
    return occurrences;
  }

  static int _initialIndex(
    DateTime anchor,
    DateTime monthStart,
    BillingCycle cycle,
  ) {
    return switch (cycle) {
      BillingCycle.weekly =>
        monthStart.difference(anchor).inDays ~/ cycle.days - 1,
      BillingCycle.monthly =>
        (monthStart.year - anchor.year) * 12 +
            monthStart.month -
            anchor.month -
            1,
      BillingCycle.quarterly =>
        ((monthStart.year - anchor.year) * 12 +
                    monthStart.month -
                    anchor.month) ~/
                3 -
            1,
      BillingCycle.yearly => monthStart.year - anchor.year - 1,
    };
  }

  static DateTime _dateOnly(DateTime date) =>
      DateTime(date.year, date.month, date.day);
}
