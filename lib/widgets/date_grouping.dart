/// Универсальные контейнеры для группировки записей по датам.
///
/// Используются в журнале тренировок (`WorkoutEntry`) и в журнале
/// измерений (`MeasurementEntry`), а также могут применяться в любой
/// другой сущности с датой.
///
/// Обобщение через `<T>` — тип элемента внутри группы. Поле `items`
/// хранит элементы дня (в журнале — записи тренировок, в измерениях —
/// замеры).
class DayGroup<T> {
  final String date;
  final List<T> items;
  DayGroup({required this.date, required this.items});
}

class MonthGroup<T> {
  final int year;
  final int month;
  final List<DayGroup<T>> days;
  MonthGroup({required this.year, required this.month, required this.days});
}

class YearGroup<T> {
  final int year;
  final List<MonthGroup<T>> months;
  YearGroup({required this.year, required this.months});
}