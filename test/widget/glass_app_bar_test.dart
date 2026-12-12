import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/widgets/glass_app_bar.dart';
import 'package:drblackfit/widgets/profile_table.dart';

void main() {
  late Directory tempDir;
  late AppDataStore store;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('drblackfit_glass_app_bar_');
    DataManager.directoryProvider = () async => tempDir;
    DataManager.persistChanges = false;
    store = await AppDataStore.createForTesting();
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Widget wrap({required PreferredSizeWidget appBar}) =>
      ChangeNotifierProvider<AppDataStore>.value(
        value: store,
        child: MaterialApp(
          home: Scaffold(appBar: appBar, body: const SizedBox.shrink()),
        ),
      );

  testWidgets('default: иконка видна и открывает ProfileTable', (tester) async {
    await tester.pumpWidget(
      wrap(
        appBar: const GlassAppBar(title: 'T', baseColor: Colors.teal),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('glassAppBar_profileButton')), findsOneWidget);

    await tester.tap(find.byKey(const Key('glassAppBar_profileButton')));
    await tester.pumpAndSettle();

    expect(find.byType(ProfileTable), findsOneWidget);
  });

  testWidgets('onProfileTap перехватывает иконку и не пушит ProfileTable', (
    tester,
  ) async {
    var called = false;
    await tester.pumpWidget(
      wrap(
        appBar: GlassAppBar(
          title: 'T',
          baseColor: Colors.teal,
          onProfileTap: () async {
            called = true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('glassAppBar_profileButton')));
    await tester.pumpAndSettle();

    expect(called, isTrue);
    expect(find.byType(ProfileTable), findsNothing);
  });

  testWidgets(
    'enableProfileNavigation: false — иконка видна, ProfileTable не пушится',
    (tester) async {
      await tester.pumpWidget(
        wrap(
          appBar: const GlassAppBar(
            title: 'T',
            baseColor: Colors.teal,
            enableProfileNavigation: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('glassAppBar_profileButton')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('glassAppBar_profileButton')));
      await tester.pumpAndSettle();

      expect(find.byType(ProfileTable), findsNothing);
    },
  );

  testWidgets('кастомный leading переопределяет иконку профиля', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrap(
        appBar: const GlassAppBar(
          title: 'T',
          baseColor: Colors.teal,
          leading: Icon(Icons.star),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('glassAppBar_profileButton')), findsNothing);
    expect(find.byIcon(Icons.star), findsOneWidget);
  });

  testWidgets('корневой экран — только иконка профиля, без кнопки назад', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrap(
        appBar: const GlassAppBar(title: 'T', baseColor: Colors.teal),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('glassAppBar_profileButton')), findsOneWidget);
    expect(find.byKey(const Key('glassAppBar_backButton')), findsNothing);
  });

  testWidgets('вложенный экран — кнопка назад + иконка профиля', (
    tester,
  ) async {
    await tester.pumpWidget(
      ChangeNotifierProvider<AppDataStore>.value(
        value: store,
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => Navigator.push(
                  ctx,
                  MaterialPageRoute(
                    builder: (_) => Scaffold(
                      appBar: const GlassAppBar(
                        title: 'T',
                        baseColor: Colors.teal,
                      ),
                    ),
                  ),
                ),
                child: const Text('Открыть'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Открыть'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('glassAppBar_backButton')), findsOneWidget);
    expect(find.byKey(const Key('glassAppBar_profileButton')), findsOneWidget);

    // Тап по «назад» возвращает на корневой экран.
    await tester.tap(find.byKey(const Key('glassAppBar_backButton')));
    await tester.pumpAndSettle();
    expect(find.text('Открыть'), findsOneWidget);
  });
}
