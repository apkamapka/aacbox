import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../box/box_controller.dart';
import '../box/protocol.dart';
import '../cloud/notifications_controller.dart';
import '../core/local_settings.dart';
import '../core/theme/app_colors.dart';
import 'errors.dart';
import 'l10n.dart';
import 'widgets/app_sheet.dart';
import 'wifi_sheet.dart';

/// Powiadomienia: Wi-Fi pudełka, ten telefon i przypomnienia.
class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key});

  @override
  ConsumerState<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  late final TextEditingController _name = TextEditingController(text: ref.read(localSettingsProvider).phoneName);
  final FocusNode _nameFocus = FocusNode();
  bool _busy = false;

  static const _remindOptions = [60, 120, 300, 600, 0];
  static const _snoozeOptions = [300, 600, 900, 1800, 0];

  @override
  void initState() {
    super.initState();
    _nameFocus.addListener(() {
      if (!_nameFocus.hasFocus) unawaited(_saveName());
    });
  }

  @override
  void dispose() {
    _nameFocus.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      if (mounted) showToast(context, errorMessage(context.l10n, errorCode(e)), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveName() async {
    if (_name.text.trim() == ref.read(localSettingsProvider).phoneName) return;
    await _run(() => ref.read(notificationsProvider.notifier).setPhoneName(_name.text));
  }

  Future<void> _toggle(bool on) => _run(() async {
        final notifications = ref.read(notificationsProvider.notifier);
        if (on) {
          await ref.read(localSettingsProvider).setPhoneName(_name.text);
          if (!mounted) return;
          final serverReady = await notifications.enable(context.languageCode);
          if (mounted && !serverReady) showToast(context, context.l10n.errServerNoFirebase, error: true);
        } else {
          final linked = notifications.forDevice(ref.read(boxControllerProvider).deviceId);
          if (linked != null) await notifications.disable(linked);
        }
      });

  Future<void> _sendTest() async {
    final l10n = context.l10n;
    if (!(ref.read(boxControllerProvider).net?.online ?? false)) {
      showToast(context, l10n.testNeedsWifi, error: true);
      return;
    }
    await _run(() async {
      await ref.read(boxControllerProvider.notifier).sendTestNotification();
      if (mounted) showToast(context, l10n.testSent);
    });
  }

  String _seconds(AppLocalizations l10n, int seconds) =>
      seconds == 0 ? l10n.repeatNever : l10n.durationMinutes(seconds ~/ 60);

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final box = ref.watch(boxControllerProvider);
    ref.watch(notificationsProvider);
    final linked = ref.read(notificationsProvider.notifier).forDevice(box.deviceId) != null;
    final config = box.config;
    final net = box.net ?? const BoxNet();
    final ready = box.isReady && !_busy;
    final soft = TextStyle(color: context.aac.inkSoft, fontWeight: FontWeight.w600);

    Widget options(List<int> values, int current, Future<void> Function(int seconds) save) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final seconds in values)
                ChoiceChip(
                  label: Text(_seconds(l10n, seconds)),
                  selected: current == seconds,
                  onSelected: ready ? (_) => _run(() => save(seconds)) : null,
                ),
            ],
          ),
        );

    return Scaffold(
      appBar: AppBar(title: Text(l10n.notifications)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          if (!box.isReady)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(l10n.notConnected, style: const TextStyle(color: AppColors.coralDeep, fontWeight: FontWeight.w700)),
            ),
          SectionTitle(l10n.boxWifi),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: Icon(
                    net.online ? Icons.wifi_rounded : Icons.wifi_off_rounded,
                    color: net.online ? AppColors.leaf : null,
                  ),
                  title: Text(net.hasWifi ? net.ssid : l10n.wifiNone),
                  subtitle: Text(net.hasWifi ? wifiStateText(l10n, net) : l10n.wifiChoose),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  enabled: ready,
                  onTap: () => showWifiSheet(context),
                ),
                if (net.online && net.server.isNotEmpty)
                  ListTile(
                    leading: Icon(
                      net.server == 'ok' ? Icons.cloud_done_rounded : Icons.cloud_off_rounded,
                      color: net.server == 'ok' ? AppColors.leaf : AppColors.coralDeep,
                    ),
                    title: Text(net.server == 'ok' ? l10n.serverOk : l10n.serverFail),
                  ),
              ],
            ),
          ),
          SectionTitle(l10n.thisPhone),
          Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SwitchListTile(
                  secondary: Icon(
                    linked ? Icons.notifications_active_rounded : Icons.notifications_off_rounded,
                    color: linked ? AppColors.leaf : null,
                  ),
                  title: Text(l10n.receiveNotifications),
                  subtitle: Text(l10n.receiveNotificationsHint),
                  value: linked,
                  onChanged: ready || (linked && !_busy) ? _toggle : null,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  child: TextField(
                    controller: _name,
                    focusNode: _nameFocus,
                    maxLength: 30,
                    textCapitalization: TextCapitalization.words,
                    decoration: InputDecoration(
                      labelText: l10n.yourName,
                      hintText: l10n.yourNameHint,
                      helperText: l10n.yourNameHelp,
                      helperMaxLines: 2,
                      counterText: '',
                    ),
                    onSubmitted: (_) => _nameFocus.unfocus(),
                  ),
                ),
              ],
            ),
          ),
          SectionTitle(l10n.reminders),
          Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                  child: Text(l10n.remindEvery, style: const TextStyle(fontWeight: FontWeight.w800)),
                ),
                options(
                  _remindOptions,
                  config?.remindSeconds ?? 120,
                  (s) => ref.read(boxControllerProvider.notifier).setReminders(remindSeconds: s),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  child: Text(l10n.remindAfterAck, style: const TextStyle(fontWeight: FontWeight.w800)),
                ),
                options(
                  _snoozeOptions,
                  config?.snoozeSeconds ?? 300,
                  (s) => ref.read(boxControllerProvider.notifier).setReminders(snoozeSeconds: s),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: ready && linked ? _sendTest : null,
            icon: const Icon(Icons.send_rounded),
            label: Text(l10n.sendTest),
          ),
          const SizedBox(height: 10),
          Text(l10n.whichCards, textAlign: TextAlign.center, style: soft),
        ],
      ),
    );
  }
}
