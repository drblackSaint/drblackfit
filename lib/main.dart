// lib/main.dart
import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:material_ui/material_ui.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show GlobalCupertinoLocalizations;
import 'package:flutter_localizations/flutter_localizations.dart'
    hide GlobalMaterialLocalizations, GlobalCupertinoLocalizations;
import 'widgets/workout_table.dart';
import 'widgets/exercise_table.dart';
import 'widgets/progress_chart_screen.dart';
import 'widgets/pr_dashboard_screen.dart';
import 'widgets/gradient_scaffold.dart';
import 'widgets/settings_screen.dart';
import 'utils/backup_manager.dart';
import 'widgets/training_day_table.dart';
import 'package:provider/provider.dart';
import 'repositories/app_data_store.dart';
import 'widgets/glass_app_bar.dart';
import 'utils/message_notifier.dart';
import 'widgets/measurement_table.dart';
import 'utils/help_text.dart';
import 'widgets/profile_table.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'theme/app_themes.dart';
import 'dialogs/export_data_dialog.dart';
import 'dialogs/import_data_dialog.dart';
import 'dialogs/rest_timer_dialog.dart';
import 'utils/rest_timer_controller.dart';
import 'dart:async';
import 'utils/rest_notification_service.dart';
import 'utils/icon_picker.dart';
import 'utils/global_error_handler.dart';
import 'widgets/init_error_app.dart';
import 'constants.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    GlobalErrorHandler.showError(details.exception, stack: details.stack);
  };

  // A2: глобальный safety net. runZonedGuarded возвращает Future<void>?,
  // поэтому await — иначе ошибки зоны не дождутся завершения main.
  await runZonedGuarded<Future<void>>(
    () async {
      try {
        await initIconPicker();
      } catch (e, st) {
        debugPrint('initIconPicker failed: $e\n$st');
      }

      try {
        await initializeDateFormatting('ru', null);
      } catch (e, st) {
        debugPrint('initializeDateFormatting failed: $e\n$st');
      }

      final AppDataStore store;
      try {
        store = AppDataStore();
        await store.init();
      } catch (e, st) {
        debugPrint('store.init failed: $e\n$st');
        runApp(InitErrorApp(error: e, stack: st));
        return;
      }

      final notifications = RestNotificationService();
      final restTimer = RestTimerController(notifications: notifications);
      runApp(
        MyApp(
          store: store,
          restTimer: restTimer,
          notifications: notifications,
        ),
      );
    },
    (error, stack) => GlobalErrorHandler.showError(error, stack: stack),
  );
}

class MyApp extends StatefulWidget {
  final AppDataStore store;
  final RestTimerController restTimer;
  final RestNotificationService notifications;

