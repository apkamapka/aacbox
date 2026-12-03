import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../audio/pcm.dart';
import '../audio/recorder_service.dart';
import '../audio/voice_controller.dart';
import '../audio/voice_service.dart';
import '../box/box_controller.dart';
import '../box/protocol.dart';
import '../core/theme/app_colors.dart';
import '../images/card_images.dart';
import '../symbols/symbol_catalog.dart';
import 'errors.dart';
import 'l10n.dart';
import 'learn_sheet.dart';
import 'symbol_picker_screen.dart';
import 'widgets/app_sheet.dart';
import 'widgets/card_picture.dart';

// Przygotowanie dźwięku w osobnym wątku (resampling bywa ciężki).
Uint8List _prepareSpeech(PcmAudio audio) => AudioPrep.forBox(audio, maxGain: 4.0);
Uint8List _prepareRecording(PcmAudio audio) => AudioPrep.forBox(audio, maxGain: 8.0);

/// Ustawienia jednej karty: obrazek, podpis i to, co mówi pudełko.
class CardEditorScreen extends ConsumerStatefulWidget {
  final String cardId;
  const CardEditorScreen({super.key, required this.cardId});

  @override
  ConsumerState<CardEditorScreen> createState() => _CardEditorScreenState();
}

class _CardEditorScreenState extends ConsumerState<CardEditorScreen> {
  late final BoxCard? _original;
  late final TextEditingController _label;
  late final TextEditingController _text;
  late String _symbol;
  late String _kind;
  Uint8List? _newPhoto;
  bool _removePhoto = false;

  late final VoiceService _voice;
  final RecorderService _recorder = RecorderService();
  final PreviewPlayer _preview = PreviewPlayer();
  StreamSubscription<dynamic>? _levelSub;
  Timer? _recordTimer;
  bool _recording = false;
  bool _preparingRecording = false;
  double _level = 0;
  Duration _recordElapsed = Duration.zero;
  Uint8List? _recordedPcm; // gotowe nagranie (16 kHz) do wysłania

  bool _saving = false;
  String? _status;
  double? _progress;

  @override
  void initState() {
    super.initState();
    _voice = ref.read(voiceServiceProvider);
    _original = ref.read(boxControllerProvider).config?.card(widget.cardId);
    final card = _original;
    _label = TextEditingController(text: card?.label ?? '');
    _text = TextEditingController(text: card?.text ?? '');
    _symbol = card?.symbol ?? '';
    _kind = card?.kind ?? 'tts';
  }

  @override
  void dispose() {
    _recordTimer?.cancel();
    _levelSub?.cancel();
    unawaited(_recorder.cancel().then((_) => _recorder.dispose()));
    unawaited(_preview.dispose());
    _label.dispose();
    _text.dispose();
    unawaited(_voice.stop());
    super.dispose();
  }

  bool get _isNew => _original == null;

  bool get _hasPhoto => _newPhoto != null || ((_original?.hasPhoto ?? false) && !_removePhoto);

  // ---------------------------------------------------------------------------
  // Obrazek
  // ---------------------------------------------------------------------------

  Future<void> _choosePicture() async {
    final l10n = context.l10n;
    final choice = await showAppSheet<String>(
      context: context,
      title: l10n.picture,
      icon: Icons.image_rounded,
      builder: (sheetContext) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: BigActionButton(
                  icon: Icons.grid_view_rounded,
                  label: l10n.fromLibrary,
                  color: AppColors.sky,
                  onTap: () => Navigator.pop(sheetContext, 'library'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: BigActionButton(
                  icon: Icons.photo_camera_rounded,
                  label: l10n.takePhoto,
                  color: AppColors.leaf,
                  onTap: () => Navigator.pop(sheetContext, 'camera'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: BigActionButton(
                  icon: Icons.photo_library_rounded,
                  label: l10n.fromGallery,
                  color: AppColors.grape,
                  onTap: () => Navigator.pop(sheetContext, 'gallery'),
                ),
              ),
            ],
          ),
          if (_hasPhoto || _symbol.isNotEmpty) ...[
            const SizedBox(height: 12),
            TextButton.icon(
              onPressed: () => Navigator.pop(sheetContext, 'remove'),
              icon: const Icon(Icons.delete_outline_rounded),
              label: Text(l10n.removePicture),
            ),
          ],
        ],
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'library':
        final symbol = await Navigator.of(context).push<AacSymbol>(
          MaterialPageRoute(builder: (_) => const SymbolPickerScreen()),
        );
        if (symbol == null || !mounted) return;
        final word = symbol.label(context.languageCode);
        setState(() {
          _symbol = symbol.key;
          _newPhoto = null;
          _removePhoto = true; // symbol zamiast zdjęcia
          if (_label.text.trim().isEmpty) _label.text = word;
          if (_text.text.trim().isEmpty) _text.text = word;
        });
      case 'camera':
      case 'gallery':
        try {
          final jpeg = await CardImages.pick(choice == 'camera' ? ImageSource.camera : ImageSource.gallery);
          if (jpeg == null || !mounted) return;
          setState(() {
            _newPhoto = jpeg;
            _symbol = '';
          });
        } catch (e) {
          if (mounted) showToast(context, l10n.photoFailed, error: true);
        }
      case 'remove':
        setState(() {
          _newPhoto = null;
          _removePhoto = true;
          _symbol = '';
        });
    }
  }

