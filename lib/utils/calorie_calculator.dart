class CalorieCalculator {
  static const double secondsPerRep = 2.0;       // среднее время на повторение (секунды)
  static const double defaultBodyWeight = 80.0;  // вес по умолчанию
  static const double minRest = 30.0;            // мин. отдых (сек)
  static const double maxRest = 90.0;            // макс. отдых (сек)
  /// Базовый метаболизм (BMR) в MET — энергия покоя во время отдыха между подходами.
  /// Отдых считается по нему, а не по exercise-MET (см. `calculate`).
  static const double basalMet = 1.3;            // ~BMR, настраивается при калибровке
  
  /// Рассчет ИМТ
  static double calculateBMI(double weightKg, double heightCm) {
    if (heightCm <= 0) return 0;
    final heightM = heightCm / 100;
    return weightKg / (heightM * heightM);
  }
  
  /// Расчёт MET на основе процента от 1ПМ
  static double calculateMET(int reps) {
    if (reps <= 0) return 3.0;
    double percentage = 1.0278 - 0.0278 * reps;
    percentage = percentage.clamp(0.0, 1.0);
    if (percentage <= 0.3) return 3.0;
    if (percentage >= 0.9) return 6.0;
    return 3.0 + (percentage - 0.3) / (0.9 - 0.3) * 3.0;
  }

  /// Расчёт калорий для одного упражнения.
  ///
  /// Тайминг сета разбит на две фазы с разным метаболическим эквивалентом:
  /// - **Работа** (`sets·reps·secondsPerRep`) — энергия при [effectiveMET].
  /// - **Отдых между подходами** `((sets-1)·restSeconds)` — энергия при базовом
  ///   метаболизме ([basalMet], ~BMR). Во время отдыха интенсивность ≈ покой,
  ///   поэтому применение exercise-MET ко всему времени завышало калории в ~2×.
  ///
  /// `kcal = MET·BW·workHours + basalMet·BW·restHours`.
  ///
  /// Возвращает неотрицательное значение: при sets = 0 (кардио или ошибка ввода)
  /// нет ни работы, ни отдыха → ровно 0.0. Внутренний расчёт; в UI калории не
  /// отображаются (`01-product.md § Продуктовые решения`).
  static double calculate({
    required int sets,
    required int reps,
    required double weight,
    double? bodyWeightKg,
    double? met,
  }) {
    final effectiveBodyWeight = bodyWeightKg ?? defaultBodyWeight;
    final effectiveMET = met ?? calculateMET(reps);

    // Фаза работы: подъём веса, энергия при exercise-MET.
    final double workSeconds = sets * reps * secondsPerRep;
    final double activeKcal = effectiveMET * effectiveBodyWeight * (workSeconds / 3600.0);

    // Фаза отдыха между подходами: базовый метаболизм (~BMR), а не exercise-MET.
    // Время отдыха зависит от веса снаряда относительно веса тела.
    final double maxWeightForRest = effectiveBodyWeight;
    double restSeconds = minRest + (weight / maxWeightForRest) * (maxRest - minRest);
    restSeconds = restSeconds.clamp(minRest, maxRest);
    // Отдых есть только между подходами: для sets=0 или sets=1 — ноль.
    final int restIntervals = sets > 1 ? sets - 1 : 0;
    final double restKcal = basalMet * effectiveBodyWeight * ((restIntervals * restSeconds) / 3600.0);

    return activeKcal + restKcal;
  }

  /// Расчёт 1ПМ (одноповторный максимум) по формуле Бжицки (Brzycki)
  static double calculate1RM(double weight, int reps) {
    if (reps <= 0) return 0;
    final oneRM = weight / (1.0278 - 0.0278 * reps);
    return oneRM;
  }

  /// Расчёт 5ПМ (максимальный вес на 5 повторений)
  static double calculate5RM(double weight, int reps) {
    final oneRM = calculate1RM(weight, reps);
    final fiveRM = oneRM * (1.0278 - 0.0278 * 5);
    return fiveRM;
  }
}