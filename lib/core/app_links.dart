/// Public addresses of RAPHAEL (ProHub Apps).
abstract final class AppLinks {
  static const website = 'https://raphael.prohubapps.com';
  static const privacyPolicy = 'https://raphael.prohubapps.com/privacy';
  static const supportEmail = 'raphael@prohubapps.com';

  /// Opens the user's email app with a prepared message.
  static Uri email({required String subject, String body = ''}) => Uri(
        scheme: 'mailto',
        path: supportEmail,
        query: 'subject=${Uri.encodeComponent(subject)}&body=${Uri.encodeComponent(body)}',
      );
}
