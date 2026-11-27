import '../../chat/chat_models.dart';
import '../../finance/finance.dart';
import '../../memory/memory_text.dart';
import 'tool.dart';
import 'tool_planner.dart';

/// Result of handling a message with a tool.
class ToolOutcome {
  const ToolOutcome(this.record, {this.explain = false, this.guidance});
  final ToolCallRecord record;

  /// The language model should explain [record.result] in words.
  final bool explain;

  /// How to explain it (e.g. summarize web results and cite links).
  final String? guidance;
}

/// Plans, validates, confirms and executes tools. Never reports success
/// unless the tool actually ran and returned a result.
class ToolAgent {
  ToolAgent({
    required List<RaphaelTool> tools,
    required this.planner,
    required this.context,
    bool Function()? askBeforeActing,
    bool Function()? personal,
  })  : _tools = {for (final t in tools) t.name: t},
        _ask = askBeforeActing ?? (() => true),
        _personal = personal ?? (() => true);

  /// Personal features unlocked (personal-only tools run).
  final bool Function() _personal;

  /// User setting: actions wait for Confirm (true) or run at once (false).
  final bool Function() _ask;

  final Map<String, RaphaelTool> _tools;
  final ToolPlanner planner;
  final ToolContext context;

  RaphaelTool? tool(String name) => _tools[name];

  /// Checks that free-text arguments come from the user's own words, so a
  /// small model cannot invent a note, task or search. Returns cleaned
  /// arguments, or null when the request is not grounded in [message].
  /// An invented optional note title is dropped instead.
  static Map<String, String>? groundedArgs(Map<String, String> args, String message) {
    final said = keywords(message).toSet();
    bool grounded(String value, double share) {
      final words = keywords(value);
      if (words.isEmpty) return true;
      final found = words.where(said.contains).length;
      return found / words.length >= share;
    }

    final out = Map<String, String>.of(args);
    // App names and reply recipients must be ones the user said (unit
    // conversions also use 'to', for a unit, and are checked elsewhere).
    for (final key in [ 'app', if (!out.containsKey('value')) 'to']) {
      final v = out[key];
      if (v != null && !grounded(v, 0.5)) return null;
    }
    for (final key in const ['text', 'query']) {
      final v = out[key];
      if (v != null && !grounded(v, 0.6)) return null;
    }
    // Money amounts must be ones the user said ("250", "1,500", "2k").
    final amount = out['amount'];
    if (amount != null) {
      final cents = parseAmountCents(amount);
      if (cents == null || !amountsIn(message).contains(cents)) return null;
      final n = RegExp.escape(amount.replaceAll(RegExp(r'[^\d.,]'), ''));
      final saidDollars = RegExp('\\\$\\s*$n\\b|\\b$n\\s*(usd|dollars?)\\b', caseSensitive: false)
          .hasMatch(message);
      if (saidDollars && parseMoney(amount)?.$2 != 'USD') out['amount'] = '\$$amount';
    }
    // A category the AI made up (not a known one, not said) is dropped.
    final category = out['category'];
    if (category != null && knownCategory(category) == null && !grounded(category, 0.5)) {
      out.remove('category');
    }
    final title = out['title'];
    if (title != null && !grounded(title, 0.5)) {
      if (args.containsKey('text')) {
        out.remove('title'); // optional (notes): drop the invented title
      } else {
        return null; // events and tasks need a real title
      }
    }
    // Calculations must use numbers the user actually gave (plus common
    // constants such as 100 for percentages or 60 for minutes).
    final expr = out['expression'];
    if (expr != null) {
      final number = RegExp(r'\d+(?:\.\d+)?');
      final said = {
        for (final m in number.allMatches(message.replaceAll(',', ''))) m[0]!,
        '1', '2', '10', '12', '24', '60', '100', '1000',
      };
      for (final n in number.allMatches(expr.replaceAll(',', ''))) {
        if (!said.contains(n[0])) return null;
      }
    }
    return out;
  }

  /// Null when the message is ordinary conversation.
  /// [earlier]: the request behind a card still waiting for confirmation.
  Future<ToolOutcome?> handle(String message, {String? earlier}) async {
    ToolRequest? req;
    try {
      req = await planner.plan(message, earlier: earlier);
    } catch (_) {
      return null; // planning failed or was cancelled: answer normally
    }
    if (req == null) return null;
    final tool = _tools[req.tool];
    if (tool == null || (tool.personalOnly && !_personal())) return null;
    // Details may come from the earlier request ("photo booth" + "at 1pm").
    // A web search query may be reworded freely: searching changes nothing.
    final args = req.tool == 'web_search'
        ? req.args
        : groundedArgs(req.args, earlier == null ? message : '$earlier $message');
    if (args == null) return null; // the model invented content: just chat
    req = ToolRequest(req.tool, args);

    final ToolPlan plan;
    try {
      plan = await tool.resolve(tool.prepare(req.args, context), context);
    } on ToolFailure catch (e) {
      return ToolOutcome(ToolCallRecord(
        tool: tool.name,
        args: req.args,
        status: ToolCallStatus.failed,
        title: tool.title,
        result: e.message,
      ));
    }
    final record = ToolCallRecord(
      tool: tool.name,
      args: plan.args,
      status: ToolCallStatus.pending,
      title: tool.title,
      detail: plan.detail,
    );
    if (tool.needsConfirmation && (tool.alwaysConfirm || _ask())) return ToolOutcome(record);
    return execute(record);
  }

  /// Runs a (confirmed) tool call and records the real outcome.
  Future<ToolOutcome> execute(ToolCallRecord record) async {
    final tool = _tools[record.tool];
    if (tool == null) {
      record
        ..status = ToolCallStatus.failed
        ..result = 'This tool is not available.';
      return ToolOutcome(record);
    }
    try {
      final out = await tool.run(record.args, context);
      record
        ..status = ToolCallStatus.done
        ..result = out.text;
      return ToolOutcome(record, explain: out.explain, guidance: out.guidance);
    } on ToolFailure catch (e) {
      record
        ..status = ToolCallStatus.failed
        ..result = e.message;
    } catch (e) {
      record
        ..status = ToolCallStatus.failed
        ..result = 'Something went wrong: $e';
    }
    return ToolOutcome(record);
  }
}