  const MyApp({
    super.key,
    required this.store,
    required this.restTimer,
    required this.notifications,
  });

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        await widget.notifications.init();
      } catch (e, st) {
        debugPrint('notifications.init failed: $e\n$st');
      }
      try {
        final granted = await widget.notifications.requestPermission();
        // Только там, где scheduled-уведомление — реальный путь сигнала.
        // На Windows/web permission-модели нет: баннер «уведомления
        // отключены» был бы ложным и его нельзя было бы убрать.
        final supportsNotifications = !kIsWeb &&
            (defaultTargetPlatform == TargetPlatform.android ||
                defaultTargetPlatform == TargetPlatform.iOS);
        if (supportsNotifications) {
          widget.restTimer.setNotificationsAllowed(granted);
        }
      } catch (e, st) {
        debugPrint('notifications.requestPermission failed: $e\n$st');
      }
    });
  }

  ThemeMode _resolveThemeMode(AppDataStore store) {
    final mode = store.settings?.themeMode ?? 'system';
    switch (mode) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AppDataStore>.value(value: widget.store),
        ChangeNotifierProvider<RestTimerController>.value(value: widget.restTimer),
      ],
      child: Consumer<AppDataStore>(
        builder: (context, store, _) {
          return MaterialApp(
            title: 'Фитнес-трекер',
            debugShowCheckedModeBanner: false,
            scaffoldMessengerKey: GlobalErrorHandler.messengerKey,
            theme: buildLightTheme(fontSizes: store.treeFontSizes),
            darkTheme: buildDarkTheme(fontSizes: store.treeFontSizes),
            themeMode: _resolveThemeMode(store),
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            // Продукт одноязычный (`01-product.md § Scope`): явная
            // локаль важна — без неё на устройстве с английской локалью
            // framework-строки и date pickers были бы английскими при
            // русском UI. Fallback не нужен.
            locale: kAppLocale,
            supportedLocales: const [kAppLocale],
            home: const MainScreen(),
          );
        },
      ),
    );
  }
}

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> with WidgetsBindingObserver {
  late RestTimerController _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _timer = Provider.of<RestTimerController>(context, listen: false);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _timer.onAppResumed();
      // SnackBar показываем только если пользователь не на MainScreen
      // (плашка с «Отдых закончен» там не видна).
      if (_timer.justFinished) {
        final isCurrent = ModalRoute.of(context)?.isCurrent ?? true;
        if (!isCurrent) {
          MessageNotifier.showInfo('Отдых закончен', context);
          _timer.acknowledgeFinish();
        }
      }
    }
  }

  Future<void> _openTimerDialog() async {
    await openRestTimerDialog(context);
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<AppDataStore>(
      builder: (context, store, child) {
        return GradientScaffold(
          appBar: GlassAppBar(
            key: ValueKey(store.currentProfile?.iconPath ?? 'default'),
            title: 'DrBlackFit',
            baseColor: Colors.green,
            actions: [
              IconButton(
                icon: const Icon(Icons.timer_outlined),
                tooltip: 'Таймер отдыха',
                onPressed: _openTimerDialog,
              ),
              PopupMenuButton<String>(
                icon: const Icon(Icons.menu),
                onSelected: (value) async {
                  if (value == 'exercises') {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const ExerciseTable()),
                    );
                  } else if (value == 'profiles') {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const ProfileTable()),
                    );
                  } else if (value == 'backup') {
                    final error = await BackupManager.backup();
                    if (!context.mounted) return;
                    if (error == null) {
                      MessageNotifier.showInfo('Резервная копия создана успешно', context);
                    } else if (BackupManager.isBackupCancelled(error)) {
                      // Пользователь закрыл share-шит — не ошибка.
                      MessageNotifier.showInfo(
                        'Резервная копия не создана',
                        context,
                      );
                    } else {
                      // `backup()` возвращает уже готовую строку
                      // «Ошибка при создании резервной копии: …» —
                      // префикс добавлять не нужно.
                      MessageNotifier.showError(error, context);
                    }
                  } else if (value == 'restore') {
                    final store = Provider.of<AppDataStore>(context, listen: false);
                    await BackupManager.restore(store: store, context: context);
                  } else if (value == 'progress') {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const ProgressChartScreen()),
                    );
                  } else if (value == 'records') {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const PrDashboardScreen()),
                    );
                  } else if (value == 'measurements') {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const MeasurementTable()),
                    );
                  } else if (value == 'settings') {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const SettingsScreen()),
                    );
                  } else if (value == 'export_data') {
                    final store = Provider.of<AppDataStore>(context, listen: false);
                    await showExportDataDialog(
                      context: context,
                      store: store,
                    );
                  } else if (value == 'import_data') {
                    final store = Provider.of<AppDataStore>(context, listen: false);
                    await importDataFromFile(
                      context: context,
                      store: store,
                    );
                  } else if (value == 'training_days') {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const TrainingDayTable()),
                    );
                  } else if (value == 'help') {
                    showDialog(
                      context: context,
                      builder: (context) => AlertDialog(
                        title: const Text('Руководство пользователя'),
                        content: SingleChildScrollView(
                          child: Text(appHelpText),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('Закрыть'),
                          ),
                        ],
                      ),
                    );
                  } else if (value == 'about') {
                    showDialog(
                      context: context,
                      builder: (context) => AlertDialog(
                        title: const Text('О программе'),
                        content: const Text(
                            'Журнал тренировок без ИИ и всего модного, просто журнал.\n'
                            'Просто тренировок.\n'
                            'Версия $kAppVersion\n'
                            'Разработано drblack с Flutter и DeepSeek\n'
                            'Раздается бесплатно, поддержки не будет)) '
                            'Если появятся фичи - будут обновления.\n'
                            'Пользуйтесь и всех благ!'),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('OK'),
                          ),
                        ],
                      ),
                    );
                  }
                },
                itemBuilder: (context) => const [
                  PopupMenuItem<String>(
                    value: 'exercises',
                    child: Row(
                      children: [
                        Icon(Icons.fitness_center),
                        SizedBox(width: 12),
                        Text('Упражнения'),
                      ],
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'profiles',
                    child: Row(
                      children: [
                        Icon(Icons.people),
                        SizedBox(width: 12),
                        Text('Профили'),
                      ],
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'training_days',
                    child: Row(
                      children: [
                        Icon(Icons.calendar_today),
                        SizedBox(width: 12),
                        Text('Тренировочные дни'),
                      ],
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'progress',
                    child: Row(
                      children: [
                        Icon(Icons.bar_chart),
                        SizedBox(width: 12),
                        Text('Прогресс упражнений'),
                      ],
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'records',
                    child: Row(
                      children: [
                        Icon(Icons.emoji_events),
                        SizedBox(width: 12),
                        Text('Рекорды'),
                      ],
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'measurements',
                    child: Row(
                      children: [
                        Icon(Icons.straighten),
                        SizedBox(width: 12),
                        Text('Измерения'),
                      ],
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'settings',
                    child: Row(
                      children: [
                        Icon(Icons.settings),
                        SizedBox(width: 12),
                        Text('Настройки'),
                      ],
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'backup',
                    child: Row(
                      children: [
                        Icon(Icons.backup),
                        SizedBox(width: 12),
                        Text('Резервное копирование'),
                      ],
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'restore',
                    child: Row(
                      children: [
                        Icon(Icons.restore),
                        SizedBox(width: 12),
                        Text('Восстановление из копии'),
                      ],
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'export_data',
                    child: Row(
                      children: [
                        Icon(Icons.file_upload),
                        SizedBox(width: 12),
                        Text('Экспорт данных'),
                      ],
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'import_data',
                    child: Row(
                      children: [
                        Icon(Icons.file_download),
                        SizedBox(width: 12),
                        Text('Импорт данных'),
                      ],
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'help',
                    child: Row(
                      children: [
                        Icon(Icons.help),
                        SizedBox(width: 12),
                        Text('Справка'),
                      ],
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'about',
                    child: Row(
                      children: [
                        Icon(Icons.info),
                        SizedBox(width: 12),
                        Text('О программе'),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
          body: const WorkoutTable(),
        );
      },
    );
  }
}