  // ---------------------------------------------------------------------------
  // Dźwięk
  // ---------------------------------------------------------------------------

  Future<void> _listenSpeech() async {
    final text = _speechText();
    if (text.isEmpty) {
      showToast(context, context.l10n.typeTextFirst, error: true);
      return;
    }
    await ref.read(voiceSettingsProvider.notifier).applyTo(_voice, context.languageCode);
    await _voice.speak(text);
  }

  String _speechText() {
    final text = _text.text.trim();
    return text.isNotEmpty ? text : _label.text.trim();
  }

  Future<void> _toggleRecording() async {
    if (_recording) {
      await _stopRecording();
    } else {
      await _startRecording();
    }
  }

  Future<void> _startRecording() async {
    await _preview.stop();
    final started = await _recorder.start();
    if (!mounted) return;
    if (!started) {
      showToast(context, context.l10n.micPermission, error: true);
      return;
    }
    final startedAt = DateTime.now();
    setState(() {
      _recording = true;
      _recordElapsed = Duration.zero;
      _level = 0;
    });
    _levelSub = _recorder.amplitude().listen((amp) {
      // dBFS -60…0 → 0…1
      final value = ((amp.current + 60) / 60).clamp(0.0, 1.0).toDouble();
      if (mounted) setState(() => _level = value);
    });
    _recordTimer = Timer.periodic(const Duration(milliseconds: 200), (timer) {
      final elapsed = DateTime.now().difference(startedAt);
      if (!mounted) return;
      setState(() => _recordElapsed = elapsed);
      if (elapsed >= const Duration(seconds: BoxLimits.maxAudioSeconds)) unawaited(_stopRecording());
    });
  }

  Future<void> _stopRecording() async {
    if (!_recording) return;
    _recordTimer?.cancel();
    _recordTimer = null;
    await _levelSub?.cancel();
    _levelSub = null;
    setState(() {
      _recording = false;
      _preparingRecording = true;
    });
    try {
      final audio = await _recorder.stop();
      if (audio == null) throw StateError('no audio');
      final pcm = await compute(_prepareRecording, audio);
      if (!mounted) return;
      if (pcm.isEmpty) {
        showToast(context, context.l10n.recordingSilent, error: true);
      } else {
        setState(() => _recordedPcm = pcm);
      }
    } catch (e) {
      if (mounted) showToast(context, context.l10n.recordingFailed, error: true);
    } finally {
      if (mounted) setState(() => _preparingRecording = false);
    }
  }

  Future<void> _playRecording() async {
    final pcm = _recordedPcm;
    if (pcm != null) await _preview.playPcm16(pcm);
  }

  Future<void> _playOnBox() async {
    try {
      await ref.read(boxControllerProvider.notifier).playOnBox(widget.cardId);
    } catch (e) {
      if (mounted) showToast(context, errorMessage(context.l10n, errorCode(e)), error: true);
    }
  }

  // ---------------------------------------------------------------------------
  // Zapis
  // ---------------------------------------------------------------------------

