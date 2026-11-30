import 'voice_service_stub.dart' if (dart.library.js_interop) 'voice_service_web.dart' as impl;

/// Optional speech input. On the web this wraps the browser SpeechRecognition API
/// when present. On Android, dictation comes from Wispr Flow (or any keyboard) typing
/// into the text field, so this service reports unsupported.
abstract class VoiceService {
  bool get isSupported;
  bool get isListening;

  /// [languageTag] e.g. 'te-IN' or 'en-IN'.
  void start({required String languageTag, required void Function(String text, bool isFinal) onResult, required void Function(String message) onError, required void Function() onEnd});

  void stop();
}

VoiceService createVoiceService() => impl.createPlatformVoiceService();
