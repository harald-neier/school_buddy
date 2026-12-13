import 'package:speech_to_text/speech_to_text.dart';

// The plugin is a singleton; its initialization callbacks are registered once.
final speechEngine = SpeechToText();
void Function(String)? voiceStatus;
void Function(String, bool)? voiceError;
Future<bool> initializeVoice({required void Function(String) status, required void Function(String, bool) error}) {
  voiceStatus = status;
  voiceError = error;
  return speechEngine.initialize(onStatus: (s) => voiceStatus?.call(s), onError: (e) => voiceError?.call(e.errorMsg, e.permanent));
}
