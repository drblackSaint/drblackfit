// Устойчивое чтение полей JSON.
//
// Политика:
//  - null/отсутствие → fallback;
//  - правильный тип → значение;
//  - числовая строка в числовом поле → парсится (с trim);
//  - double в int-поле с нулевой дробной частью → усекается;
//  - иное → FormatException с именем поля и фактическим значением.
//
// Функции requireX — для обязательных полей: дополнительно бросают
// на null/отсутствии, с сообщением «required».

import '../utils/numeric_limits.dart';

int asIntOr(dynamic value, int fallback, {String? field}) {
  if (value == null) return fallback;
  if (value is int) {
    if (value.abs() >= kMaxAbsNumericValue) {
      throw FormatException('${field ?? 'value'}: int out of range: $value');
    }
    return value;
  }
  if (value is double) {
    if (!value.isFinite || value.abs() >= kMaxAbsNumericValue) {
      throw FormatException(
        '${field ?? 'value'}: invalid numeric value: $value',
      );
    }
    if (value.truncateToDouble() != value) {
      throw FormatException(
        '${field ?? 'value'}: expected int, got double $value',
      );
    }
    return value.toInt();
  }
  if (value is String) {
    final trimmed = value.trim();
    final asInt = int.tryParse(trimmed);
    if (asInt != null) {
      if (asInt.abs() >= kMaxAbsNumericValue) {
        throw FormatException('${field ?? 'value'}: int out of range: $value');
      }
      return asInt;
    }
    final asDouble = double.tryParse(trimmed);
    if (asDouble != null &&
        asDouble.isFinite &&
        asDouble.abs() < kMaxAbsNumericValue &&
        asDouble.truncateToDouble() == asDouble) {
      return asDouble.toInt();
    }
    throw FormatException('${field ?? 'value'}: cannot parse "$value" as int');
  }
  throw FormatException(
    '${field ?? 'value'}: expected int, got ${value.runtimeType}',
  );
}

double asDoubleOr(dynamic value, double fallback, {String? field}) {
  if (value == null) return fallback;
  if (value is num) {
    final d = value.toDouble();
    if (!d.isFinite || d.abs() >= kMaxAbsNumericValue) {
      throw FormatException(
        '${field ?? 'value'}: invalid numeric value: $value',
      );
    }
    return d;
  }
  if (value is String) {
    final trimmed = value.trim();
    final parsed = double.tryParse(trimmed);
    if (parsed != null &&
        parsed.isFinite &&
        parsed.abs() < kMaxAbsNumericValue) {
      return parsed;
    }
    throw FormatException(
      '${field ?? 'value'}: cannot parse "$value" as double',
    );
  }
  throw FormatException(
    '${field ?? 'value'}: expected double, got ${value.runtimeType}',
  );
}

String asStringOr(dynamic value, String fallback, {String? field}) {
  if (value == null) return fallback;
  if (value is String) return value;
  throw FormatException(
    '${field ?? 'value'}: expected String, got ${value.runtimeType}',
  );
}

String? asStringOrNull(dynamic value, {String? field}) {
  if (value == null) return null;
  if (value is String) return value;
  throw FormatException(
    '${field ?? 'value'}: expected String?, got ${value.runtimeType}',
  );
}

bool asBoolOr(dynamic value, bool fallback, {String? field}) {
  if (value == null) return fallback;
  if (value is bool) return value;
  throw FormatException(
    '${field ?? 'value'}: expected bool, got ${value.runtimeType}',
  );
}

int? asIntOrNull(dynamic value, {String? field}) {
  if (value == null) return null;
  return asIntOr(value, 0, field: field);
}

double? asDoubleOrNull(dynamic value, {String? field}) {
  if (value == null) return null;
  return asDoubleOr(value, 0.0, field: field);
}

// ===== Обязательные =====

int requireInt(dynamic value, {required String field}) {
  if (value == null) {
    throw FormatException('$field: required, got null');
  }
  return asIntOr(value, 0, field: field);
}

double requireDouble(dynamic value, {required String field}) {
  if (value == null) {
    throw FormatException('$field: required, got null');
  }
  return asDoubleOr(value, 0.0, field: field);
}

String requireString(dynamic value, {required String field}) {
  if (value == null) {
    throw FormatException('$field: required, got null');
  }
  return asStringOr(value, '', field: field);
}

/// Строгая валидация даты `yyyy-MM-dd`.
/// Возвращает исходную строку без нормализации — чтобы не менять
/// формат в существующих данных.
String requireDateString(dynamic value, {String field = 'date'}) {
  if (value == null) {
    throw FormatException('$field: required, got null');
  }
  if (value is! String) {
    throw FormatException('$field: expected String, got ${value.runtimeType}');
  }
  if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
    throw FormatException('$field: not yyyy-MM-dd format ("$value")');
  }
  if (DateTime.tryParse(value) == null) {
    throw FormatException('$field: not a valid date ("$value")');
  }
  return value;
}