  Future<void> _save() async {
    final l10n = context.l10n;
    final controller = ref.read(boxControllerProvider.notifier);
    final original = _original;
    final label = _label.text.trim();
    final text = _text.text.trim();
    final speech = _speechText();

    if (_kind == 'tts' && speech.isEmpty) {
      showToast(context, l10n.typeTextFirst, error: true);
      return;
    }
    if (_kind == 'rec' && _recordedPcm == null && !(original != null && original.isRecording && original.hasAudio)) {
      showToast(context, l10n.recordFirst, error: true);
      return;
    }

    setState(() {
      _saving = true;
      _status = null;
      _progress = null;
    });
    try {
      Uint8List? audio;
      if (_kind == 'rec') {
        audio = _recordedPcm;
      } else {
        final needsSpeech = original == null ||
            !original.hasAudio ||
            original.kind != 'tts' ||
            original.text != text ||
            (text.isEmpty && original.label != label);
        if (needsSpeech) {
          setState(() => _status = l10n.preparingVoice);
          await ref.read(voiceSettingsProvider.notifier).applyTo(_voice, context.languageCode);
          final raw = await _voice.synthesize(speech);
          final pcm = await compute(_prepareSpeech, raw);
          if (pcm.isEmpty) throw StateError('tts-silent');
          audio = pcm;
        }
      }

      final PhotoChange photo;
      final newPhoto = _newPhoto;
      if (newPhoto != null) {
        photo = NewPhoto(newPhoto);
      } else if (_removePhoto && (original?.hasPhoto ?? false)) {
        photo = const RemovePhoto();
      } else {
        photo = const KeepPhoto();
      }

      if (!mounted) return;
      setState(() {
        _status = l10n.sendingToBox;
        _progress = audio == null ? null : 0.0;
      });
      await controller.saveCard(
        id: widget.cardId,
        label: label,
        text: text,
        symbol: _symbol,
        kind: _kind,
        audio: audio,
        photo: photo,
        onUploadProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      if (!mounted) return;
      showToast(context, l10n.saved);
      Navigator.of(context).pop();
    } catch (e) {
      debugPrint('aacbox: zapis karty: $e');
      if (!mounted) return;
      final String message;
      if (e is BoxException) {
        message = errorMessage(l10n, e.code);
      } else if (e is StateError || e is FormatException) {
        message = l10n.voiceFailed; // syntezator nie dał dźwięku
      } else {
        message = errorMessage(l10n, errorCode(e));
      }
      setState(() {
        _saving = false;
        _status = null;
        _progress = null;
      });
      showToast(context, message, error: true);
    }
  }

  Future<void> _delete() async {
    final l10n = context.l10n;
    final ok = await showConfirmDialog(
      context,
      title: l10n.deleteCardTitle,
      message: l10n.deleteCardBody,
      confirmLabel: l10n.delete,
      cancelLabel: l10n.cancel,
      destructive: true,
      icon: Icons.delete_outline_rounded,
    );
    if (!ok || !mounted) return;
    try {
      await ref.read(boxControllerProvider.notifier).deleteCard(widget.cardId);
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) showToast(context, errorMessage(l10n, errorCode(e)), error: true);
    }
  }

  Future<void> _writeNumberOnNewCard() async {
    final original = _original;
    if (original == null || !original.hasNumber) return;
    final result = await showLearnSheet(context, number: original.number);
    if (result != null && mounted) {
      showToast(context, context.l10n.replacementDone(original.number));
    }
  }

  // ---------------------------------------------------------------------------
  // Widok
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final box = ref.watch(boxControllerProvider);
    final original = _original;
    final number = original?.number ?? int.tryParse(widget.cardId) ?? 0;
    final ready = box.isReady;

