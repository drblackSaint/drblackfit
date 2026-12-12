import 'dart:convert';

/// Результат попытки восстановить данные из битого содержимого.
///
/// `totalFound` — сколько top-level объектов `{...}` найдено в исходнике
/// (для `as-is` — длина массива; для `wrap-object` — 1; для
/// `trim-tail` — сколько распарсилось после обрезки; для `scan-braces`
/// — сколько top-level `{}` обнаружил сканер).
///
/// `skipped` — из `totalFound` сколько не удалось превратить в `T`
/// через `_fromMap`. Для `TrainingDayEntry` почти всегда 0: внутренние
/// `PlannedExercise` отбрасываются внутри `fromMap` (см. javadoc
/// `tryRecoverFromString` в PR 3).
///
/// `strategy` — 'as-is' | 'wrap-object' | 'trim-tail' | 'scan-braces' |
/// 'none'. `error` — при `success == false`.
class RecoveryAttempt<T> {
  final bool success;
  final List<T> recovered;
  final int totalFound;
  final int skipped;
  final String strategy;
  final String? error;

  const RecoveryAttempt({
    required this.success,
    required this.recovered,
    required this.totalFound,
    required this.skipped,
    required this.strategy,
    this.error,
  });

  factory RecoveryAttempt.failure(String error) => RecoveryAttempt(
        success: false,
        recovered: const [],
        totalFound: 0,
        skipped: 0,
        strategy: 'none',
        error: error,
      );
}

/// Пытается восстановить `T` из битого содержимого.
///
/// Стратегии в порядке убывания строгости:
///  1. **as-is** — `jsonDecode` дал `List` (даже пустой — валидный файл).
///  2. **wrap-object** — содержимое `{...}` (один объект), оборачиваем
///     в `[{...}]`.
///  3. **trim-tail** — обрезаем хвост до последней валидной `}` на
///     верхнем уровне (сканер скобок: `}` внутри строк и escape не
///     считаются), добавляем `]`, парсим.
///  4. **scan-braces** — извлекаем все top-level `{...}` сканером
///     скобок, каждый парсим отдельно.
///
/// Первая стратегия с непустым результатом (для as-is — с непустым
/// **или валидным пустым** списком) выигрывает. `strategy` показывает
/// пользователю, что произошло. `totalFound`/`skipped` — см.
/// [RecoveryAttempt].
///
/// **Известное ограничение:** для `TrainingDayEntry` `skipped` почти
/// всегда 0 — `_parseExercises` внутри `fromMap` не бросает (отбрасывает
/// невалидные `PlannedExercise` с `debugPrint`). Preview покажет
/// «восстановлено 1 из 1», но внутри дня часть упражнений может быть
/// потеряна. Это осознанно: день восстановлен, потерянные упражнения —
/// данные второго порядка.
RecoveryAttempt<T> tryRecoverFromString<T>(
  String contents,
  T Function(Map<String, dynamic>) fromMap,
) {
  final asIs = _tryAsIs(contents, fromMap);
  if (asIs != null) return asIs;

  final wrapped = _tryWrapObject(contents, fromMap);
  if (wrapped != null) return wrapped;

  final trimmed = _tryTrimTail(contents, fromMap);
  if (trimmed != null) return trimmed;

  final scanned = _tryScanBraces(contents, fromMap);
  if (scanned != null) return scanned;

  return RecoveryAttempt.failure(
    'Не удалось извлечь данные: ни одна стратегия не сработала',
  );
}

/// `jsonDecode(contents)` → `List`. Успех — даже для пустого `[]`.
RecoveryAttempt<T>? _tryAsIs<T>(
  String contents,
  T Function(Map<String, dynamic>) fromMap,
) {
  final List<dynamic> decoded;
  try {
    final raw = jsonDecode(contents);
    if (raw is! List) return null;
    decoded = raw;
  } catch (_) {
    return null;
  }
  final recovered = <T>[];
  var skipped = 0;
  for (final item in decoded) {
    if (item is! Map<String, dynamic>) {
      skipped++;
      continue;
    }
    try {
      recovered.add(fromMap(item));
    } catch (_) {
      skipped++;
    }
  }
  return RecoveryAttempt(
    success: true,
    recovered: recovered,
    totalFound: decoded.length,
    skipped: skipped,
    strategy: 'as-is',
  );
}

/// Содержимое — один объект `{...}`. Оборачиваем в `[{...}]`.
/// Успех только при непустом результате.
RecoveryAttempt<T>? _tryWrapObject<T>(
  String contents,
  T Function(Map<String, dynamic>) fromMap,
) {
  final trimmed = contents.trim();
  if (!trimmed.startsWith('{') || !trimmed.endsWith('}')) return null;
  final List<dynamic> decoded;
  try {
    final raw = jsonDecode('[$trimmed]');
    if (raw is! List) return null;
    decoded = raw;
  } catch (_) {
    return null;
  }
  final recovered = <T>[];
  var skipped = 0;
  for (final item in decoded) {
    if (item is! Map<String, dynamic>) {
      skipped++;
      continue;
    }
    try {
      recovered.add(fromMap(item));
    } catch (_) {
      skipped++;
    }
  }
  if (recovered.isEmpty) return null;
  return RecoveryAttempt(
    success: true,
    recovered: recovered,
    totalFound: decoded.length,
    skipped: skipped,
    strategy: 'wrap-object',
  );
}

