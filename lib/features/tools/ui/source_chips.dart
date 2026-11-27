import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/theme.dart';
import '../core/web_tools.dart';

/// Opens a link in the phone's browser; says so if it cannot.
Future<void> openLink(BuildContext context, String url) async {
  final uri = Uri.tryParse(url);
  var ok = false;
  if (uri != null && (uri.scheme == 'https' || uri.scheme == 'http' || uri.scheme == 'mailto')) {
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }
  if (!ok && context.mounted) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('Could not open $url')));
  }
}

/// Web search sources as one compact row: "1 rappler.com", tap to open.
class SourceChips extends StatelessWidget {
  const SourceChips({super.key, required this.sources});
  final List<(String, String)> sources;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const Icon(Icons.link_rounded, size: 14, color: RaphaelColors.textMuted),
          for (final (i, (title, url)) in sources.indexed)
            Tooltip(
              message: title,
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => openLink(context, url),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: RaphaelColors.stroke),
                    color: const Color(0xFF071222),
                  ),
                  child: Text(
                    '${i + 1}  ${WebSearchTool.site(url)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11.5, color: RaphaelColors.cyan),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
