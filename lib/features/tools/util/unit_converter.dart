class ConversionException implements Exception {
  const ConversionException(this.message);
  final String message;
  @override
  String toString() => message;
}

class _Unit {
  const _Unit(this.dimension, this.factor, this.name);
  final String dimension;

  /// Size of one unit in the dimension's base unit.
  final double factor;
  final String name;
}

/// Offline unit conversion: length, mass, volume, area, speed, time,
/// data and temperature.
abstract final class UnitConverter {
  static const Map<String, _Unit> _units = {
    // length (metre)
    'mm': _Unit('length', 0.001, 'millimetres'),
    'millimeter': _Unit('length', 0.001, 'millimetres'),
    'cm': _Unit('length', 0.01, 'centimetres'),
    'centimeter': _Unit('length', 0.01, 'centimetres'),
    'm': _Unit('length', 1, 'metres'),
    'meter': _Unit('length', 1, 'metres'),
    'km': _Unit('length', 1000, 'kilometres'),
    'kilometer': _Unit('length', 1000, 'kilometres'),
    'in': _Unit('length', 0.0254, 'inches'),
    'inch': _Unit('length', 0.0254, 'inches'),
    'ft': _Unit('length', 0.3048, 'feet'),
    'foot': _Unit('length', 0.3048, 'feet'),
    'feet': _Unit('length', 0.3048, 'feet'),
    'yd': _Unit('length', 0.9144, 'yards'),
    'yard': _Unit('length', 0.9144, 'yards'),
    'mi': _Unit('length', 1609.344, 'miles'),
    'mile': _Unit('length', 1609.344, 'miles'),
    'nmi': _Unit('length', 1852, 'nautical miles'),
    // mass (kilogram)
    'mg': _Unit('mass', 1e-6, 'milligrams'),
    'g': _Unit('mass', 0.001, 'grams'),
    'gram': _Unit('mass', 0.001, 'grams'),
    'kg': _Unit('mass', 1, 'kilograms'),
    'kilogram': _Unit('mass', 1, 'kilograms'),
    'kilo': _Unit('mass', 1, 'kilograms'),
    't': _Unit('mass', 1000, 'tonnes'),
    'tonne': _Unit('mass', 1000, 'tonnes'),
    'oz': _Unit('mass', 0.028349523125, 'ounces'),
    'ounce': _Unit('mass', 0.028349523125, 'ounces'),
    'lb': _Unit('mass', 0.45359237, 'pounds'),
    'lbs': _Unit('mass', 0.45359237, 'pounds'),
    'pound': _Unit('mass', 0.45359237, 'pounds'),
    'st': _Unit('mass', 6.35029318, 'stone'),
    'stone': _Unit('mass', 6.35029318, 'stone'),
    // volume (litre)
    'ml': _Unit('volume', 0.001, 'millilitres'),
    'milliliter': _Unit('volume', 0.001, 'millilitres'),
    'l': _Unit('volume', 1, 'litres'),
    'liter': _Unit('volume', 1, 'litres'),
    'tsp': _Unit('volume', 0.00492892159, 'teaspoons'),
    'teaspoon': _Unit('volume', 0.00492892159, 'teaspoons'),
    'tbsp': _Unit('volume', 0.0147867648, 'tablespoons'),
    'tablespoon': _Unit('volume', 0.0147867648, 'tablespoons'),
    'cup': _Unit('volume', 0.2365882365, 'US cups'),
    'floz': _Unit('volume', 0.0295735296, 'US fluid ounces'),
    'pint': _Unit('volume', 0.473176473, 'US pints'),
    'quart': _Unit('volume', 0.946352946, 'US quarts'),
    'gal': _Unit('volume', 3.785411784, 'US gallons'),
    'gallon': _Unit('volume', 3.785411784, 'US gallons'),
    // area (square metre)
    'm2': _Unit('area', 1, 'square metres'),
    'km2': _Unit('area', 1e6, 'square kilometres'),
    'ft2': _Unit('area', 0.09290304, 'square feet'),
    'ha': _Unit('area', 10000, 'hectares'),
    'hectare': _Unit('area', 10000, 'hectares'),
    'acre': _Unit('area', 4046.8564224, 'acres'),
    // speed (m/s)
    'm/s': _Unit('speed', 1, 'metres per second'),
    'km/h': _Unit('speed', 1 / 3.6, 'km/h'),
    'kph': _Unit('speed', 1 / 3.6, 'km/h'),
    'mph': _Unit('speed', 0.44704, 'mph'),
    'knot': _Unit('speed', 0.514444, 'knots'),
    // time (second)
    's': _Unit('time', 1, 'seconds'),
    'sec': _Unit('time', 1, 'seconds'),
    'second': _Unit('time', 1, 'seconds'),
    'min': _Unit('time', 60, 'minutes'),
    'minute': _Unit('time', 60, 'minutes'),
    'h': _Unit('time', 3600, 'hours'),
    'hr': _Unit('time', 3600, 'hours'),
    'hour': _Unit('time', 3600, 'hours'),
    'day': _Unit('time', 86400, 'days'),
    'week': _Unit('time', 604800, 'weeks'),
    'year': _Unit('time', 31557600, 'years'),
    // data (byte)
    'b': _Unit('data', 1, 'bytes'),
    'byte': _Unit('data', 1, 'bytes'),
    'kb': _Unit('data', 1000, 'kilobytes'),
    'mb': _Unit('data', 1e6, 'megabytes'),
    'gb': _Unit('data', 1e9, 'gigabytes'),
    'tb': _Unit('data', 1e12, 'terabytes'),
    'kib': _Unit('data', 1024, 'kibibytes'),
    'mib': _Unit('data', 1048576, 'mebibytes'),
    'gib': _Unit('data', 1073741824, 'gibibytes'),
  };

