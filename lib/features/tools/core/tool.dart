import 'package:flutter/material.dart';

import '../../chat/chat_models.dart';
import '../data/reminder_service.dart';
import '../data/tools_repository.dart';
import '../phone/phone_access.dart';
import '../phone/phone_calendar.dart';
import '../../finance/exchange_rates.dart';
import '../maps/routes.dart';
import '../web/web_search.dart';
import '../util/document_text.dart';

/// A tool could not run; [message] is shown to the user as-is.
class ToolFailure implements Exception {
  const ToolFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Validated arguments plus a human description for the confirmation card.
class ToolPlan {
  const ToolPlan(this.args, this.detail);
  final Map<String, String> args;
  final String detail;
}

/// Real result of running a tool.
class ToolOutput {
  const ToolOutput(this.text, {this.explain = false, this.guidance});

  /// Shown on the card and, when [explain], given to the model to explain.
  final String text;

  /// Ask the language model to explain the result in words.
  final bool explain;

  /// How the model should explain it (null = repeat the result briefly).
  final String? guidance;
}

/// Services tools may use.
class ToolContext {
  ToolContext({
    required this.repo,
    required this.reminders,
    required this.searchChats,
    required this.summarize,
    required this.pickDocument,
    required this.saveFile,
    this.phone = const UnsupportedPhoneAccess(),
    this.calendar = const UnsupportedPhoneCalendar(),
    this.web = const UnavailableWebSearch(),
    this.routes = const UnavailableRoutes(),
    this.fx = const UnavailableRates(),
    DateTime Function()? clock,
  }) : now = clock ?? DateTime.now;

  final ToolsRepository repo;
  final ReminderService reminders;
  final Future<List<ConversationSearchHit>> Function(String query) searchChats;

  /// Summarizes text with the AI service.
  final Future<String> Function(String text) summarize;

  /// Lets the user pick a file (the permission). Null if they cancel.
  final Future<LocalDocument?> Function() pickDocument;

  /// Asks the user where to save [content]. Returns the saved location, or
  /// null if they cancel.
  final Future<String?> Function(String fileName, String content) saveFile;

  final DateTime Function() now;

  /// Opening apps and message notifications (Android).
  final PhoneAccess phone;

  /// The phone's calendars (Android).
  final PhoneCalendarAccess calendar;

  /// Internet search (Tavily).
  final WebSearch web;

  /// Travel times with live traffic (Google Routes).
  final RoutesService routes;

  /// The day's US dollar rate, for income in dollars.
  final ExchangeRates fx;

  /// Document most recently opened in this session.
  LocalDocument? document;
}

/// A capability RAPHAEL can use.
abstract class RaphaelTool {
  const RaphaelTool();

  /// Name used by the router, e.g. `create_reminder`.
  String get name;

  /// One-line description for the router prompt.
  String get description;

  /// Card heading, e.g. "Reminder".
  String get title;
  IconData get icon;

  /// Actions that create or change something wait for the user's OK
  /// (unless the user turned "Ask before acting" off).
  bool get needsConfirmation => false;

  /// Always waits for the user's OK, even with "Ask before acting" off
  /// (e.g. sending a message to another person).
  bool get alwaysConfirm => false;

  /// Hidden in the public app; available after unlocking personal features.
  bool get personalOnly => false;

  /// Validates and normalizes [args]. Throws [ToolFailure] when the request
  /// cannot be understood (nothing is executed then).
  ToolPlan prepare(Map<String, String> args, ToolContext ctx);

  /// Optional lookup after [prepare] and before the card is shown (e.g. the
  /// real contact and number to call). Throws [ToolFailure] to stop.
  Future<ToolPlan> resolve(ToolPlan plan, ToolContext ctx) async => plan;

  /// Executes with arguments from [prepare]. Throws [ToolFailure] on error.
  Future<ToolOutput> run(Map<String, String> args, ToolContext ctx);

  /// Helper: required, trimmed, non-empty argument.
  static String need(Map<String, String> a, String key, String what) {
    final v = a[key]?.trim();
    if (v == null || v.isEmpty) throw ToolFailure('I need $what.');
    return v;
  }

  static String? opt(Map<String, String> a, String key) {
    final v = a[key]?.trim();
    return v == null || v.isEmpty ? null : v;
  }
}
