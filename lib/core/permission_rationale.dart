import 'package:flutter/material.dart';

/// Explains why RAPHAEL needs a permission before Android's own prompt
/// (Google Play's disclosure rule). Nothing is asked when the user says no.
class PermissionRationale {
  static final navigatorKey = GlobalKey<NavigatorState>();

  static const _why = {
    'contacts': (
      Icons.contacts_outlined,
      'Find who to call',
      'RAPHAEL looks up the name you say in your contacts to find their number. '
          'Your contacts stay on this phone and are never sent to the AI.',
    ),
    'call': (
      Icons.call_outlined,
      'Place phone calls',
      'RAPHAEL starts a call only after you tap Confirm on the call card.',
    ),
    'location': (
      Icons.location_on_outlined,
      'Know where you are starting from',
      'Used only when you ask how long a trip takes. Your location goes to Google Maps '
          'for that one route and is never stored or sent to the AI.',
    ),
    'calendar': (
      Icons.event_outlined,
      'Read and add calendar events',
      'Lets RAPHAEL show your schedule and add events you ask for. Events stay in your '
          'phone\'s calendar.',
    ),
  };

  /// True when the user wants to continue to Android's permission prompt.
  static Future<bool> confirm(String which) async {
    final context = navigatorKey.currentContext;
    final why = _why[which];
    if (context == null || why == null) return why == null;
    final (icon, title, body) = why;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: Icon(icon),
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Not now')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Continue')),
        ],
      ),
    );
    return ok ?? false;
  }
}
