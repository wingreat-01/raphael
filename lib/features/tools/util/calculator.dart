import 'dart:math' as math;

class CalculatorException implements Exception {
  const CalculatorException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Safe arithmetic evaluator (no code execution).
///
/// Supports + - * / ^ %, parentheses, unary minus, implicit "x"/"×"/"÷",
/// constants pi and e, and functions sqrt, abs, round, floor, ceil, sin,
/// cos, tan (degrees), ln, log (base 10). Percent after a number means /100.
abstract final class Calculator {
  static double evaluate(String input) {
    final p = _Parser(_normalize(input));
    final v = p.parseExpression();
    p.expectEnd();
    if (v.isNaN || v.isInfinite) {
      throw const CalculatorException('The result is undefined (e.g. division by zero).');
    }
    return v;
  }

  static String _normalize(String s) => s
      .toLowerCase()
      .replaceAll('×', '*')
      .replaceAll('÷', '/')
      .replaceAll('−', '-')
      .replaceAll(RegExp(r'(?<=\d)\s*x\s*(?=[\d(])'), '*')
      .replaceAll(RegExp(r'(?<=\d),(?=\d{3}\b)'), '');

  /// Human-friendly formatting: integers with thousands separators,
  /// otherwise up to 10 significant decimals without trailing zeros.
  static String format(double v) {
    if (v == v.roundToDouble() && v.abs() < 1e15) {
      return _group(v.round().toString());
    }
    var s = v.toStringAsPrecision(12);
    if (s.contains('e')) return s;
    if (s.contains('.')) s = s.replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
    final parts = s.split('.');
    return parts.length == 2 ? '${_group(parts[0])}.${parts[1]}' : _group(parts[0]);
  }

  static String _group(String digits) {
    final neg = digits.startsWith('-');
    final d = neg ? digits.substring(1) : digits;
    final out = StringBuffer();
    for (var i = 0; i < d.length; i++) {
      if (i > 0 && (d.length - i) % 3 == 0) out.write(',');
      out.write(d[i]);
    }
    return '${neg ? '-' : ''}$out';
  }
}

class _Parser {
  _Parser(this.s);
  final String s;
  int i = 0;

  void _ws() {
    while (i < s.length && s[i] == ' ') {
      i++;
    }
  }

  bool _eat(String c) {
    _ws();
    if (i < s.length && s[i] == c) {
      i++;
      return true;
    }
    return false;
  }

  void expectEnd() {
    _ws();
    if (i < s.length) throw CalculatorException('Unexpected "${s.substring(i)}".');
  }

  double parseExpression() {
    var v = _term();
    while (true) {
      if (_eat('+')) {
        v += _term();
      } else if (_eat('-')) {
        v -= _term();
      } else {
        return v;
      }
    }
  }

  double _term() {
    var v = _power();
    while (true) {
      if (_eat('*')) {
        v *= _power();
      } else if (_eat('/')) {
        final d = _power();
        if (d == 0) throw const CalculatorException('Division by zero.');
        v /= d;
      } else if (_peekModulo()) {
        i++;
        final d = _power();
        if (d == 0) throw const CalculatorException('Modulo by zero.');
        v = v % d;
      } else {
        return v;
      }
    }
  }

  /// "%" followed by an operand is modulo; otherwise it is a percent sign.
  bool _peekModulo() {
    _ws();
    if (i >= s.length || s[i] != '%') return false;
    var j = i + 1;
    while (j < s.length && s[j] == ' ') {
      j++;
    }
    return j < s.length && RegExp(r'[\d(a-z.]').hasMatch(s[j]);
  }

  double _power() {
    final base = _unary();
    if (_eat('^')) return math.pow(base, _power()).toDouble(); // right-assoc
    return base;
  }

  double _unary() {
    if (_eat('-')) return -_unary();
    if (_eat('+')) return _unary();
    return _postfix();
  }

  double _postfix() {
    var v = _primary();
    while (true) {
      _ws();
      if (i < s.length && s[i] == '%' && !_peekModulo()) {
        i++;
        v /= 100;
      } else {
        return v;
      }
    }
  }

  double _primary() {
    _ws();
    if (_eat('(')) {
      final v = parseExpression();
      if (!_eat(')')) throw const CalculatorException('Missing ")".');
      return v;
    }
    final num = RegExp(r'\d+(\.\d+)?|\.\d+').matchAsPrefix(s, i);
    if (num != null) {
      i = num.end;
      return double.parse(num[0]!);
    }
    final word = RegExp(r'[a-z]+').matchAsPrefix(s, i);
    if (word != null) {
      i = word.end;
      final w = word[0]!;
      switch (w) {
        case 'pi':
          return math.pi;
        case 'e':
          return math.e;
      }
      const deg = math.pi / 180;
      final fns = <String, double Function(double)>{
        'sqrt': (x) {
          if (x < 0) throw const CalculatorException('Square root of a negative number.');
          return math.sqrt(x);
        },
        'abs': (x) => x.abs(),
        'round': (x) => x.roundToDouble(),
        'floor': (x) => x.floorToDouble(),
        'ceil': (x) => x.ceilToDouble(),
        'sin': (x) => math.sin(x * deg),
        'cos': (x) => math.cos(x * deg),
        'tan': (x) => math.tan(x * deg),
        'ln': (x) => math.log(x),
        'log': (x) => math.log(x) / math.ln10,
      };
      final f = fns[w];
      if (f == null) throw CalculatorException('Unknown name "$w".');
      if (!_eat('(')) throw CalculatorException('Expected "(" after $w.');
      final v = parseExpression();
      if (!_eat(')')) throw const CalculatorException('Missing ")".');
      return f(v);
    }
    throw CalculatorException(
        i >= s.length ? 'The expression ends too early.' : 'Unexpected "${s[i]}".');
  }
}
