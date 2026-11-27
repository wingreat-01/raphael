import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:raphael/features/tools/util/calculator.dart';
import 'package:raphael/features/tools/util/document_text.dart';
import 'package:raphael/features/tools/util/unit_converter.dart';
import 'package:raphael/features/tools/util/when_parser.dart';

void main() {
  group('Calculator', () {
    double c(String s) => Calculator.evaluate(s);
    test('arithmetic and precedence', () {
      expect(c('1500 * 25'), 37500);
      expect(c('1500 x 25'), 37500);
      expect(c('2 + 3 * 4'), 14);
      expect(c('(2 + 3) * 4'), 20);
      expect(c('2 ^ 3 ^ 2'), 512);
      expect(c('-3 + 5'), 2);
      expect(c('10 / 4'), 2.5);
      expect(c('1,234 + 1'), 1235);
      expect(c('17 % 5'), 2);
      expect(c('200 * 15%'), 30);
    });
    test('functions and constants', () {
      expect(c('sqrt(144)'), 12);
      expect(c('round(2.6)'), 3);
      expect(c('sin(90)'), closeTo(1, 1e-12));
      expect(c('log(1000)'), closeTo(3, 1e-12));
      expect(c('2 * pi'), closeTo(6.283185307, 1e-9));
    });
    test('errors are reported, not guessed', () {
      expect(() => c('5 / 0'), throwsA(isA<CalculatorException>()));
      expect(() => c('2 +'), throwsA(isA<CalculatorException>()));
      expect(() => c('foo(2)'), throwsA(isA<CalculatorException>()));
      expect(() => c('sqrt(-1)'), throwsA(isA<CalculatorException>()));
    });
    test('formatting', () {
      expect(Calculator.format(37500), '37,500');
      expect(Calculator.format(2.5), '2.5');
      expect(Calculator.format(1 / 3), '0.333333333333');
      expect(Calculator.format(-1234567), '-1,234,567');
    });
  });

  group('UnitConverter', () {
    test('converts within a dimension', () {
      final (km, _, _) = UnitConverter.convert(10, 'miles', 'km');
      expect(km, closeTo(16.09344, 1e-9));
      final (lb, _, _) = UnitConverter.convert(1, 'kg', 'pounds');
      expect(lb, closeTo(2.20462262, 1e-6));
      final (f, _, _) = UnitConverter.convert(100, 'celsius', 'f');
      expect(f, closeTo(212, 1e-9));
      final (c, _, _) = UnitConverter.convert(98.6, 'Fahrenheit', 'C');
      expect(c, closeTo(37, 1e-9));
      final (ml, _, _) = UnitConverter.convert(2, 'cups', 'ml');
      expect(ml, closeTo(473.176473, 1e-6));
    });
    test('rejects incompatible or unknown units', () {
      expect(() => UnitConverter.convert(1, 'kg', 'km'), throwsA(isA<ConversionException>()));
      expect(() => UnitConverter.convert(1, 'furlongs', 'm'), throwsA(isA<ConversionException>()));
    });
  });

  group('WhenParser', () {
    // Tuesday 10 November 2026, 14:30.
    final now = DateTime(2026, 11, 10, 14, 30);
    DateTime? w(String s) => WhenParser.parse(s, now);

    test('relative', () {
      expect(w('in 10 minutes'), DateTime(2026, 11, 10, 14, 40));
      expect(w('in an hour'), DateTime(2026, 11, 10, 15, 30));
      expect(w('in 2 days'), DateTime(2026, 11, 12, 14, 30));
    });
    test('days, with default and explicit times', () {
      expect(w('tomorrow'), DateTime(2026, 11, 11, 9));
      expect(w('tomorrow at 3pm'), DateTime(2026, 11, 11, 15));
      expect(w('tomorrow evening'), DateTime(2026, 11, 11, 19));
      expect(w('today at 18:45'), DateTime(2026, 11, 10, 18, 45));
      expect(w('tonight'), DateTime(2026, 11, 10, 21));
      expect(w('day after tomorrow 7:30 am'), DateTime(2026, 11, 12, 7, 30));
    });
    test('weekdays and dates', () {
      expect(w('friday'), DateTime(2026, 11, 13, 9));
      expect(w('next monday at 10am'), DateTime(2026, 11, 16, 10));
      expect(w('tuesday'), DateTime(2026, 11, 17, 9), reason: 'today is Tuesday');
      expect(w('25 december'), DateTime(2026, 12, 25, 9));
      expect(w('dec 25 2027 at noon'), DateTime(2027, 12, 25, 12));
      expect(w('2026-12-31 23:00'), DateTime(2026, 12, 31, 23));
      expect(w('march 3'), DateTime(2027, 3, 3, 9), reason: 'past date -> next year');
    });
    test('time only rolls to tomorrow when already past', () {
      expect(w('at 9am'), DateTime(2026, 11, 11, 9));
      expect(w('5pm'), DateTime(2026, 11, 10, 17));
      expect(w('at 5'), DateTime(2026, 11, 10, 17), reason: 'casual "at 5" = 5 PM');
    });
    test('nonsense gives null', () {
      expect(w('whenever'), isNull);
      expect(w('31 february'), isNull);
    });
  });

  group('DocumentText', () {
    test('plain text, html and docx', () {
      expect(DocumentText.extract('a.md', Uint8List.fromList(utf8.encode('# Title\nBody'))).text,
          '# Title\nBody');
      expect(
        DocumentText.extract('p.html',
                Uint8List.fromList(utf8.encode('<p>Hello <b>world</b></p><script>x()</script>')))
            .text,
        'Hello world',
      );
      final xml = '<w:document><w:body><w:p><w:r><w:t>First line</w:t></w:r></w:p>'
          '<w:p><w:r><w:t xml:space="preserve">Second &amp; last</w:t></w:r></w:p></w:body></w:document>';
      final zip = Archive()..addFile(ArchiveFile.bytes('word/document.xml', utf8.encode(xml)));
      final docx = Uint8List.fromList(ZipEncoder().encode(zip));
      final doc = DocumentText.extract('report.docx', docx);
      expect(doc.text, 'First line\nSecond & last');
      expect(doc.wordCount, 5);
    });
    test('pdf and unknown types are explained', () {
      expect(() => DocumentText.extract('a.pdf', Uint8List(4)),
          throwsA(isA<DocumentException>().having((e) => e.message, 'm', contains('PDF'))));
      expect(() => DocumentText.extract('a.exe', Uint8List(4)), throwsA(isA<DocumentException>()));
    });
  });
}