/// Обрезаем хвост до последней валидной `}` на верхнем уровне, добавляем
/// `]`, парсим. Сканер скобок — чтобы `}` внутри строк (`"было {x}"`)
/// и escaped `\}` не сбивали.
///
/// Пример: `[{"id":1},{"id":2}` → `[{"id":1},{"id":2}]`.
RecoveryAttempt<T>? _tryTrimTail<T>(
  String contents,
  T Function(Map<String, dynamic>) fromMap,
) {
  final lastTopClose = _findLastTopLevelCloseBrace(contents);
  if (lastTopClose < 0) return null;
  final trimmed = '${contents.substring(0, lastTopClose + 1)}]';
  final List<dynamic> decoded;
  try {
    final raw = jsonDecode(trimmed);
    if (raw is! List) return null;
    decoded = raw;
  } catch (_) {
    return null;
  }
  final recovered = <T>[];
  var skipped = 0;
  for (final item in decoded) {
    if (item is! Map<String, dynamic>) {
      skipped++;
      continue;
    }
    try {
      recovered.add(fromMap(item));
    } catch (_) {
      skipped++;
    }
  }
  if (recovered.isEmpty) return null;
  return RecoveryAttempt(
    success: true,
    recovered: recovered,
    totalFound: decoded.length,
    skipped: skipped,
    strategy: 'trim-tail',
  );
}

/// Сбалансированный скан: извлекаем все top-level `{...}`. Учитываем
/// строки (`{`/`}` внутри `"..."`), escape (`\"`, `\\`), вложенность
/// (`trainingday.exercises: [{...}]` — top-level только внешний `{`).
/// `}` без `{` игнорируется (depth не уходит в минус).
RecoveryAttempt<T>? _tryScanBraces<T>(
  String contents,
  T Function(Map<String, dynamic>) fromMap,
) {
  final recovered = <T>[];
  var totalFound = 0;
  var skipped = 0;

  var depth = 0;
  var inString = false;
  var escape = false;
  var start = -1;

  for (var i = 0; i < contents.length; i++) {
    final c = contents[i];
    if (escape) {
      escape = false;
      continue;
    }
    if (c == '\\') {
      escape = true;
      continue;
    }
    if (c == '"') {
      inString = !inString;
      continue;
    }
    if (inString) continue;

    if (c == '{') {
      if (depth == 0) start = i;
      depth++;
    } else if (c == '}') {
      if (depth > 0) {
        depth--;
        if (depth == 0 && start >= 0) {
          totalFound++;
          try {
            final obj = jsonDecode(contents.substring(start, i + 1));
            if (obj is Map<String, dynamic>) {
              try {
                recovered.add(fromMap(obj));
              } catch (_) {
                skipped++;
              }
            } else {
              skipped++;
            }
          } catch (_) {
            skipped++;
          }
          start = -1;
        }
      }
    }
  }

  if (recovered.isEmpty) return null;
  return RecoveryAttempt(
    success: true,
    recovered: recovered,
    totalFound: totalFound,
    skipped: skipped,
    strategy: 'scan-braces',
  );
}

/// Позиция последней `}` на верхнем уровне (вне строк, с учётом escape).
/// `-1`, если валидной `}` нет. Симметрично `_tryScanBraces`, но
/// возвращает только позицию — для `trim-tail`.
int _findLastTopLevelCloseBrace(String contents) {
  var depth = 0;
  var inString = false;
  var escape = false;
  var lastClose = -1;

  for (var i = 0; i < contents.length; i++) {
    final c = contents[i];
    if (escape) {
      escape = false;
      continue;
    }
    if (c == '\\') {
      escape = true;
      continue;
    }
    if (c == '"') {
      inString = !inString;
      continue;
    }
    if (inString) continue;

    // Только `{`/`}` — для trim-tail нас интересуют границы объектов.
    // `[`/`]` — контейнер массива и вложенные массивы (trainingday.
    // exercises) — не сбивают depth, иначе `}` первого объекта в
    // `[{...},{...}` никогда не даст depth==0.
    if (c == '{') {
      depth++;
    } else if (c == '}') {
      // `}` без парной `{` не считается валидным закрытием (как в
      // `_tryScanBraces`): иначе лишняя `}` в `[{"id":1}]}` обновляла
      // бы `lastClose`, trim-tail строил бы невалидный JSON и
      // проигрывал scan-braces (пользователь видел другую стратегию).
      if (depth > 0) {
        depth--;
        if (depth == 0) lastClose = i;
      }
    }
  }
  return lastClose;
}