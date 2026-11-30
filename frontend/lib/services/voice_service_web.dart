import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'voice_service.dart';

/// Browser SpeechRecognition (feature-detected). Support varies by browser;
/// manual typing always remains available.
class _BrowserVoiceService implements VoiceService {
  JSObject? _recognition;
  bool _listening = false;

  JSFunction? get _ctor {
    final g = globalContext;
    if (g.has('SpeechRecognition')) return g['SpeechRecognition'] as JSFunction;
    if (g.has('webkitSpeechRecognition')) return g['webkitSpeechRecognition'] as JSFunction;
    return null;
  }

  @override
  bool get isSupported => _ctor != null;

  @override
  bool get isListening => _listening;

  @override
  void start({required String languageTag, required void Function(String text, bool isFinal) onResult, required void Function(String message) onError, required void Function() onEnd}) {
    final ctor = _ctor;
    if (ctor == null) {
      onError('This browser does not support speech recognition. Please type instead.');
      onEnd();
      return;
    }
    stop();
    final rec = ctor.callAsConstructor<JSObject>();
    rec['lang'] = languageTag.toJS;
    rec['interimResults'] = true.toJS;
    rec['continuous'] = false.toJS;
    rec['maxAlternatives'] = 1.toJS;

    rec['onresult'] = ((JSObject event) {
      final results = event['results'] as JSObject;
      final length = (results['length'] as JSNumber).toDartInt;
      final buffer = StringBuffer();
      var isFinal = false;
      for (var i = 0; i < length; i++) {
        final result = results[i.toString()] as JSObject;
        final alt = result['0'] as JSObject;
        buffer.write((alt['transcript'] as JSString).toDart);
        isFinal = (result['isFinal'] as JSBoolean).toDart;
      }
      onResult(buffer.toString().trim(), isFinal);
    }).toJS;

    rec['onerror'] = ((JSObject event) {
      final code = (event['error'] as JSString?)?.toDart ?? 'unknown';
      onError(switch (code) {
        'not-allowed' || 'service-not-allowed' => 'Microphone permission was denied. Allow it in the browser or type instead.',
        'no-speech' => 'No speech was detected. Please try again.',
        'audio-capture' => 'No microphone was found.',
        'network' => 'Speech service network error. Please type instead.',
        'language-not-supported' => 'This language is not supported by your browser\'s speech service.',
        _ => 'Speech recognition failed ($code). Please type instead.',
      });
    }).toJS;

    rec['onend'] = (() {
      _listening = false;
      onEnd();
    }).toJS;

    _recognition = rec;
    _listening = true;
    try {
      rec.callMethod('start'.toJS);
    } catch (_) {
      _listening = false;
      onError('Could not start speech recognition. Please type instead.');
      onEnd();
    }
  }

  @override
  void stop() {
    final rec = _recognition;
    if (rec != null && _listening) {
      rec.callMethod('stop'.toJS);
    }
    _listening = false;
  }
}

VoiceService createPlatformVoiceService() => _BrowserVoiceService();
