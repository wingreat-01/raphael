import 'audio_output.dart';
import 'web_audio.dart';

AudioOutput platformSpeaker() => WebAudioOutput();
