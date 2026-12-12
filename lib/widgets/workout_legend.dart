import 'package:material_ui/material_ui.dart';

/// Содержимое диалога «Что значат цифры?» для силовых упражнений.
class StrengthCardLegend extends StatelessWidget {
  const StrengthCardLegend({super.key});

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(
        style: DefaultTextStyle.of(context).style,
        children: const [
          TextSpan(text: '• '),
          TextSpan(
            text: '3×10 | 50 кг',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          TextSpan(text: ' — 3 подхода по 10 повторений, вес 50 кг.\n'),
          TextSpan(text: '• '),
          TextSpan(
            text: 'Цель',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          TextSpan(
            text: ' — вес, к которому вы стремитесь. Зелёный + — превысили, '
                'жёлтый − — не достигли.\n',
          ),
          TextSpan(text: '• '),
          TextSpan(
            text: '1ПМ',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          TextSpan(text: ' — расчётный максимум на 1 повторение.\n'),
          TextSpan(text: '• '),
          TextSpan(
            text: '5ПМ',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          TextSpan(text: ' — расчётный максимум на 5 повторений.\n'),
          TextSpan(text: '• '),
          TextSpan(
            text: 'Тоннаж',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          TextSpan(
            text: ' — общий поднятый вес за упражнение '
                '(вес × повторы × подходы).\n',
          ),
          TextSpan(text: '• '),
          TextSpan(
            text: '🏆',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          TextSpan(text: ' — ваш рекорд тоннажа для этого упражнения.\n'),
        ],
      ),
    );
  }
}

/// Содержимое диалога «Что значат цифры?» для кардио-упражнений.
class CardioCardLegend extends StatelessWidget {
  const CardioCardLegend({super.key});

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(
        style: DefaultTextStyle.of(context).style,
        children: const [
          TextSpan(text: '• '),
          TextSpan(
            text: 'Интенсивность 0–10',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          TextSpan(
            text: ' — насколько тяжело далась тренировка. '
                '0 — очень легко, 10 — на пределе.\n',
          ),
          TextSpan(text: '• '),
          TextSpan(
            text: 'Длительность',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          TextSpan(text: ' — время выполнения в минутах.'),
        ],
      ),
    );
  }
}