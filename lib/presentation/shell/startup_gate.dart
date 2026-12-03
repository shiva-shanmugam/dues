import 'dart:async';
import 'dart:io';

import 'package:dues/presentation/pages/sms_onboarding_page.dart';
import 'package:dues/presentation/providers/app_providers.dart';
import 'package:dues/presentation/providers/reminder_sync_provider.dart';
import 'package:dues/presentation/shell/app_shell.dart';
import 'package:dues/presentation/widgets/receipt_intro.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class StartupGate extends ConsumerStatefulWidget {
  const StartupGate({super.key});

  @override
  ConsumerState<StartupGate> createState() => _StartupGateState();
}

class _StartupGateState extends ConsumerState<StartupGate> {
  bool? _seenOnboarding;
  bool _loading = false;
  bool _refreshing = false;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refreshLocalState);
    unawaited(_loadState());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _loadState() async {
    final seen = await ref
        .read(localSettingsProvider)
        .getBool('smsOnboardingSeen');
    if (!mounted) return;
    setState(() => _seenOnboarding = seen);
    if (seen) unawaited(_refreshLocalState());
  }

  Future<void> _refreshLocalState() async {
    if (_seenOnboarding != true || _refreshing || !Platform.isAndroid) return;
    _refreshing = true;
    try {
      await ref.read(localSmsScanProvider).scanIfDue();
    } catch (error) {
      debugPrint('Dues SMS catch-up failed: ${error.runtimeType}');
    } finally {
      _refreshing = false;
    }
    if (!mounted) return;
    // A WorkManager engine can commit while this app's stream cache is alive.
    ref.invalidate(subscriptionsProvider);
    ref.invalidate(transactionsProvider);
    ref.invalidate(reviewCandidatesProvider);
    ref.invalidate(changeEventsProvider);
    ref.invalidate(lastSmsScanProvider);
    ref.invalidate(renewalNotificationsAllowedProvider);
    await ref.read(reminderSyncProvider).sync();
  }

  Future<void> _continue() async {
    setState(() => _loading = true);
    try {
      await ref
          .read(localSettingsProvider)
          .setBool('smsOnboardingSeen', value: true);
      if (!mounted) return;
      final inbox = ref.read(smsInboxProvider);
      final sms = ref.read(localSmsScanProvider);
      final notifications = ref.read(notificationServiceProvider);
      try {
        if (await inbox.requestPermission()) await sms.scanNow();
      } catch (error) {
        debugPrint('Dues initial SMS scan failed: ${error.runtimeType}');
      }
      if (!mounted) return;
      try {
        await notifications.requestPermission();
      } catch (error) {
        debugPrint(
          'Dues notification permission check failed: ${error.runtimeType}',
        );
      }
      if (!mounted) return;
      setState(() => _seenOnboarding = true);
      unawaited(_refreshLocalState());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ReceiptIntro(ready: _seenOnboarding != null, child: _content());
  }

  Widget _content() {
    if (_seenOnboarding == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!_seenOnboarding!) {
      return SmsOnboardingPage(onContinue: _continue, isLoading: _loading);
    }
    return const AppShell();
  }
}
