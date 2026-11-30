import 'voice_service.dart';

class _UnsupportedVoiceService implements VoiceService {
  @override
  bool get isSupported => false;

  @override
  bool get isListening => false;

  @override
  void start({required String languageTag, required void Function(String text, bool isFinal) onResult, required void Function(String message) onError, required void Function() onEnd}) {
    onError('Speech recognition is not available here. Use Wispr Flow or type your request.');
    onEnd();
  }

  @override
  void stop() {}
}

VoiceService createPlatformVoiceService() => _UnsupportedVoiceService();
