import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../audio/voice_controller.dart';
import '../audio/voice_service.dart';
import '../box/box_controller.dart';
import '../box/protocol.dart';
import '../core/theme/app_colors.dart';
import 'errors.dart';
import 'l10n.dart';
import 'widgets/app_sheet.dart';

/// Ustawienia pudełka (zapisywane w pudełku) i głosu (w tym telefonie).
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  double? _volume; // w trakcie przesuwania suwaka

  static const _repeatOptions = [0, 10, 15, 30, 60];

  Future<void> _run(Future<void> Function() action, {String? done}) async {
    try {
      await action();
      if (mounted && done != null) showToast(context, done);
    } catch (e) {
      if (mounted) showToast(context, errorMessage(context.l10n, errorCode(e)), error: true);
    }
  }

  Future<void> _rename(String current) async {
    final l10n = context.l10n;
    final controller = TextEditingController(text: current);
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.boxName),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: BoxLimits.maxNameBytes,
          decoration: InputDecoration(hintText: l10n.boxNameHint),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(l10n.cancel)),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, controller.text.trim()), child: Text(l10n.save)),
        ],
      ),
    );
    controller.dispose();
    if (name == null || !mounted) return;
    await _run(() => ref.read(boxControllerProvider.notifier).rename(name));
  }

  Future<void> _forgetPhones() async {
    final l10n = context.l10n;
    final ok = await showConfirmDialog(
      context,
      title: l10n.forgetPhonesTitle,
      message: l10n.forgetPhonesBody,
      confirmLabel: l10n.forgetPhonesConfirm,
      cancelLabel: l10n.cancel,
      icon: Icons.phonelink_erase_rounded,
    );
    if (!ok || !mounted) return;
    await _run(() => ref.read(boxControllerProvider.notifier).forgetOtherPhones(), done: l10n.forgetPhonesDone);
  }

  Future<void> _chooseAnotherBox() async {
    await ref.read(boxControllerProvider.notifier).forgetBox();
    if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
  }

  Future<void> _chooseVoice(String languageCode) async {
    final l10n = context.l10n;
    final service = ref.read(voiceServiceProvider);
    final voices = await service.voices(languageCode);
    if (!mounted) return;
    final current = ref.read(voiceSettingsProvider).voiceName;
    final picked = await showAppSheet<VoiceOption?>(
      context: context,
      title: l10n.voice,
      icon: Icons.record_voice_over_rounded,
      builder: (sheetContext) => ListView(
        shrinkWrap: true,
        children: [
          ListTile(
            leading: Icon(current == null ? Icons.check_circle_rounded : Icons.circle_outlined, color: AppColors.sky),
            title: Text(l10n.defaultVoice),
            onTap: () => Navigator.pop(sheetContext, const VoiceOption('', '')),
          ),
          if (voices.isEmpty)
            Padding(
              padding: const EdgeInsets.all(12),
              child: Text(l10n.noVoices, style: TextStyle(color: sheetContext.aac.inkSoft)),
            ),
          for (final voice in voices)
            ListTile(
              leading: Icon(voice.name == current ? Icons.check_circle_rounded : Icons.circle_outlined, color: AppColors.sky),
              title: Text(voice.name),
              subtitle: Text(voice.locale),
              onTap: () => Navigator.pop(sheetContext, voice),
            ),
        ],
      ),
    );
    if (picked == null) return;
    final settings = ref.read(voiceSettingsProvider);
    await ref.read(voiceSettingsProvider.notifier).update(
          picked.name.isEmpty
              ? settings.copyWith(clearVoice: true)
              : settings.copyWith(voiceName: picked.name, voiceLocale: picked.locale),
        );
  }

  Future<void> _testVoice() async {
    final appLanguage = context.languageCode;
    final notifier = ref.read(voiceSettingsProvider.notifier);
    final service = ref.read(voiceServiceProvider);
    await notifier.applyTo(service, appLanguage);
    final sample = notifier.speechLanguage(appLanguage) == 'pl' ? 'Cześć! Tak brzmi mój głos.' : 'Hi! This is how I sound.';
    await service.speak(sample);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final box = ref.watch(boxControllerProvider);
    final config = box.config;
    final ready = box.isReady;
    final voice = ref.watch(voiceSettingsProvider);
    final appLanguage = context.languageCode;
    final speechLanguage = voice.language ?? appLanguage;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.settings)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          SectionTitle(l10n.boxSection),
          if (config == null)
            Text(l10n.notConnected)
          else
            Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ListTile(
                      leading: const Icon(Icons.inventory_2_rounded),
                      title: Text(l10n.boxName),
                      subtitle: Text(box.displayName),
                      trailing: const Icon(Icons.edit_rounded),
                      enabled: ready,
                      onTap: () => _rename(config.name),
                    ),
                    ListTile(
                      leading: const Icon(Icons.volume_up_rounded),
                      title: Text(l10n.volume),
                      subtitle: Slider(
                        value: (_volume ?? config.volume.toDouble()).clamp(0, 100).toDouble(),
                        max: 100,
                        divisions: 20,
                        label: '${(_volume ?? config.volume.toDouble()).round()}%',
                        onChanged: ready ? (v) => setState(() => _volume = v) : null,
                        onChangeEnd: ready
                            ? (v) async {
                                await _run(() async {
                                  final notifier = ref.read(boxControllerProvider.notifier);
                                  await notifier.setVolume(v.round());
                                  await notifier.playTestSound();
                                });
                                if (mounted) setState(() => _volume = null);
                              }
                            : null,
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                      child: Text(l10n.repeatTitle, style: const TextStyle(fontWeight: FontWeight.w800)),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final seconds in _repeatOptions)
                            ChoiceChip(
                              label: Text(seconds == 0 ? l10n.repeatNever : l10n.repeatEvery(seconds)),
                              selected: config.repeatSeconds == seconds,
                              onSelected: ready
                                  ? (_) => _run(() => ref.read(boxControllerProvider.notifier).setRepeat(seconds))
                                  : null,
                            ),
                        ],
                      ),
                    ),
                    const Divider(),
                    ListTile(
                      leading: const Icon(Icons.phonelink_erase_rounded),
                      title: Text(l10n.forgetPhonesTitle),
                      subtitle: Text(l10n.forgetPhonesHint),
                      enabled: ready,
                      onTap: _forgetPhones,
                    ),
                    ListTile(
                      leading: const Icon(Icons.swap_horiz_rounded),
                      title: Text(l10n.chooseAnotherBox),
                      onTap: _chooseAnotherBox,
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                      child: Text(
                        l10n.boxInfo(
                          box.hello?.boxId ?? '',
                          config.firmware.isNotEmpty ? config.firmware : (box.hello?.firmware ?? '?'),
                          (config.freeBytes / 1024 / 1024).toStringAsFixed(1),
                        ),
                        style: TextStyle(color: context.aac.inkSoft, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          SectionTitle(l10n.voiceSection),
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                    child: Text(l10n.speechLanguage, style: const TextStyle(fontWeight: FontWeight.w800)),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: Wrap(
                      spacing: 8,
                      children: [
                        for (final lang in const ['pl', 'en'])
                          ChoiceChip(
                            label: Text(lang == 'pl' ? 'Polski' : 'English'),
                            selected: speechLanguage == lang,
                            onSelected: (_) => ref
                                .read(voiceSettingsProvider.notifier)
                                .update(voice.copyWith(language: lang, clearVoice: lang != speechLanguage)),
                          ),
                      ],
                    ),
                  ),
                  ListTile(
                    leading: const Icon(Icons.record_voice_over_rounded),
                    title: Text(l10n.voice),
                    subtitle: Text(voice.voiceName ?? l10n.defaultVoice),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => _chooseVoice(speechLanguage),
                  ),
                  ListTile(
                    leading: const Icon(Icons.speed_rounded),
                    title: Text(l10n.voiceRate),
                    subtitle: Slider(
                      value: voice.rate.clamp(0.1, 1.0).toDouble(),
                      min: 0.1,
                      max: 1.0,
                      divisions: 18,
                      onChanged: (v) => ref.read(voiceSettingsProvider.notifier).update(voice.copyWith(rate: v)),
                    ),
                  ),
                  ListTile(
                    leading: const Icon(Icons.graphic_eq_rounded),
                    title: Text(l10n.voicePitch),
                    subtitle: Slider(
                      value: voice.pitch.clamp(0.5, 2.0).toDouble(),
                      min: 0.5,
                      max: 2.0,
                      divisions: 15,
                      onChanged: (v) => ref.read(voiceSettingsProvider.notifier).update(voice.copyWith(pitch: v)),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: Row(
                      children: [
                        OutlinedButton.icon(
                          onPressed: _testVoice,
                          icon: const Icon(Icons.hearing_rounded),
                          label: Text(l10n.listen),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            l10n.voiceNote,
                            style: TextStyle(color: context.aac.inkSoft, fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