  static const _temps = {
    'c': 'Celsius', 'celsius': 'Celsius', '°c': 'Celsius',
    'f': 'Fahrenheit', 'fahrenheit': 'Fahrenheit', '°f': 'Fahrenheit',
    'k': 'kelvin', 'kelvin': 'kelvin',
  };

  static String _key(String unit) {
    var u = unit.trim().toLowerCase().replaceAll('metre', 'meter').replaceAll('litre', 'liter');
    u = u.replaceAll(RegExp(r'^(square |sq )'), 'sq ');
    const aliases = {
      'sq m': 'm2', 'sq meter': 'm2', 'sq meters': 'm2', 'm²': 'm2',
      'sq km': 'km2', 'km²': 'km2', 'sq ft': 'ft2', 'sq feet': 'ft2', 'ft²': 'ft2',
      'kmh': 'km/h', 'kilometers per hour': 'km/h', 'miles per hour': 'mph',
      'meters per second': 'm/s', 'fl oz': 'floz', 'fluid ounce': 'floz',
      'fluid ounces': 'floz', 'degrees celsius': 'celsius',
      'degrees fahrenheit': 'fahrenheit', 'degree celsius': 'celsius',
    };
    if (aliases[u] != null) return aliases[u]!;
    if (_units.containsKey(u) || _temps.containsKey(u)) return u;
    // Plurals: "meters" -> "meter", "inches" -> "inch".
    for (final suffix in ['es', 's']) {
      if (u.endsWith(suffix)) {
        final s = u.substring(0, u.length - suffix.length);
        if (_units.containsKey(s) || _temps.containsKey(s)) return s;
      }
    }
    return u;
  }

  /// Converts [value] from [from] to [to]. Returns (result, fromName, toName).
  static (double, String, String) convert(double value, String from, String to) {
    final f = _key(from), t = _key(to);
    final tf = _temps[f], tt = _temps[t];
    if (tf != null || tt != null) {
      if (tf == null || tt == null) {
        throw ConversionException('Cannot convert $from to $to.');
      }
      final kelvin = switch (tf) {
        'Celsius' => value + 273.15,
        'Fahrenheit' => (value - 32) * 5 / 9 + 273.15,
        _ => value,
      };
      final out = switch (tt) {
        'Celsius' => kelvin - 273.15,
        'Fahrenheit' => (kelvin - 273.15) * 9 / 5 + 32,
        _ => kelvin,
      };
      return (out, '°$tf'.replaceAll('°kelvin', 'kelvin'), '°$tt'.replaceAll('°kelvin', 'kelvin'));
    }
    final uf = _units[f], ut = _units[t];
    if (uf == null) throw ConversionException('Unknown unit "$from".');
    if (ut == null) throw ConversionException('Unknown unit "$to".');
    if (uf.dimension != ut.dimension) {
      throw ConversionException(
          'Cannot convert ${uf.dimension} (${uf.name}) to ${ut.dimension} (${ut.name}).');
    }
    return (value * uf.factor / ut.factor, uf.name, ut.name);
  }
}
