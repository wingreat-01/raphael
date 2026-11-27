import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Online AI services RAPHAEL can use. After [AiSettings.first], the others
/// are asked in this order: Groq, OpenRouter, Gemini.
enum AiProviderId {
  groq('Groq'),
  openRouter('OpenRouter'),
  gemini('Gemini');

  const AiProviderId(this.label);
  final String label;
}

/// Per-service choice. API keys are stored separately, encrypted (AiKeys).
@immutable
class ProviderSettings {
  const ProviderSettings({this.enabled = true, this.model = ''});

  final bool enabled;

  /// Model id at that service. Empty = pick a suitable one automatically.
  final String model;

  ProviderSettings copyWith({bool? enabled, String? model}) =>
      ProviderSettings(enabled: enabled ?? this.enabled, model: model ?? this.model);
}

/// User-tunable assistant settings, persisted locally.
@immutable
class AiSettings {
  const AiSettings({
    this.temperature = 0.7,
    this.maxTokens = 1024,
    this.addressAsMaster = true,
    this.memoryEnabled = true,
    this.autoMemory = true,
    this.providers = const {
      AiProviderId.groq: ProviderSettings(),
      AiProviderId.openRouter: ProviderSettings(),
      AiProviderId.gemini: ProviderSettings(),
    },
    this.first = AiProviderId.groq,
    this.askBeforeActing = false,
    this.personalFeatures = false,
  });

  final double temperature;
  final int maxTokens;
  final bool addressAsMaster;

  /// Use saved memories when answering.
  final bool memoryEnabled;

  /// Learn new memories and conversation summaries automatically.
  final bool autoMemory;

  final Map<AiProviderId, ProviderSettings> providers;

  /// The service asked first; the other answers when it hits a limit.
  final AiProviderId first;

  /// Reminders, events, tasks and notes wait for Confirm. Off: they are
  /// done at once (replies to messages are always confirmed).
  final bool askBeforeActing;

  /// Owner-only extras (travel times), unlocked by tapping the version 7 times.
  final bool personalFeatures;

  /// Services in the order they are asked.
  List<AiProviderId> get order => [first, ...AiProviderId.values.where((id) => id != first)];

  ProviderSettings provider(AiProviderId id) => providers[id] ?? const ProviderSettings();

  /// Chat history sent with each message (estimated tokens). Online models
  /// have large contexts; this bounds cost against the free-tier limits.
  static const historyTokens = 6000;

  AiSettings copyWith({
    double? temperature,
    int? maxTokens,
    bool? addressAsMaster,
    bool? memoryEnabled,
    bool? autoMemory,
    Map<AiProviderId, ProviderSettings>? providers,
    AiProviderId? first,
    bool? askBeforeActing,
    bool? personalFeatures,
  }) =>
      AiSettings(
        temperature: temperature ?? this.temperature,
        maxTokens: maxTokens ?? this.maxTokens,
        addressAsMaster: addressAsMaster ?? this.addressAsMaster,
        memoryEnabled: memoryEnabled ?? this.memoryEnabled,
        autoMemory: autoMemory ?? this.autoMemory,
        providers: providers ?? this.providers,
        first: first ?? this.first,
        askBeforeActing: askBeforeActing ?? this.askBeforeActing,
        personalFeatures: personalFeatures ?? this.personalFeatures,
      );

  AiSettings withProvider(AiProviderId id, ProviderSettings p) =>
      copyWith(providers: {...providers, id: p});
}

/// Holds [AiSettings] and writes every change to SharedPreferences.
class AiSettingsController extends ValueNotifier<AiSettings> {
  AiSettingsController._(this._prefs, super.value);

  final SharedPreferences _prefs;

  static const _kTemp = 'ai.temperature';
  static const _kMax = 'ai.maxTokens';
  static const _kMaster = 'ai.addressAsMaster';
  static const _kMemory = 'ai.memoryEnabled';
  static const _kAutoMemory = 'ai.autoMemory';
  static const _kFirst = 'ai.firstProvider';
  static const _kAsk = 'ai.askBeforeActing';
  static const _kGroqAdded = 'ai.groqAdded';
  static const _kPersonal = 'app.personalFeatures';
  static String _kEnabled(AiProviderId id) => 'ai.${id.name}.enabled';
  static String _kModel(AiProviderId id) => 'ai.${id.name}.model';

  static Future<AiSettingsController> load() async {
    final p = await SharedPreferences.getInstance();
    final groqNew = p.getBool(_kGroqAdded) != true;
    // Installs from before the public release keep their old defaults.
    final existing = p.containsKey(_kFirst) || p.containsKey(_kGroqAdded) || p.containsKey(_kTemp);
    const d = AiSettings();
    if (groqNew) {
      await p.setBool(_kGroqAdded, true);
      await p.setString(_kFirst, AiProviderId.groq.name);
    }
    return AiSettingsController._(
      p,
      AiSettings(
        temperature: p.getDouble(_kTemp) ?? d.temperature,
        maxTokens: p.getInt(_kMax) ?? d.maxTokens,
        addressAsMaster: p.getBool(_kMaster) ?? d.addressAsMaster,
        memoryEnabled: p.getBool(_kMemory) ?? d.memoryEnabled,
        autoMemory: p.getBool(_kAutoMemory) ?? d.autoMemory,
        // When Groq arrived it became first once (Groq > OpenRouter > Gemini);
        // after that the user's choice is kept.
        first: !groqNew
            ? AiProviderId.values.asNameMap()[p.getString(_kFirst)] ?? d.first
            : d.first,
        // New users: actions wait for Confirm until they turn it off.
        askBeforeActing: p.getBool(_kAsk) ?? !existing,
        personalFeatures: p.getBool(_kPersonal) ?? false,
        providers: {
          for (final id in AiProviderId.values)
            id: ProviderSettings(
              enabled: p.getBool(_kEnabled(id)) ?? true,
              model: p.getString(_kModel(id)) ?? '',
            ),
        },
      ),
    );
  }

  Future<void> update(AiSettings s) async {
    value = s;
    await Future.wait([
      _prefs.setDouble(_kTemp, s.temperature),
      _prefs.setInt(_kMax, s.maxTokens),
      _prefs.setBool(_kMaster, s.addressAsMaster),
      _prefs.setBool(_kMemory, s.memoryEnabled),
      _prefs.setBool(_kAutoMemory, s.autoMemory),
      _prefs.setString(_kFirst, s.first.name),
      _prefs.setBool(_kAsk, s.askBeforeActing),
      _prefs.setBool(_kPersonal, s.personalFeatures),
      for (final id in AiProviderId.values) ...[
        _prefs.setBool(_kEnabled(id), s.provider(id).enabled),
        _prefs.setString(_kModel(id), s.provider(id).model),
      ],
    ]);
  }
}
