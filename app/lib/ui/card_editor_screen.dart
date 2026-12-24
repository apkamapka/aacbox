import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../audio/adpcm.dart';
import '../audio/pcm.dart';
import '../audio/recorder_service.dart';
import '../audio/sound_import.dart';
import '../audio/voice_controller.dart';
import '../audio/voice_service.dart';
import '../box/box_controller.dart';
import '../box/protocol.dart';
import '../cloud/notifications_controller.dart';
import '../core/local_settings.dart';
import '../core/theme/app_colors.dart';
import '../images/card_images.dart';
import 'close_route.dart';
import 'errors.dart';
import 'l10n.dart';
import 'learn_sheet.dart';
import 'notifications_screen.dart';
import 'widgets/app_sheet.dart';
import 'widgets/card_picture.dart';

// Przygotowanie dźwięku w osobnym wątku (przeliczanie bywa ciężkie).
Int16List _prepareSpeech(PcmAudio audio) => AudioPrep.speech(audio);
BoxSound _pack((Int16List, bool) args) => BoxSound.from(args.$1, packed: args.$2);

/// Ustawienia jednej karty: obrazek, podpis i to, co gra pudełko.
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
  late SoundKind _kind;
  late bool _notify;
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
  Int16List? _recorded; // gotowe nagranie (16 kHz) do wysłania

  bool _picking = false;
  ImportedSound? _file; // nowy plik z telefonu

  Timer? _boxPlaying; // trwa odtwarzanie na pudełku

  bool _saving = false;
  bool _cancelled = false;
  String? _status;
  double? _progress;
  final Stopwatch _sending = Stopwatch();
  final GlobalKey _savingKey = GlobalKey();
  BuildContext? _cancelDialog; // otwarte pytanie „Przerwać zapisywanie?”

  @override
  void initState() {
    super.initState();
    _voice = ref.read(voiceServiceProvider);
    _original = ref.read(boxControllerProvider).config?.card(widget.cardId);
    final card = _original;
    _label = TextEditingController(text: card?.label ?? '');
    _text = TextEditingController(text: card?.kind == SoundKind.file ? '' : card?.text ?? '');
    _kind = card?.kind ?? SoundKind.speech;
    _notify = card?.notify ?? false;
  }

  @override
  void dispose() {
    _recordTimer?.cancel();
    _boxPlaying?.cancel();
    _levelSub?.cancel();
    unawaited(_recorder.cancel().then((_) => _recorder.dispose()));
    unawaited(_preview.dispose());
    if (_file != null) unawaited(SoundImport.cleanUp());
    _label.dispose();
    _text.dispose();
    unawaited(_voice.stop());
    super.dispose();
  }

  bool get _isNew => _original == null;

  bool get _hasPhoto => _newPhoto != null || ((_original?.hasPhoto ?? false) && !_removePhoto);

  /// Program pudełka 1.1: długie dźwięki, pliki i powiadomienia.
  bool get _isCurrent => ref.read(boxControllerProvider).isCurrent;

  Duration get _maxRecording => _isCurrent ? BoxLimits.maxSound : BoxLimits.oldMaxSound;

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
                  icon: Icons.photo_library_rounded,
                  label: l10n.fromGallery,
                  color: AppColors.sky,
                  onTap: () => Navigator.pop(sheetContext, 'gallery'),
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
                  icon: Icons.folder_rounded,
                  label: l10n.fromFile,
                  color: AppColors.grape,
                  onTap: () => Navigator.pop(sheetContext, 'file'),
                ),
              ),
            ],
          ),
          if (_hasPhoto) ...[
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
    if (choice == 'remove') {
      setState(() {
        _newPhoto = null;
        _removePhoto = true;
      });
      return;
    }
    try {
      final jpeg = await switch (choice) {
        'camera' => CardImages.pick(ImageSource.camera),
        'gallery' => CardImages.pick(ImageSource.gallery),
        _ => CardImages.pickFile(),
      };
      if (jpeg != null && mounted) setState(() => _newPhoto = jpeg);
    } catch (e) {
      debugPrint('aacbox: obrazek: $e');
      if (mounted) showToast(context, l10n.photoFailed, error: true);
    }
  }

  // ---------------------------------------------------------------------------
  // Dźwięk
  // ---------------------------------------------------------------------------

  Future<void> _chooseKind(SoundKind kind) async {
    if (kind == _kind || _recording) return;
    if (kind == SoundKind.file && !_isCurrent) {
      final version = ref.read(boxControllerProvider).hello?.firmware ?? '?';
      showToast(context, context.l10n.oldFirmware(version), error: true);
      return;
    }
    await _preview.stop();
    if (mounted) setState(() => _kind = kind);
  }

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
    final max = _maxRecording;
    _recordTimer = Timer.periodic(const Duration(milliseconds: 200), (timer) {
      final elapsed = DateTime.now().difference(startedAt);
      if (!mounted) return;
      setState(() => _recordElapsed = elapsed);
      if (elapsed >= max) unawaited(_stopRecording());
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
      final samples = await _recorder.stop(max: _maxRecording);
      if (samples == null) throw StateError('no audio');
      if (!mounted) return;
      if (samples.isEmpty) {
        showToast(context, context.l10n.recordingSilent, error: true);
      } else {
        setState(() => _recorded = samples);
      }
    } catch (e) {
      debugPrint('aacbox: nagranie: $e');
      if (mounted) showToast(context, context.l10n.recordingFailed, error: true);
    } finally {
      if (mounted) setState(() => _preparingRecording = false);
    }
  }

  Future<void> _pickFile() async {
    await _preview.stop();
    setState(() => _picking = true);
    try {
      final file = await SoundImport.pick();
      if (file == null || !mounted) return;
      setState(() {
        _file = file;
        if (_label.text.trim().isEmpty) {
          _label.text = file.name.characters.take(BoxLimits.maxLabelChars).toString();
        }
      });
    } on ImportException {
      if (mounted) showToast(context, context.l10n.fileUnreadable, error: true);
    } catch (e) {
      debugPrint('aacbox: wybór pliku: $e');
      if (mounted) showToast(context, context.l10n.fileUnreadable, error: true);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _togglePreview(Future<void> Function() play) async {
    if (_preview.playing.value) return _preview.stop();
    try {
      await play();
    } catch (e) {
      debugPrint('aacbox: odsłuch: $e');
      if (mounted) showToast(context, context.l10n.fileUnreadable, error: true);
    }
  }

  Future<void> _playOnBox(BoxCard card) async {
    final controller = ref.read(boxControllerProvider.notifier);
    final stopping = _boxPlaying != null;
    _boxPlaying?.cancel();
    setState(() => _boxPlaying = null);
    try {
      if (stopping) {
        await controller.stopOnBox();
      } else {
        await controller.playOnBox(card.id);
        if (!mounted) return;
        setState(() {
          _boxPlaying = Timer(card.duration + const Duration(milliseconds: 300), () {
            if (mounted) setState(() => _boxPlaying = null);
          });
        });
      }
    } catch (e) {
      if (mounted) showToast(context, errorMessage(context.l10n, errorCode(e)), error: true);
    }
  }

  // ---------------------------------------------------------------------------
  // Zapis
  // ---------------------------------------------------------------------------

  /// Czego brakuje, żeby zapisać kartę (null = wszystko jest).
  String? _missing(AppLocalizations l10n) {
    final original = _original;
    final hasSaved = original != null && original.kind == _kind && original.hasAudio;
    return switch (_kind) {
      SoundKind.speech => _speechText().isEmpty ? l10n.typeTextFirst : null,
      SoundKind.recording => _recorded == null && !hasSaved ? l10n.recordFirst : null,
      SoundKind.file => _file == null && !hasSaved ? l10n.chooseFileFirst : null,
    };
  }

  /// Nowy dźwięk do wysłania albo null, gdy zostaje ten z pudełka.
  Future<BoxSound?> _prepareSound(AppLocalizations l10n) async {
    switch (_kind) {
      case SoundKind.recording:
        final recorded = _recorded;
        if (recorded == null) return null;
        setState(() => _status = l10n.preparingSound);
        return compute(_pack, (recorded, _isCurrent));
      case SoundKind.file:
        final file = _file;
        if (file == null) return null;
        setState(() => _status = l10n.preparingSound);
        return SoundImport.prepare(file, onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        });
      case SoundKind.speech:
        final original = _original;
        final text = _text.text.trim();
        final label = _label.text.trim();
        final unchanged = original != null &&
            original.hasAudio &&
            original.kind == SoundKind.speech &&
            original.text == text &&
            (text.isNotEmpty || original.label == label);
        if (unchanged) return null;
        setState(() => _status = l10n.preparingVoice);
        await ref.read(voiceSettingsProvider.notifier).applyTo(_voice, context.languageCode);
        final samples = await compute(_prepareSpeech, await _voice.synthesize(_speechText()));
        if (samples.isEmpty) throw StateError('tts-silent');
        return compute(_pack, (samples, _isCurrent));
    }
  }

  /// Ile dźwięku jeszcze się zmieści (stary dźwięk tej karty ustąpi miejsca).
  bool _fits(BoxSound sound) {
    final available = _roomFor(ref.read(boxControllerProvider).config);
    if (sound.bytes.length <= available) return true;
    final seconds = available ~/ (Adpcm.fileBytes(AudioPrep.targetRate * 60) / 60);
    showToast(context, context.l10n.errNoRoom(clock(Duration(seconds: seconds))), error: true);
    return false;
  }

  int _roomFor(BoxConfig? config) {
    if (config == null) return 0;
    final free = config.freeBytes + (_original?.audioLength ?? 0) - 40000;
    return free < 0 ? 0 : (free * 0.99).toInt();
  }

  Future<void> _save() async {
    final l10n = context.l10n;
    final missing = _missing(l10n);
    if (missing != null) {
      showToast(context, missing, error: true);
      return;
    }
    await _preview.stop();
    if (!mounted) return;
    final controller = ref.read(boxControllerProvider.notifier);
    final settings = ref.read(localSettingsProvider);
    setState(() {
      _saving = true;
      _cancelled = false;
      _status = null;
      _progress = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _showSaving());
    try {
      final sound = await _prepareSound(l10n);
      if (!mounted) return;
      if (_cancelled) throw const BoxException('cancelled');
      if (sound != null && !_fits(sound)) return _saveFinished();

      final PhotoChange photo;
      final newPhoto = _newPhoto;
      if (newPhoto != null) {
        photo = NewPhoto(newPhoto);
      } else if (_removePhoto && (_original?.hasPhoto ?? false)) {
        photo = const RemovePhoto();
      } else {
        photo = const KeepPhoto();
      }

      setState(() {
        _status = l10n.sendingToBox;
        _progress = sound == null ? null : 0.0;
      });
      _sending
        ..reset()
        ..start();
      await controller.saveCard(
        id: widget.cardId,
        label: _label.text.trim(),
        text: _kind == SoundKind.file ? (_file?.name ?? _original?.text ?? '') : _text.text.trim(),
        kind: _kind,
        notify: _notify,
        sound: sound,
        photo: photo,
        isCancelled: () => _cancelled,
        onUploadProgress: (p) => _onUploadProgress(l10n, sound, p),
      );
      if (sound != null && sound.bytes.length > 200000) {
        await settings.setUploadSpeed(sound.bytes.length * 1000 ~/ _sending.elapsedMilliseconds);
      }
      if (!mounted) return;
      _closeCancelDialog();
      showToast(context, l10n.saved);
      closeRoute(context);
    } catch (e) {
      debugPrint('aacbox: zapis karty: $e');
      if (!mounted) return;
      _saveFinished();
      final String message;
      if (e is BoxException && e.code == 'cancelled' || e is ImportException && e.problem == ImportProblem.cancelled) {
        return;
      } else if (e is ImportException) {
        message = e.problem == ImportProblem.silent ? l10n.fileSilent : l10n.fileUnreadable;
      } else if (e is StateError || e is FormatException) {
        message = l10n.voiceFailed; // syntezator nie dał dźwięku
      } else {
        message = errorMessage(l10n, errorCode(e));
      }
      showToast(context, message, error: true);
    } finally {
      _sending.stop();
    }
  }

  /// Pasek postępu i „Przerwij” mają być widoczne w całości.
  void _showSaving() {
    final section = _savingKey.currentContext;
    if (section == null) return;
    unawaited(Scrollable.ensureVisible(
      section,
      duration: const Duration(milliseconds: 250),
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
    ));
  }

  void _saveFinished() {
    _closeCancelDialog();
    setState(() {
      _saving = false;
      _status = null;
      _progress = null;
    });
  }

  /// Zapisywanie się skończyło, więc nie ma już czego przerywać.
  void _closeCancelDialog() {
    final dialog = _cancelDialog;
    _cancelDialog = null;
    if (dialog != null && dialog.mounted) closeRoute(dialog, false);
  }

  void _onUploadProgress(AppLocalizations l10n, BoxSound? sound, double progress) {
    if (!mounted) return;
    setState(() {
      _progress = progress;
      // Po kilku sekundach wiadomo, jak szybko idzie.
      if (_sending.elapsed > const Duration(seconds: 4) && progress > 0.01) {
        final left = _sending.elapsed * ((1 - progress) / progress);
        _status = left.inSeconds < 5 ? l10n.sendingToBox : l10n.sendingLeft(roughTime(l10n, left));
      }
    });
  }

  Future<void> _confirmCancel() async {
    final l10n = context.l10n;
    final stop = await showConfirmDialog(
      context,
      title: l10n.cancelSendingTitle,
      message: l10n.cancelSendingBody,
      confirmLabel: l10n.cancelSending,
      cancelLabel: l10n.keepSending,
      icon: Icons.cancel_outlined,
      onOpen: (dialog) => _cancelDialog = dialog,
    );
    if (!stop || !mounted || !_saving) return;
    setState(() => _cancelled = true);
    unawaited(SoundImport.cancelPrepare());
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
      if (mounted) closeRoute(context);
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

    return PopScope(
      canPop: !_saving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_confirmCancel());
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_isNew ? l10n.newCard : l10n.editCard),
          actions: [
            if (!_isNew && !_saving)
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
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            AbsorbPointer(
              absorbing: _saving,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _picture(context, box),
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
                  SectionTitle(l10n.whatBoxPlays, padding: const EdgeInsets.fromLTRB(4, 8, 4, 10)),
                  _kindButtons(l10n),
                  const SizedBox(height: 16),
                  ...switch (_kind) {
                    SoundKind.speech => _speechSection(context),
                    SoundKind.recording => _recordingSection(context),
                    SoundKind.file => _fileSection(context),
                  },
                  if (box.isCurrent) ...[
                    const SizedBox(height: 16),
                    _notifySection(context, box),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 24),
            if (_saving)
              _savingSection(context)
            else if (ready)
              FilledButton.icon(
                onPressed: !_recording && !_preparingRecording ? _save : null,
                icon: const Icon(Icons.save_rounded),
                label: Text(l10n.saveToBox),
              )
            else ...[
              FilledButton.icon(
                onPressed: box.phase == BoxPhase.connecting
                    ? null
                    : () => ref.read(boxControllerProvider.notifier).reconnect(),
                icon: const Icon(Icons.bluetooth_searching_rounded),
                label: Text(box.phase == BoxPhase.connecting ? l10n.connecting : l10n.reconnect),
              ),
              const SizedBox(height: 8),
              Text(l10n.connectToSave, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.coralDeep)),
            ],
            if (original != null && original.hasAudio && !_saving) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: ready ? () => _playOnBox(original) : null,
                icon: Icon(_boxPlaying != null ? Icons.stop_rounded : Icons.volume_up_rounded),
                label: Text(_boxPlaying != null ? l10n.stop : l10n.playOnBox),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _picture(BuildContext context, BoxState box) {
    return Center(
      child: GestureDetector(
        onTap: _choosePicture,
        child: Container(
          width: 190,
          height: 190,
          decoration: BoxDecoration(
            color: context.aac.tileWindow,
            borderRadius: BorderRadius.circular(28),
          ),
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: context.aac.line, width: 2),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              Positioned.fill(
                child: CardPicture(
                  photoBytes: _newPhoto,
                  imageCrc: _removePhoto ? null : _original?.imageCrc,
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
    );
  }

  Widget _kindButtons(AppLocalizations l10n) {
    Widget button(SoundKind kind, IconData icon, String label, Color color) => Expanded(
          child: BigActionButton(
            icon: icon,
            label: label,
            color: color,
            filled: _kind == kind,
            onTap: () => _chooseKind(kind),
          ),
        );
    return Row(
      children: [
        button(SoundKind.speech, Icons.record_voice_over_rounded, l10n.synthesizer, AppColors.sky),
        const SizedBox(width: 10),
        button(SoundKind.recording, Icons.mic_rounded, l10n.recording, AppColors.coral),
        const SizedBox(width: 10),
        button(SoundKind.file, Icons.music_note_rounded, l10n.soundFromFile, AppColors.grape),
      ],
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
    final recorded = _recorded;
    final saved = original != null && original.kind == SoundKind.recording && original.hasAudio;
    final String status;
    if (_recording) {
      status = l10n.recordingNow(clock(_recordElapsed));
    } else if (recorded != null) {
      status = l10n.recordingReady(clock(_samplesTime(recorded.length)));
    } else if (saved) {
      status = l10n.recordingOnBox(clock(original.duration));
    } else {
      status = l10n.tapToRecord(roughTime(l10n, _maxRecording));
    }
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
        status,
        textAlign: TextAlign.center,
        style: TextStyle(color: context.aac.inkSoft, fontWeight: FontWeight.w700),
      ),
      if (recorded != null && !_recording) ...[
        const SizedBox(height: 10),
        Center(child: _previewButton(() => _preview.playSamples(recorded))),
        ..._soundNotes(context, _samplesTime(recorded.length)),
      ],
    ];
  }

  List<Widget> _fileSection(BuildContext context) {
    final l10n = context.l10n;
    final file = _file;
    final original = _original;
    final saved = original != null && original.kind == SoundKind.file && original.hasAudio;
    final soft = TextStyle(color: context.aac.inkSoft, fontWeight: FontWeight.w600);
    if (file == null) {
      return [
        if (saved) ...[
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            leading: const Icon(Icons.music_note_rounded, color: AppColors.grape),
            title: Text(l10n.fileOnBox(original.text, clock(original.duration))),
          ),
          const SizedBox(height: 6),
        ],
        OutlinedButton.icon(
          onPressed: _picking ? null : _pickFile,
          icon: _picking
              ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5))
              : const Icon(Icons.folder_open_rounded),
          label: Text(saved ? l10n.changeFile : l10n.chooseFile),
        ),
        const SizedBox(height: 8),
        Text(l10n.fileHint, textAlign: TextAlign.center, style: soft),
      ];
    }
    final total = file.total.inMilliseconds.toDouble();
    return [
      Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
        decoration: BoxDecoration(
          color: context.aac.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: context.aac.line, width: 1.5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.music_note_rounded, color: AppColors.grape),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    file.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
                  ),
                ),
                const SizedBox(width: 10),
                Text(clock(file.total), style: soft),
              ],
            ),
            RangeSlider(
              min: 0,
              max: total,
              values: RangeValues(
                file.start.inMilliseconds.toDouble().clamp(0, total).toDouble(),
                file.end.inMilliseconds.toDouble().clamp(0, total).toDouble(),
              ),
              onChanged: (range) => setState(() {
                _file = file.withRange(
                  Duration(milliseconds: range.start.round()),
                  Duration(milliseconds: range.end.round()),
                );
              }),
              onChangeStart: (_) => unawaited(_preview.stop()),
            ),
            Text(
              l10n.fileRange(clock(file.start), clock(file.end), clock(file.length)),
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 10,
              runSpacing: 8,
              children: [
                _previewButton(() => _preview.playFile(file.path, start: _file!.start, end: _file!.end)),
                OutlinedButton.icon(
                  style: _compact,
                  onPressed: _picking ? null : _pickFile,
                  icon: const Icon(Icons.folder_open_rounded),
                  label: Text(l10n.changeFile),
                ),
              ],
            ),
          ],
        ),
      ),
      if (file.total > BoxLimits.maxSound) ...[
        const SizedBox(height: 10),
        Text(l10n.fileTooLong, textAlign: TextAlign.center, style: soft),
      ],
      ..._soundNotes(context, file.length),
    ];
  }

  // Węższe marginesy: dwa przyciski mieszczą się obok siebie.
  static final ButtonStyle _compact = OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 14));

  /// Odsłuch w telefonie. Podczas grania pokazuje czas i zatrzymuje.
  Widget _previewButton(Future<void> Function() play) {
    return ListenableBuilder(
      listenable: Listenable.merge([_preview.playing, _preview.position]),
      builder: (context, _) {
        final playing = _preview.playing.value;
        return OutlinedButton.icon(
          style: _compact,
          onPressed: () => _togglePreview(play),
          icon: Icon(playing ? Icons.stop_rounded : Icons.play_arrow_rounded),
          label: Text(playing ? clock(_preview.position.value) : context.l10n.listen),
        );
      },
    );
  }

  /// Co warto wiedzieć o długim dźwięku.
  List<Widget> _soundNotes(BuildContext context, Duration length) {
    final l10n = context.l10n;
    if (length <= BoxLimits.longSound) return const [];
    final speed = ref.read(localSettingsProvider).uploadSpeed;
    final bytes = Adpcm.fileBytes(length.inMilliseconds * AudioPrep.targetRate ~/ 1000);
    final estimate = Duration(seconds: bytes ~/ speed);
    return [
      const SizedBox(height: 10),
      Text(
        [
          if (estimate.inSeconds >= 15) l10n.sendEstimate(roughTime(l10n, estimate)),
          l10n.longSoundNote,
        ].join('\n'),
        textAlign: TextAlign.center,
        style: TextStyle(color: context.aac.inkSoft, fontWeight: FontWeight.w600),
      ),
    ];
  }

  Widget _notifySection(BuildContext context, BoxState box) {
    final l10n = context.l10n;
    ref.watch(notificationsProvider);
    final linked = ref.read(notificationsProvider.notifier).forDevice(box.deviceId) != null;
    final configured = linked && (box.net?.hasWifi ?? false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          secondary: Icon(
            _notify ? Icons.notifications_active_rounded : Icons.notifications_none_rounded,
            color: _notify ? AppColors.coral : null,
          ),
          title: Text(l10n.notifyCaregiver),
          subtitle: Text(l10n.notifyCaregiverHint),
          value: _notify,
          onChanged: (value) => setState(() => _notify = value),
        ),
        if (_notify && !configured)
          TextButton.icon(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const NotificationsScreen()),
            ),
            icon: const Icon(Icons.settings_rounded, size: 20),
            label: Text(l10n.notifyNotReady),
          ),
      ],
    );
  }

  Widget _savingSection(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      key: _savingKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(value: _progress, minHeight: 8),
        ),
        const SizedBox(height: 10),
        Text(_status ?? '', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text(l10n.keepPhoneClose, textAlign: TextAlign.center, style: TextStyle(color: context.aac.inkSoft)),
        const SizedBox(height: 14),
        OutlinedButton(onPressed: _cancelled ? null : _confirmCancel, child: Text(l10n.cancelSending)),
      ],
    );
  }

  static Duration _samplesTime(int samples) => Duration(milliseconds: samples * 1000 ~/ AudioPrep.targetRate);
}
