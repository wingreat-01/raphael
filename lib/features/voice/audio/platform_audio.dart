import 'audio_output.dart';
import 'platform_audio_io.dart'
    if (dart.library.js_interop) 'platform_audio_web.dart';

/// Speaker for this platform: `audioplayers` natively, Web Audio in browsers.
AudioOutput createSpeaker() => platformSpeaker();