    return Scaffold(
      appBar: AppBar(
        title: Text(_isNew ? l10n.newCard : l10n.editCard),
        actions: [
          if (!_isNew)
            PopupMenuButton<String>(
              onSelected: (value) {
                if (value == 'replace') _writeNumberOnNewCard();
                if (value == 'delete') _delete();
              },
              itemBuilder: (context) => [
                if (number > 0)
                  PopupMenuItem(
                    value: 'replace',
                    enabled: ready,
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.copy_rounded),
                      title: Text(l10n.replaceCard),
                    ),
                  ),
                PopupMenuItem(
                  value: 'delete',
                  enabled: ready,
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.delete_outline_rounded, color: AppColors.coralDeep),
                    title: Text(l10n.deleteCard),
                  ),
                ),
              ],
            ),
        ],
      ),
      body: AbsorbPointer(
        absorbing: _saving,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            Center(
              child: GestureDetector(
                onTap: _choosePicture,
                child: Container(
                  width: 190,
                  height: 190,
                  decoration: BoxDecoration(
                    color: context.aac.tileWindow,
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(color: context.aac.line, width: 2),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: CardPicture(
                          photoBytes: _newPhoto,
                          imageCrc: _removePhoto ? null : original?.imageCrc,
                          symbol: _symbol,
                          imagesVersion: box.imagesVersion,
                          iconSize: 64,
                        ),
                      ),
                      const Positioned(
                        right: 10,
                        bottom: 10,
                        child: CircleAvatar(
                          radius: 20,
                          backgroundColor: AppColors.sky,
                          child: Icon(Icons.edit_rounded, color: Colors.white, size: 20),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Center(
              child: Chip(
                avatar: const Icon(Icons.nfc_rounded, size: 18),
                label: Text(number > 0 ? l10n.cardNumber(number) : l10n.cardWithoutNumber),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _label,
              maxLength: BoxLimits.maxLabelChars,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(labelText: l10n.cardLabel, hintText: l10n.cardLabelHint),
            ),
            SectionTitle(l10n.whatBoxSays, padding: const EdgeInsets.fromLTRB(4, 8, 4, 10)),
            SegmentedButton<String>(
              segments: [
                ButtonSegment(value: 'tts', icon: const Icon(Icons.record_voice_over_rounded), label: Text(l10n.synthesizer)),
                ButtonSegment(value: 'rec', icon: const Icon(Icons.mic_rounded), label: Text(l10n.recording)),
              ],
              selected: {_kind},
              onSelectionChanged: (value) => setState(() => _kind = value.first),
            ),
            const SizedBox(height: 14),
            if (_kind == 'tts') ..._speechSection(context) else ..._recordingSection(context),
            const SizedBox(height: 24),
            if (_saving) ...[
              LinearProgressIndicator(value: _progress, minHeight: 6),
              const SizedBox(height: 10),
              Text(_status ?? '', textAlign: TextAlign.center, style: TextStyle(color: context.aac.inkSoft)),
              const SizedBox(height: 14),
            ],
            FilledButton.icon(
              onPressed: ready && !_saving && !_recording ? _save : null,
              icon: const Icon(Icons.save_rounded),
              label: Text(l10n.saveToBox),
            ),
            if (!ready) ...[
              const SizedBox(height: 8),
              Text(l10n.connectToSave, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.coralDeep)),
            ],
            if (!_isNew && (original?.hasAudio ?? false)) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: ready && !_saving ? _playOnBox : null,
                icon: const Icon(Icons.volume_up_rounded),
                label: Text(l10n.playOnBox),
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _speechSection(BuildContext context) {
    final l10n = context.l10n;
    return [
      TextField(
        controller: _text,
        maxLength: BoxLimits.maxTextChars,
        minLines: 2,
        maxLines: 4,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(labelText: l10n.speechText, hintText: l10n.speechTextHint),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          onPressed: _listenSpeech,
          icon: const Icon(Icons.hearing_rounded),
          label: Text(l10n.listen),
        ),
      ),
    ];
  }

  List<Widget> _recordingSection(BuildContext context) {
    final l10n = context.l10n;
    final original = _original;
    final seconds = (_recordElapsed.inMilliseconds / 1000).toStringAsFixed(1);
    final hasSavedRecording = original != null && original.isRecording && original.hasAudio;
    return [
      Center(
        child: SizedBox(
          width: 120,
          height: 120,
          child: Stack(
            alignment: Alignment.center,
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: 90 + 30 * (_recording ? _level : 0.0),
                height: 90 + 30 * (_recording ? _level : 0.0),
                decoration: BoxDecoration(
                  color: AppColors.coral.withValues(alpha: _recording ? 0.25 : 0.0),
                  shape: BoxShape.circle,
                ),
              ),
              SizedBox(
                width: 88,
                height: 88,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    shape: const CircleBorder(),
                    padding: EdgeInsets.zero,
                    backgroundColor: _recording ? AppColors.coralDeep : AppColors.coral,
                  ),
                  onPressed: _preparingRecording || _saving ? null : _toggleRecording,
                  child: _preparingRecording
                      ? const SizedBox(
                          width: 28,
                          height: 28,
                          child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white),
                        )
                      : Icon(_recording ? Icons.stop_rounded : Icons.mic_rounded, size: 40),
                ),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 8),
      Text(
        _recording
            ? l10n.recordingNow(seconds, BoxLimits.maxAudioSeconds)
            : (_recordedPcm != null
                ? l10n.recordingReady((_recordedPcm!.length / 32000).toStringAsFixed(1))
                : (hasSavedRecording ? l10n.recordingOnBox : l10n.tapToRecord)),
        textAlign: TextAlign.center,
        style: TextStyle(color: context.aac.inkSoft, fontWeight: FontWeight.w700),
      ),
      if (_recordedPcm != null && !_recording) ...[
        const SizedBox(height: 10),
        Center(
          child: OutlinedButton.icon(
            onPressed: _playRecording,
            icon: const Icon(Icons.play_arrow_rounded),
            label: Text(l10n.listen),
          ),
        ),
      ],
    ];
  }
}
