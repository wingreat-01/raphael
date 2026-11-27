import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';

import '../ai/online/ai_service.dart';
import '../chat/data/chat_database.dart';
import '../chat/data/chat_repository.dart';
import 'core/summarizer.dart';
import 'core/tool.dart';
import 'core/tool_agent.dart';
import 'core/tool_planner.dart';
import 'core/tools_catalog.dart';
import 'data/reminder_service.dart';
import 'data/reminder_voice.dart';
import 'data/tools_repository.dart';
import 'phone/phone_access.dart';
import 'phone/phone_calendar.dart';
import '../finance/exchange_rates.dart';
import 'maps/routes.dart';
import 'web/web_search.dart';
import 'util/document_text.dart';

/// Everything the tools need, built once per app.
class ToolsServices {
  ToolsServices({
    required ChatDatabase db,
    required ChatRepository chats,
    required AiService ai,
    ToolPlanner? planner,
    ReminderNotifier? notifier,
    Future<LocalDocument?> Function()? pickDocument,
    Future<String?> Function(String fileName, String content)? saveFile,
    PhoneAccess? phone,
    PhoneCalendarAccess? calendar,
    ReminderVoice? reminderVoice,
    bool Function()? askBeforeActing,
    WebSearch? web,
    RoutesService? routes,
    ExchangeRates? fx,
    bool Function()? personal,
  }) {
    repo = ToolsRepository(db);
    inApp = InAppReminderNotifier();
    final n = notifier ?? platformReminderNotifier(inApp);
    reminders = ReminderService(
      repo,
      n,
      inApp: identical(n, inApp) ? inApp : null,
      voice: reminderVoice,
    );
    final summarizer = LlmSummarizer(ai);
    context = ToolContext(
      repo: repo,
      reminders: reminders,
      searchChats: chats.search,
      summarize: summarizer.summarize,
      pickDocument: pickDocument ?? pickLocalDocument,
      saveFile: saveFile ?? saveTextFile,
      phone: phone ?? createPhoneAccess(),
      calendar: calendar ?? createPhoneCalendar(),
      web: web ?? const UnavailableWebSearch(),
      routes: routes ?? const UnavailableRoutes(),
      fx: fx ?? const UnavailableRates(),
    );
    agent = ToolAgent(
      tools: allTools,
      planner: planner ?? LlmToolPlanner(ai, allTools, personal: personal),
      context: context,
      askBeforeActing: askBeforeActing,
      personal: personal,
    );
  }

  late final ToolsRepository repo;
  late final InAppReminderNotifier inApp;
  late final ReminderService reminders;
  late final ToolContext context;
  late final ToolAgent agent;

  /// True where reminders become system notifications (Android).
  bool get systemNotifications => reminders.inApp == null;

  /// The open document as (name, text), for the assistant's context.
  (String, String)? get openDocument {
    final d = context.document;
    return d == null ? null : (d.name, d.text);
  }

  Future<void> init() => reminders.restore();

  void dispose() {
    inApp.dispose();
    repo.dispose();
  }
}

/// Lets the user choose a document. Choosing the file is the permission:
/// RAPHAEL can only read files the user picks.
Future<LocalDocument?> pickLocalDocument() async {
  final picked = await FilePicker.pickFiles(
    dialogTitle: 'Choose a document for RAPHAEL to read',
    type: FileType.custom,
    allowedExtensions: DocumentText.supported.toList(),
  );
  if (picked.isEmpty) return null;
  final f = picked.single;
  final size = f.lengthSync() ?? await f.length();
  if (size != null && size > DocumentText.maxBytes) {
    throw const ToolFailure('The file is larger than 10 MB.');
  }
  final Uint8List bytes = await f.readAsBytes();
  try {
    return DocumentText.extract(f.name, bytes);
  } on DocumentException catch (e) {
    throw ToolFailure(e.message);
  }
}

/// Asks the user where to save a text file. Returns a readable location.
Future<String?> saveTextFile(String fileName, String content) async {
  final uri = await FilePicker.saveFile(
    dialogTitle: 'Save $fileName',
    fileName: fileName,
    bytes: Uint8List.fromList(utf8.encode(content)),
    mimeType: 'text/plain',
  );
  if (uri == null) return null;
  if (kIsWeb) return 'your downloads';
  return uri.scheme == 'file' ? uri.toFilePath() : fileName;
}
