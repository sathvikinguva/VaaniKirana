import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';

/// Voice-first text input.
/// * Android: dictate with Wispr Flow (its own keyboard/shortcut) straight into this field.
/// * Web: optional browser speech recognition when the browser supports it.
/// * Everywhere: the text is always editable and typing always works.
class VoiceInputField extends ConsumerStatefulWidget {
  const VoiceInputField({super.key, required this.controller, required this.hint, required this.onSubmit, this.busy = false, this.submitLabel = 'Go'});

  final TextEditingController controller;
  final String hint;
  final VoidCallback onSubmit;
  final bool busy;
  final String submitLabel;

  @override
  ConsumerState<VoiceInputField> createState() => _VoiceInputFieldState();
}

class _VoiceInputFieldState extends ConsumerState<VoiceInputField> {
  String _lang = 'te-IN';
  bool _listening = false;
  String? _voiceError;

  void _toggleListening() {
    final voice = ref.read(voiceServiceProvider);
    if (_listening) {
      voice.stop();
      setState(() => _listening = false);
      return;
    }
    setState(() {
      _listening = true;
      _voiceError = null;
    });
    voice.start(
      languageTag: _lang,
      onResult: (text, isFinal) {
        if (!mounted) return;
        widget.controller.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
      },
      onError: (message) {
        if (mounted) setState(() => _voiceError = message);
      },
      onEnd: () {
        if (mounted) setState(() => _listening = false);
      },
    );
  }

  @override
  void dispose() {
    if (_listening) ref.read(voiceServiceProvider).stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final voiceSupported = ref.watch(voiceServiceProvider).isSupported;
    final theme = Theme.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(
        key: const Key('voice-input'),
        controller: widget.controller,
        minLines: 2,
        maxLines: 4,
        maxLength: 500,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => widget.onSubmit(),
        decoration: InputDecoration(hintText: widget.hint, labelText: 'Speak or type'),
      ),
      Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (voiceSupported) ...[
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'te-IN', label: Text('తెలుగు')),
              ButtonSegment(value: 'en-IN', label: Text('English')),
            ],
            selected: {_lang},
            onSelectionChanged: _listening ? null : (s) => setState(() => _lang = s.first),
          ),
          FilledButton.tonalIcon(
            key: const Key('mic-button'),
            onPressed: widget.busy ? null : _toggleListening,
            icon: Icon(_listening ? Icons.stop : Icons.mic),
            label: Text(_listening ? 'Stop' : 'Speak'),
          ),
        ],
        FilledButton.icon(
          key: const Key('submit-voice'),
          onPressed: widget.busy || _listening ? null : widget.onSubmit,
          icon: widget.busy
              ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.auto_awesome),
          label: Text(widget.submitLabel),
        ),
      ]),
      const SizedBox(height: 6),
      Text(
        voiceSupported
            ? 'Tip: your browser\'s speech recognition is optional — you can always edit or type.'
            : (kIsWeb
                ? 'Speech recognition isn\'t available in this browser. Type, or dictate with Wispr Flow.'
                : 'Tap the box and dictate with Wispr Flow (open it from its keyboard or shortcut), or type.'),
        style: theme.textTheme.bodySmall,
      ),
      if (_voiceError != null) Text(_voiceError!, style: TextStyle(color: theme.colorScheme.error, fontSize: 12)),
    ]);
  }
}
