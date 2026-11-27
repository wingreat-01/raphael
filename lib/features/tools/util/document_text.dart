import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

class DocumentException implements Exception {
  const DocumentException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Text extracted from a local document.
class LocalDocument {
  const LocalDocument(this.name, this.text);
  final String name;
  final String text;

  int get wordCount => RegExp(r'\S+').allMatches(text).length;
}

/// Extracts readable text from supported files, fully offline.
abstract final class DocumentText {
  static const plainExtensions = {
    'txt', 'md', 'markdown', 'csv', 'tsv', 'json', 'log', 'xml', 'yaml',
    'yml', 'ini', 'dart', 'py', 'js', 'ts', 'java', 'kt', 'c', 'cpp', 'h',
    'cs', 'go', 'rs', 'sql', 'sh', 'srt',
  };
  static const supported = {...plainExtensions, 'html', 'htm', 'docx'};

  /// Largest file accepted (keeps memory use bounded on phones).
  static const maxBytes = 10 * 1024 * 1024;

  static String extensionOf(String name) {
    final dot = name.lastIndexOf('.');
    return dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
  }

  static LocalDocument extract(String name, Uint8List bytes) {
    final ext = extensionOf(name);
    if (bytes.length > maxBytes) {
      throw const DocumentException('The file is larger than 10 MB.');
    }
    if (ext == 'pdf') {
      throw const DocumentException(
        'PDF files are not supported yet. Save the document as .txt or .docx '
        'and open that instead.',
      );
    }
    if (!supported.contains(ext)) {
      throw DocumentException(
        'Unsupported file type ".$ext". Supported: text files, Markdown, '
        'CSV, JSON, HTML and Word (.docx).',
      );
    }
    final text = switch (ext) {
      'docx' => _docx(bytes),
      'html' || 'htm' => _html(_decode(bytes)),
      _ => _decode(bytes),
    };
    final clean = text.replaceAll('\r\n', '\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
    if (clean.isEmpty) throw const DocumentException('The document contains no readable text.');
    return LocalDocument(name, clean);
  }

  static String _decode(Uint8List b) {
    var bytes = b;
    if (bytes.length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF) {
      bytes = Uint8List.sublistView(bytes, 3);
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  static String _html(String html) => html
      .replaceAll(RegExp(r'<(script|style)[\s\S]*?</\1>', caseSensitive: false), ' ')
      .replaceAll(RegExp(r'<(br|/p|/div|/h\d|/li|/tr)[^>]*>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), ' ')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll(RegExp(r'[ \t]+'), ' ');

  /// Word documents are ZIP files; the text lives in word/document.xml.
  static String _docx(Uint8List bytes) {
    final Archive zip;
    try {
      zip = ZipDecoder().decodeBytes(bytes);
    } catch (_) {
      throw const DocumentException('This .docx file could not be opened.');
    }
    final doc = zip.findFile('word/document.xml');
    if (doc == null) throw const DocumentException('This .docx file has no document text.');
    final xml = utf8.decode(doc.content, allowMalformed: true);
    final buf = StringBuffer();
    for (final para in RegExp(r'<w:p[ >][\s\S]*?</w:p>').allMatches(xml)) {
      final p = para[0]!;
      for (final run in RegExp(r'<w:t(?: [^>]*)?>([\s\S]*?)</w:t>|<w:tab/>|<w:br/>').allMatches(p)) {
        if (run[0] == '<w:tab/>') {
          buf.write('\t');
        } else if (run[0] == '<w:br/>') {
          buf.write('\n');
        } else {
          buf.write(run[1]!
              .replaceAll('&amp;', '&')
              .replaceAll('&lt;', '<')
              .replaceAll('&gt;', '>')
              .replaceAll('&quot;', '"')
              .replaceAll('&apos;', "'"));
        }
      }
      buf.write('\n');
    }
    return buf.toString();
  }
}
