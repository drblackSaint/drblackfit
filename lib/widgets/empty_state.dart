import 'package:material_ui/material_ui.dart';

/// Универсальный виджет для пустых списков.
///
/// Показывается, когда данных нет: вместо голого `ListView` рисуем
/// дружелюбное сообщение с иконкой и, при необходимости, кнопкой действия.
///
/// Пример использования:
/// ```dart
/// EmptyState(
///   icon: Icons.fitness_center,
///   title: 'Журнал пуст',
///   message: 'Здесь будут ваши тренировки...',
///   action: ElevatedButton.icon(
///     onPressed: _addEntry,
///     icon: const Icon(Icons.add),
///     label: const Text('Добавить первую тренировку'),
///   ),
/// )
/// ```
class EmptyState extends StatelessWidget {
  /// Иконка сверху.
  final IconData icon;

  /// Заголовок: короткий, 2–4 слова.
  final String title;

  /// Описание: 1–3 предложения, объясняющее, что делать.
  final String message;

  /// Опциональная кнопка действия.
  final Widget? action;

  /// Отступы вокруг всего блока.
  final EdgeInsets padding;

  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.action,
    this.padding = const EdgeInsets.symmetric(horizontal: 32),
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Center(
      child: SingleChildScrollView(
        padding: padding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 64,
              color: colorScheme.onSurface.withAlpha(100),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                color: colorScheme.onSurface.withAlpha(180),
                height: 1.4,
              ),
            ),
            if (action != null) ...[
              const SizedBox(height: 24),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}