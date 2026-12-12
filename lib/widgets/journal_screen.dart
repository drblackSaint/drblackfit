// lib/widgets/journal_screen.dart
//
// Журнал тренировок как отдельный экран.
//
// Нужен, чтобы открывать журнал из «Рекордов» пушем: `WorkoutTable` сам
// по себе — это `Column` без `Scaffold` (он тело вкладки), поэтому без
// обёртки не было бы ни шапки, ни кнопки «Назад».
import 'package:material_ui/material_ui.dart';

import 'glass_app_bar.dart';
import 'gradient_scaffold.dart';
import 'workout_table.dart';

class JournalScreen extends StatelessWidget {
  /// Запись, к которой нужно перейти при открытии: её день раскрывается,
  /// сама запись подсвечивается и прокручивается в видимую область.
  final int? initialWorkoutEntryId;

  const JournalScreen({super.key, this.initialWorkoutEntryId});

  @override
  Widget build(BuildContext context) {
    return GradientScaffold(
      appBar: GlassAppBar(
        title: 'Журнал тренировок',
        baseColor: Colors.amber,
        elevation: 0,
      ),
      body: WorkoutTable(initialWorkoutEntryId: initialWorkoutEntryId),
    );
  }
}
