import 'package:material_ui/material_ui.dart';

import '../data/repository_exceptions.dart';
import '../utils/store_call.dart';

/// Fallback-приложение, если инициализация `AppDataStore` провалилась.
///
/// Показывает человекочитаемое сообщение и технические детали.
/// Никаких `as`-кастов: `_humanize` использует `is`-проверки, чтобы
/// не уронить сам обработчик ошибки.
class InitErrorApp extends StatelessWidget {
  final Object error;
  final StackTrace? stack;

  const InitErrorApp({super.key, required this.error, this.stack});

  String _humanize() {
    final e = error;
    if (e is RepositoryException) return describeRepositoryException(e);
    if (e is StateError) return describeStateError(e);
    return e.toString();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        appBar: AppBar(title: const Text('Ошибка запуска')),
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Приложение не смогло запуститься.',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 16),
              Text(_humanize()),
              const SizedBox(height: 16),
              const Text(
                'Технические детали:',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              SingleChildScrollView(child: Text('$error\n\n$stack')),
            ],
          ),
        ),
      ),
    );
  }
}
