import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/local_settings.dart';
import 'voice_service.dart';

final voiceServiceProvider = Provider<VoiceService>((ref) => VoiceService());

final voiceSettingsProvider = NotifierProvider<VoiceSettingsController, VoiceSettings>(VoiceSettingsController.new);

class VoiceSettingsController extends Notifier<VoiceSettings> {
  @override
  VoiceSettings build() => ref.read(localSettingsProvider).voice;

  Future<void> update(VoiceSettings value) async {
    state = value;
    await ref.read(localSettingsProvider).setVoice(value);
  }

  /// "pl" albo "en": wybrany w ustawieniach albo język aplikacji.
  String speechLanguage(String appLanguage) => state.language ?? appLanguage;

  /// Kod dla syntezatora: pl-PL albo en-US.
  String languageTag(String appLanguage) => speechLanguage(appLanguage) == 'pl' ? 'pl-PL' : 'en-US';

  Future<void> applyTo(VoiceService voice, String appLanguage) => voice.apply(state, languageTag(appLanguage));
}
