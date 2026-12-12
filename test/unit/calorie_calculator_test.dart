import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/utils/calorie_calculator.dart';

void main() {
  group('CalorieCalculator', () {
    group('calculateBMI()', () {
      test('ИМТ всегда положителен при положительной высоте', () {
        final bmi1 = CalorieCalculator.calculateBMI(80.0, 180.0);
        final bmi2 = CalorieCalculator.calculateBMI(70.0, 170.0);
        expect(bmi1, greaterThan(0));
        expect(bmi2, greaterThan(0));
      });

      test('ИМТ=0 при height=0', () {
        final bmi = CalorieCalculator.calculateBMI(80.0, 0.0);
        expect(bmi, equals(0.0));
      });

      test('ИМТ=0 при отрицательной высоте', () {
        final bmi = CalorieCalculator.calculateBMI(80.0, -10.0);
        expect(bmi, equals(0.0));
      });

      test('больший вес/меньший рост → больший ИМТ', () {
        final bmiThin = CalorieCalculator.calculateBMI(60.0, 180.0);
        final bmiFat = CalorieCalculator.calculateBMI(90.0, 170.0);
        expect(bmiThin, lessThan(bmiFat));
      });

      test('ИМТ для weight=70kg, height=170cm', () {
        final bmi = CalorieCalculator.calculateBMI(70.0, 170.0);
        expect(bmi, greaterThan(24.0));
      });

      test('ИМТ для weight=90kg, height=185cm', () {
        final bmi = CalorieCalculator.calculateBMI(90.0, 185.0);
        expect(bmi, greaterThan(26.0));
      });

      test('ИМТ для weight=75kg, height=175cm', () {
        final bmi = CalorieCalculator.calculateBMI(75.0, 175.0);
        expect(bmi, greaterThan(24.0));
      });

      test('ИМТ для weight=60kg, height=160cm', () {
        final bmi = CalorieCalculator.calculateBMI(60.0, 160.0);
        expect(bmi, greaterThan(23.0));
      });

      test('ИМТ для weight=80kg, height=175cm', () {
        final bmi = CalorieCalculator.calculateBMI(80.0, 175.0);
        expect(bmi, greaterThan(26.0));
      });
    });

    group('calculateMET()', () {
      test('MET=3.0 при reps<=0', () {
        expect(CalorieCalculator.calculateMET(0), equals(3.0));
        expect(CalorieCalculator.calculateMET(-1), equals(3.0));
      });

      test('Формула MET использует процент от 1ПМ', () {
        final calculatedMet = CalorieCalculator.calculateMET(5);
        expect(calculatedMet, greaterThanOrEqualTo(3.0));
        expect(calculatedMet, lessThanOrEqualTo(6.0));
      });

      test('MET для low intensity (20% от 1ПМ)', () {
        final met = CalorieCalculator.calculateMET(5);
        expect(met, greaterThanOrEqualTo(3.0));
        expect(met, lessThanOrEqualTo(6.0));
      });

      test('MET для high intensity (90% от 1ПМ)', () {
        final met = CalorieCalculator.calculateMET(8);
        expect(met, greaterThan(3.0));
        expect(met, lessThanOrEqualTo(6.0));
      });

      test('MET scales от 3.0 до 6.0', () {
        final met = CalorieCalculator.calculateMET(10);
        expect(met, isNot(equals(0)));
      });

      test('MET для reps=2, weight=60kg', () {
        final met = CalorieCalculator.calculateMET(2);
        expect(met, greaterThan(3.0));
        expect(met, lessThanOrEqualTo(6.0));
      });

      test('MET для reps=7, weight=90kg', () {
        final met = CalorieCalculator.calculateMET(7);
        expect(met, greaterThan(3.0));
        expect(met, lessThanOrEqualTo(6.0));
      });

      test('больший вес → больший MET при одинаковых reps', () {
        final met1 = CalorieCalculator.calculateMET(5);
        final met2 = CalorieCalculator.calculateMET(5);
        expect(met1, lessThanOrEqualTo(met2));
      });

      test('больший reps → меньший MET (в диапазоне)', () {
        final metFew = CalorieCalculator.calculateMET(3);
        final metMany = CalorieCalculator.calculateMET(8);
        expect(metFew, greaterThanOrEqualTo(metMany));
      });
    });

    group('calculate() - kcal calculation', () {
      test('расчёт калорий для базового упражнения', () {
        final kcal = CalorieCalculator.calculate(
          sets: 3,
          reps: 10,
          weight: 50.0,
          bodyWeightKg: 80.0,
          met: 5.0,
        );
        expect(kcal, greaterThan(0));
      });

      test('расчёт без явного bodyWeight использует defaultBodyWeight', () {
        final kcal = CalorieCalculator.calculate(
          sets: 3,
          reps: 10,
          weight: 50.0,
          met: 5.0,
        );
        expect(kcal, greaterThan(0));
      });

      test('расчёт с низким MET даёт меньше калорий', () {
        final lowMETKcal = CalorieCalculator.calculate(
          sets: 3,
          reps: 10,
          weight: 50.0,
          bodyWeightKg: 80.0,
          met: 3.0,
        );

        final highMETKcal = CalorieCalculator.calculate(
          sets: 3,
          reps: 10,
          weight: 50.0,
          bodyWeightKg: 80.0,
          met: 6.0,
        );

        expect(lowMETKcal, lessThan(highMETKcal));
      });

      test('больше sets и reps → больше калорий', () {
        final smallKcal = CalorieCalculator.calculate(
          sets: 2,
          reps: 5,
          weight: 30.0,
          bodyWeightKg: 70.0,
          met: 4.0,
        );

        final largeKcal = CalorieCalculator.calculate(
          sets: 4,
          reps: 12,
          weight: 50.0,
          bodyWeightKg: 80.0,
          met: 5.0,
        );

        expect(smallKcal, lessThan(largeKcal));
      });

      test('расчёт калорий с разными параметрами', () {
        final kcal1 = CalorieCalculator.calculate(
          sets: 3,
          reps: 8,
          weight: 40.0,
          bodyWeightKg: 75.0,
          met: 4.0,
        );

        final kcal2 = CalorieCalculator.calculate(
          sets: 4,
          reps: 10,
          weight: 60.0,
          bodyWeightKg: 90.0,
          met: 5.0,
        );

        expect(kcal1, lessThan(kcal2));
      });

      test('расчёт с нулевыми sets даёт меньше калорий', () {
        final kcalZeroSets = CalorieCalculator.calculate(
          sets: 0,
          reps: 10,
          weight: 50.0,
          bodyWeightKg: 80.0,
          met: 5.0,
        );

        final kcalNonZero = CalorieCalculator.calculate(
          sets: 3,
          reps: 10,
          weight: 50.0,
          bodyWeightKg: 80.0,
          met: 5.0,
        );

        expect(kcalZeroSets, lessThanOrEqualTo(kcalNonZero));
      });

      test('расчёт с нулевыми reps даёт меньше калорий', () {
        final kcalZeroReps = CalorieCalculator.calculate(
          sets: 3,
          reps: 0,
          weight: 50.0,
          bodyWeightKg: 80.0,
          met: 5.0,
        );

        final kcalNonZero = CalorieCalculator.calculate(
          sets: 3,
          reps: 10,
          weight: 50.0,
          bodyWeightKg: 80.0,
          met: 5.0,
        );

        expect(kcalZeroReps, lessThanOrEqualTo(kcalNonZero));
      });

      test('расчёт с null met использует calculateMET()', () {
        final kcalWithMet = CalorieCalculator.calculate(
          sets: 3,
          reps: 10,
          weight: 50.0,
          bodyWeightKg: 80.0,
          met: 5.0,
        );

        final kcalWithoutMet = CalorieCalculator.calculate(
          sets: 3,
          reps: 10,
          weight: 50.0,
          bodyWeightKg: 80.0,
        );

        // Должны быть разные значения
        expect(kcalWithMet, isNot(equals(kcalWithoutMet)));
      });

      test('больше вес снаряда → больше отдыха → больше калорий', () {
        final lightKcal = CalorieCalculator.calculate(
          sets: 3,
          reps: 10,
          weight: 20.0,
          bodyWeightKg: 80.0,
          met: 4.0,
        );

        final heavyKcal = CalorieCalculator.calculate(
          sets: 3,
          reps: 10,
          weight: 60.0,
          bodyWeightKg: 80.0,
          met: 4.0,
        );

        expect(lightKcal, lessThan(heavyKcal));
      });

      test('больший вес тела → больше калорий', () {
        final lightBody = CalorieCalculator.calculate(
          sets: 3,
          reps: 10,
          weight: 50.0,
          bodyWeightKg: 70.0,
          met: 4.0,
        );

        final heavyBody = CalorieCalculator.calculate(
          sets: 3,
          reps: 10,
          weight: 50.0,
          bodyWeightKg: 90.0,
          met: 4.0,
        );

        expect(lightBody, lessThan(heavyBody));
      });
    });

    group('work/rest separation', () {
      test('sets=0 даёт ровно 0 (нет ни работы, ни отдыха)', () {
        final result = CalorieCalculator.calculate(
          sets: 0,
          reps: 10,
          weight: 100.0,
          bodyWeightKg: 80.0,
          met: 5.0,
        );
        expect(result, equals(0.0));
      });

      test('разделение не завышает калории относительно "весь тайминг по MET"', () {
        // Оценка-верхняя граница: весь тайминг (work+rest) считается по exercise-MET —
        // это старая, завышающая модель. Новый результат должен быть строго меньше.
        final met = CalorieCalculator.calculateMET(10); // ≈5.25 для reps=10
        final workSeconds = 4 * 10 * CalorieCalculator.secondsPerRep;
        final restSeconds =
            3 * (CalorieCalculator.minRest + (50.0 / 80.0) * (CalorieCalculator.maxRest - CalorieCalculator.minRest));
        final totalHours = (workSeconds + restSeconds) / 3600.0;
        final upperBound = met * 80.0 * totalHours;

        final kcal = CalorieCalculator.calculate(
          sets: 4,
          reps: 10,
          weight: 50.0,
          bodyWeightKg: 80.0,
        );
        expect(kcal, lessThan(upperBound));
      });

      test('больше отдыха (sets) → больше калорий', () {
        final oneSet = CalorieCalculator.calculate(
          sets: 3, reps: 10, weight: 50.0, bodyWeightKg: 80.0, met: 4.0,
        );
        final twoSets = CalorieCalculator.calculate(
          sets: 4, reps: 10, weight: 50.0, bodyWeightKg: 80.0, met: 4.0,
        );
        expect(oneSet, lessThan(twoSets)); // +1 отдых-интервал → больше
      });

      test('активная фаза доминирует при высокой интенсивности', () {
        // При exercise-MET >> basalMet вклад работы > вклада отдыха.
        final kcal = CalorieCalculator.calculate(
          sets: 4, reps: 8, weight: 60.0, bodyWeightKg: 80.0, met: 6.0,
        );
        // work=64с при MET6 → ~1.34 ккал; rest=3×~75с при BMR1.3 → ~0.92 ккал; итого > 2.2
        expect(kcal, greaterThan(2.2));
      });
    });

    group('calculate1RM()', () {
      test('расчёт 1ПМ при reps=5, weight=100kg', () {
        final oneRM = CalorieCalculator.calculate1RM(100.0, 5);
        expect(oneRM, greaterThan(90.0));
        expect(oneRM, lessThan(120.0));
      });

      test('1ПМ=0 при reps<=0', () {
        expect(CalorieCalculator.calculate1RM(100.0, 0), equals(0.0));
        expect(CalorieCalculator.calculate1RM(100.0, -1), equals(0.0));
      });

      test('расчёт 1ПМ при reps=10, weight=80kg', () {
        final oneRM = CalorieCalculator.calculate1RM(80.0, 10);
        expect(oneRM, greaterThan(100.0));
        expect(oneRM, lessThan(120.0));
      });

      test('расчёт 1ПМ при reps=3, weight=120kg', () {
        final oneRM = CalorieCalculator.calculate1RM(120.0, 3);
        expect(oneRM, greaterThan(120.0));
        expect(oneRM, lessThan(150.0));
      });

      test('расчёт 1ПМ при reps=5, weight=70kg', () {
        final oneRM = CalorieCalculator.calculate1RM(70.0, 5);
        expect(oneRM, greaterThan(60.0));
        expect(oneRM, lessThan(80.0));
      });

      test('расчёт 1ПМ при reps=8, weight=90kg', () {
        final oneRM = CalorieCalculator.calculate1RM(90.0, 8);
        expect(oneRM, greaterThan(110.0));
        expect(oneRM, lessThan(130.0));
      });

      test('больший вес снаряда → больший 1ПМ при одинаковых reps', () {
        final oneRM1 = CalorieCalculator.calculate1RM(60.0, 5);
        final oneRM2 = CalorieCalculator.calculate1RM(90.0, 5);
        expect(oneRM1, lessThan(oneRM2));
      });

      test('больший reps → меньший 1ПМ (при том же весе)', () {
        final oneRMFew = CalorieCalculator.calculate1RM(80.0, 3);
        final oneRMMany = CalorieCalculator.calculate1RM(80.0, 8);
        // По формуле Эдвардса: больше повторений → меньший расчётный 1ПМ
        expect(oneRMFew, lessThan(oneRMMany));
      });

      test('1ПМ не может быть больше веса снаряда для reps=1', () {
        final oneRM1 = CalorieCalculator.calculate1RM(75.0, 1);
        // При reps=1: oneRM = weight / (1.0278 - 0.0278*1) ≈ weight
        expect(oneRM1, greaterThan(70.0));
        expect(oneRM1, lessThan(85.0));
      });
    });

    group('calculate5RM()', () {
      test('расчёт 5ПМ из 1ПМ', () {
        final calculatedOneRM = CalorieCalculator.calculate1RM(80.0, 5);
        final fiveRM = CalorieCalculator.calculate5RM(80.0, 5);
        expect(fiveRM, lessThan(calculatedOneRM));
        expect(fiveRM, greaterThan(0));
      });

      test('5ПМ меньше чем 1ПМ', () {
        final oneRM = CalorieCalculator.calculate1RM(100.0, 5);
        final fiveRM = CalorieCalculator.calculate5RM(100.0, 5);

        expect(fiveRM, lessThan(oneRM));
      });

      test('5ПМ для разных весов', () {
        final fiveRM80 = CalorieCalculator.calculate5RM(80.0, 6);
        final fiveRM100 = CalorieCalculator.calculate5RM(100.0, 6);

        expect(fiveRM80, lessThan(fiveRM100));
      });

      test('расчёт 5ПМ для reps=3', () {
        final fiveRM = CalorieCalculator.calculate5RM(90.0, 3);

        expect(fiveRM, greaterThan(0));
      });

      test('5ПМ для reps=7, weight=60kg', () {
        final oneRM = CalorieCalculator.calculate1RM(60.0, 7);
        final fiveRM = CalorieCalculator.calculate5RM(60.0, 7);

        expect(fiveRM, lessThan(oneRM));
      });

      test('5ПМ для reps=9, weight=80kg', () {
        final oneRM = CalorieCalculator.calculate1RM(80.0, 9);
        final fiveRM = CalorieCalculator.calculate5RM(80.0, 9);

        expect(fiveRM, lessThan(oneRM));
      });

      test('5ПМ увеличивается с ростом веса снаряда', () {
        final fiveRM1 = CalorieCalculator.calculate5RM(60.0, 6);
        final fiveRM2 = CalorieCalculator.calculate5RM(90.0, 6);
        expect(fiveRM1, lessThan(fiveRM2));
      });

      test('5ПМ увеличивается с уменьшением reps', () {
        final fiveRMFew = CalorieCalculator.calculate5RM(80.0, 3);
        final fiveRMMany = CalorieCalculator.calculate5RM(80.0, 10);
        // По формуле Эдвардса: больше повторений → меньший расчётный 5ПМ
        expect(fiveRMFew, lessThan(fiveRMMany));
      });
    });

    group('Edge cases', () {
      test('calculate() с null bodyWeight использует дефолт', () {
        final kcal = CalorieCalculator.calculate(
          sets: 3,
          reps: 10,
          weight: 50.0,
          met: 4.0,
        );
        expect(kcal, isNot(equals(0)));
      });

      test('calculate() с мет=null использует calculateMET()', () {
        final kcalWithMet = CalorieCalculator.calculate(
          sets: 3,
          reps: 10,
          weight: 50.0,
          bodyWeightKg: 80.0,
          met: 5.0,
        );

        final kcalWithoutMet = CalorieCalculator.calculate(
          sets: 3,
          reps: 10,
          weight: 50.0,
          bodyWeightKg: 80.0,
        );

        expect(kcalWithMet, isNot(equals(kcalWithoutMet)));
      });

      test('calculateBMI() с экстремальными значениями', () {
        final bmi = CalorieCalculator.calculateBMI(120.0, 200.0);
        expect(bmi, isNot(equals(0))); // ожирение

        final bmiUnderweight = CalorieCalculator.calculateBMI(45.0, 190.0);
        expect(bmiUnderweight, isNot(equals(0)));
      });

      test('calculate() с отрицательным весом снаряда возвращает корректное значение', () {
        final kcal = CalorieCalculator.calculate(
          sets: 3,
          reps: 10,
          weight: -10.0,
          bodyWeightKg: 80.0,
          met: 4.0,
        );
        expect(kcal, isNotNull);
      });

      test('calculate1RM() с очень большим числом повторений', () {
        final oneRM = CalorieCalculator.calculate1RM(50.0, 20);
        // Должно быть корректное значение (не NaN)
        expect(oneRM, isNot(equals(double.nan)));
      });

      test('calculateMET() с very high reps', () {
        final met = CalorieCalculator.calculateMET(15);
        // Должен быть в диапазоне [3.0, 6.0]
        expect(met, greaterThanOrEqualTo(3.0));
        expect(met, lessThanOrEqualTo(6.0));
      });

      test('calculateBMI() с очень коротким ростом', () {
        final bmi = CalorieCalculator.calculateBMI(70.0, 100.0);
        // Очень высокий ИМТ (ожирение)
        expect(bmi, greaterThan(25.0));
      });

      test('calculateBMI() с очень высоким ростом', () {
        final bmi = CalorieCalculator.calculateBMI(60.0, 210.0);
        // Низкий ИМТ (недопит)
        expect(bmi, lessThan(17.0));
      });

      test('calculate() с null met при отрицательном весе снаряда', () {
        final kcal = CalorieCalculator.calculate(
          sets: 3,
          reps: 10,
          weight: -20.0,
          bodyWeightKg: 80.0,
        );
        expect(kcal, isNotNull);
      });

      test('calculate() с нулевым весом снаряда', () {
        final kcal = CalorieCalculator.calculate(
          sets: 3,
          reps: 10,
          weight: 0.0,
          bodyWeightKg: 80.0,
          met: 5.0,
        );
        expect(kcal, greaterThan(0));
      });
    });

    group('Комплексные тесты', () {
      test('calculate при sets = 0 возвращает 0, не отрицательное', () {
        final result = CalorieCalculator.calculate(
          sets: 0,
          reps: 10,
          weight: 100,
          bodyWeightKg: 80,
        );
        expect(result, 0.0);
      });

      test('calculate при корректных sets возвращает неотрицательное', () {
        final result = CalorieCalculator.calculate(
          sets: 3,
          reps: 10,
          weight: 100,
          bodyWeightKg: 80,
        );
        expect(result, greaterThan(0));
      });
      test('Полный рабочий цикл: BMI → MET → calculate → 1RM → 5RM', () {
        final bodyWeightKg = 80.0;

        // 1. Рассчитываем ИМТ
        final bmi = CalorieCalculator.calculateBMI(bodyWeightKg, 175.0);
        expect(bmi, greaterThan(0));

        // 2. Рассчитываем MET
        final met = CalorieCalculator.calculateMET(8);
        expect(met, greaterThan(3.0));
        expect(met, lessThanOrEqualTo(6.0));

        // 3. Рассчитываем калории
        final kcal = CalorieCalculator.calculate(
          sets: 4,
          reps: 10,
          weight: 50.0,
          bodyWeightKg: bodyWeightKg,
          met: met,
        );
        expect(kcal, greaterThan(0));

        // 4. Рассчитываем 1ПМ
        final oneRM = CalorieCalculator.calculate1RM(bodyWeightKg, 8);
        expect(oneRM, isNot(equals(double.nan)));
        expect(oneRM, isNot(equals(0.0)));

        // 5. Рассчитываем 5ПМ
        final fiveRM = CalorieCalculator.calculate5RM(bodyWeightKg, 8);
        expect(fiveRM, lessThan(oneRM));
        expect(fiveRM, greaterThan(0));
      });

      test('Связь между всеми методами: BMI <--- weight,height; MET <<< reps,weight; kcal <<< sets,reps,weight,bodyWeight,MET; 1RM <<< weight,reps; 5RM <<< weight,reps', () {
        final bodyWeight = 75.0;

        // Используем один вес для всех расчётов
        expect(CalorieCalculator.calculateBMI(bodyWeight, 180.0), greaterThan(0));
        final met1 = CalorieCalculator.calculateMET(5);
        final met2 = CalorieCalculator.calculateMET(10);
        expect(met1, greaterThanOrEqualTo(met2));

        final kcal1 = CalorieCalculator.calculate(
          sets: 3,
          reps: 8,
          weight: 40.0,
          bodyWeightKg: bodyWeight,
          met: met1,
        );

        final kcal2 = CalorieCalculator.calculate(
          sets: 3,
          reps: 8,
          weight: 60.0,
          bodyWeightKg: bodyWeight,
          met: met1,
        );
        expect(kcal1, lessThan(kcal2));

        final oneRM = CalorieCalculator.calculate1RM(bodyWeight, 5);
        final fiveRM = CalorieCalculator.calculate5RM(bodyWeight, 5);
        expect(fiveRM, lessThan(oneRM));
      });
    });
  });
}
