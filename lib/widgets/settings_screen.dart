import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../data/settings_entry.dart';
import '../data/settings_patch.dart';
import 'gradient_scaffold.dart';
import '../constants.dart';
import 'package:provider/provider.dart';
import '../repositories/app_data_store.dart';
import '../utils/message_notifier.dart';
import '../widgets/glass_app_bar.dart';
import '../widgets/glass_button.dart';
import '../utils/calorie_calculator.dart';
import '../utils/store_call.dart';
import 'profile_table.dart';
import '../utils/decimal_parse.dart';
import '../data/tree_font_sizes.dart';
import 'tree_font_preview.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

/// Экран настроек с автосохранением: без кнопки «Сохранить», с очередью
/// частичных патчей и flush при выходе.
class _SettingsScreenState extends State<SettingsScreen>
    with WidgetsBindingObserver {
  late AppDataStore _store;
  SettingsEntry? _settings;
  bool _isLoading = true;
  String _bmi = '';
  String _idealWeightInfo = '';

  /// Профиль, настройки которого сейчас показаны в форме.
  int? _lastProfileId;

  /// Разрешает `pop` после успешного flush pending-записи.
  ///
  /// `PopScope` обновляет `canPop` не раньше следующего кадра, поэтому
  /// фактический `Navigator.pop` делается post-frame.
  bool _popConfirmed = false;
  bool _popInProgress = false;
  bool _openingProfile = false;

  /// Идёт «Очистить»: хвост очереди не должен воскресить запись.
  bool _clearing = false;

  /// Открыт `ProfileTable`: новые правки формы не ставим в очередь.
  bool _suspended = false;

  /// Последняя запись не удалась; pending сохранён для повтора.
  bool _saveFailed = false;

  /// Защита от результата in-flight записи после clear/смены профиля.
  int _saveGeneration = 0;

  /// Пересоздаёт dropdown темы после отката при ошибке записи.
  int _themeFieldEpoch = 0;

  /// Поколение формы: инкремент пересоздаёт поля (`TextFormField.initialValue`
  /// применяется только при создании). Нужно после «Очистить».
  int _formEpoch = 0;

  SettingsPatch? _pendingPatch;
  int? _pendingProfileId;
  Timer? _debounce;
  Future<void>? _inFlight;

  final List<String> _genders = ['Мужской', 'Женский'];

  final FocusNode _ageFocus = FocusNode();
  final FocusNode _heightFocus = FocusNode();
  final FocusNode _weightFocus = FocusNode();
  final FocusNode _defaultSetsFocus = FocusNode();
  final FocusNode _defaultRepsFocus = FocusNode();

  List<FocusNode> get _focusNodes => [
    _ageFocus,
    _heightFocus,
    _weightFocus,
    _defaultSetsFocus,
    _defaultRepsFocus,
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _store = Provider.of<AppDataStore>(context, listen: false);
    _store.addListener(_onStoreChanged);
    for (final node in _focusNodes) {
      node.addListener(_onFieldFocusChanged);
    }
    _init();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _debounce = null;
    WidgetsBinding.instance.removeObserver(this);
    _store.removeListener(_onStoreChanged);
    for (final node in _focusNodes) {
      node.removeListener(_onFieldFocusChanged);
      node.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      unawaited(_flushAll(resetError: false));
    }
  }

  /// Перезагружает форму только при смене профиля.
  ///
  /// Собственный autosave тоже вызывает notify, но в том же профиле форму
  /// не перезагружаем: иначе курсор/ввод прыгали бы после каждой записи.
  void _onStoreChanged() {
    if (!mounted) return;
    if (_lastProfileId == _store.currentProfileId) return;
    final hadPending = _pendingPatch != null || _debounce != null;
    _lastProfileId = _store.currentProfileId;
    _debounce?.cancel();
    _debounce = null;
    _pendingPatch = null;
    _pendingProfileId = null;
    _saveFailed = false;
    // In-flight запись старого профиля не должна восстановить pending.
    _saveGeneration++;
    _loadSettings();
    if (hadPending) {
      MessageNotifier.showInfo(
        'Несохранённые изменения предыдущего профиля отменены',
        context,
      );
    }
  }

  Future<void> _init() async {
    _lastProfileId = _store.currentProfileId;
    _loadSettings();
    if (mounted) setState(() => _isLoading = false);
  }

  /// Потеря фокуса последним текстовым полем — немедленный flush.
  void _onFieldFocusChanged() {
    if (_focusNodes.any((node) => node.hasFocus)) return;
    _debounce?.cancel();
    _debounce = null;
    unawaited(_flush());
  }

  // ============ Autosave ============

  void _enqueue(SettingsPatch patch, {bool debounce = false}) {
    if (!_store.canMutate || _suspended || _clearing) return;
    _pendingPatch = _pendingPatch?.merge(patch) ?? patch;
    _pendingProfileId ??= _store.currentProfileId;
    _saveFailed = false;
    if (debounce) {
      _debounce?.cancel();
      _debounce = Timer(
        const Duration(milliseconds: kSettingsSaveDebounceMs),
        () {
          _debounce = null;
          // Не авто-повторять после сбоя: pending дождётся следующей
          // правки или back.
          if (_saveFailed) return;
          unawaited(_flush());
        },
      );
    } else {
      _debounce?.cancel();
      _debounce = null;
      unawaited(_flush());
    }
  }

  Future<void> _flush() async {
    while (true) {
      final inFlight = _inFlight;
      if (inFlight != null) {
        await inFlight;
        continue;
      }
      if (!mounted) return;
      if (_suspended || _clearing) return;
      if (!_store.canMutate) {
        _pendingPatch = null;
        _pendingProfileId = null;
        // Не показывать SnackBar из фонового lifecycle-flush.
        if (WidgetsBinding.instance.lifecycleState ==
            AppLifecycleState.resumed) {
          MessageNotifier.showInfo(
            'Настройки сейчас недоступны — изменения не сохранены',
            context,
          );
        }
        return;
      }
      // Debounced-патч ждёт своего таймера; immediate — уходит.
      if (_debounce != null) return;
      final patch = _pendingPatch;
      if (patch == null) return;
      final profileId = _pendingProfileId;
      if (profileId == null || profileId != _store.currentProfileId) {
        _pendingPatch = null;
        _pendingProfileId = null;
        return;
      }
      _pendingPatch = null;
      _saveFailed = false;
      final generation = _saveGeneration;
      final future = _runSave(patch, generation, profileId);
      _inFlight = future;
      try {
        await future;
      } finally {
        _inFlight = null;
      }
      if (_saveFailed) return;
    }
  }

  Future<void> _runSave(
    SettingsPatch patch,
    int generation,
    int profileId,
  ) async {
    final result = await safeStoreCall<void>(
      context: context,
      action: 'сохранить настройки',
      call: () => _store.patchSettings(patch),
    );
    // Профиль мог смениться, пока шла запись: результат относится к старому
    // профилю и не должен ни восстанавливать pending, ни откатывать тему.
    if (!mounted ||
        generation != _saveGeneration ||
        profileId != _store.currentProfileId) {
      return;
    }
    if (result is! Ok) {
      // Новые правки, пришедшие пока шла запись, нельзя терять.
      final newer = _pendingPatch;
      if (newer == null) {
        // Без автоматического повтора: повтор — следующей правкой или back.
        _debounce?.cancel();
        _debounce = null;
      }
      _saveFailed = true;
      var failed = patch;
      if (patch.themeMode != null) {
        // Тема отображается из store; откатываем локальное значение и
        // пересоздаём dropdown (FormFieldState не применяет initialValue).
        // Если более новая правка сама задаёт themeMode — не откатываем.
        final newerSetsTheme = newer?.themeMode != null;
        failed = failed.withoutThemeMode();
        if (!newerSetsTheme) {
          setState(() {
            _settings = _settings!.copyWith(
              themeMode: _store.settings?.themeMode ?? 'system',
            );
            _themeFieldEpoch++;
          });
        }
      }
      final merged = failed.merge(newer ?? const SettingsPatch());
      if (merged.isEmpty) {
        _pendingPatch = null;
        _pendingProfileId = null;
      } else {
        _pendingPatch = merged;
        _pendingProfileId = _store.currentProfileId;
        // Таймер более новой debounced-правки уже идёт; immediate-правка
        // повторится по следующему действию/back.
      }
    }
  }

  /// Ждёт и in-flight, и накопленный pending.
  /// [resetError] — одна повторная попытка после прошлой ошибки.
  Future<bool> _flushAll({bool resetError = true}) async {
    _debounce?.cancel();
    _debounce = null;
    if (_suspended || _clearing) return false;
    if (resetError) _saveFailed = false;
    while (!_saveFailed && (_inFlight != null || _pendingPatch != null)) {
      final inFlight = _inFlight;
      if (inFlight != null) {
        await inFlight;
        continue;
      }
      await _flush();
    }
    if (!mounted) return false;
    // `_saveFailed` без pending/in-flight — сохранять больше нечего.
    return _inFlight == null && _pendingPatch == null;
  }

  void _applyLocal(SettingsPatch patch) {
    final updated = patch.applyTo(_settings!);
    setState(() {
      _settings = updated.copyWith(
        treeFontSizes: updated.treeFontSizes.normalized(),
      );
    });
  }

  void _applyNow(SettingsPatch patch) {
    if (!_store.canMutate || _suspended || _clearing) return;
    _applyLocal(patch);
    _enqueue(patch);
  }

  void _applyDebounced(SettingsPatch patch) {
    if (!_store.canMutate || _suspended || _clearing) return;
    _applyLocal(patch);
    _enqueue(patch, debounce: true);
  }

  Future<void> _openProfileTable() async {
    if (_openingProfile || _clearing) return;
    _openingProfile = true;
    try {
      final ok = await _flushAll(resetError: false);
      if (!mounted) return;
      if (!ok) {
        MessageNotifier.showError(
          'Не удалось сохранить настройки. Профиль не открыт',
          context,
        );
        return;
      }
      _suspended = true;
      try {
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const ProfileTable()),
        );
      } finally {
        _suspended = false;
      }
      if (mounted) _loadSettings();
    } finally {
      _openingProfile = false;
    }
  }

  Future<void> _handleBack() async {
    if (_popInProgress || _clearing) return;
    _popInProgress = true;
    try {
      final ok = await _flushAll(resetError: true);
      if (!mounted) return;
      if (!ok) {
        _showExitWithoutSaveBanner();
        return;
      }
      _popConfirmed = true;
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop();
      });
    } finally {
      _popInProgress = false;
    }
  }

  void _showExitWithoutSaveBanner() {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: const Text(
          'Не удалось сохранить настройки. Выйти без сохранения?',
        ),
        action: SnackBarAction(
          label: 'Выйти',
          onPressed: () {
            // SnackBar живёт на app-level messenger и переживает pop:
            // после dispose State не трогаем.
            if (!mounted) return;
            _pendingPatch = null;
            _saveFailed = false;
            _popConfirmed = true;
            setState(() {});
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) Navigator.of(context).pop();
            });
          },
        ),
      ),
    );
  }

  void _loadSettings() {
    final s = _store.settings;
    // Копия, а не ссылка на кэш store: UI меняет только свою копию, а
    // запись уходит частичным `SettingsPatch`.
    _settings = s == null ? SettingsEntry(id: 0) : s.copyWith();
    // `Slider` проверяет `min <= value <= max` ассертом и падает на
    // значении вне диапазона. `patchSettings` размеры не клампит, поэтому
    // нормализуем здесь (и повторно в `AppDataStore.treeFontSizes`).
    _settings = _settings!.copyWith(
      treeFontSizes: _settings!.treeFontSizes.normalized(),
    );
    _updateBMI();
    if (mounted) setState(() {});
  }

  void _updateBMI() {
    if (!mounted) return;
    final weight = _settings?.weight;
    final height = _settings?.height;
    if (weight != null && height != null && height > 0) {
      final bmiValue = CalorieCalculator.calculateBMI(weight, height);
      final bmiFormatted = bmiValue.toStringAsFixed(1);
      final assessment = _getBMIAssessment(bmiValue);
      _bmi = 'ИМТ: $bmiFormatted ($assessment)';

      // Расчёт идеального веса (ИМТ = 22.5 / 21.5)
      final heightM = height / 100;
      final targetBMI = _settings?.gender == 'male' ? 22.5 : 21.5;
      final idealWeight = targetBMI * heightM * heightM;
      final diff = weight - idealWeight;
      if (diff.abs() < 0.5) {
        _idealWeightInfo = 'Вес в норме';
      } else if (diff > 0) {
        _idealWeightInfo =
            'Рекомендуется сбросить ${diff.toStringAsFixed(1)} кг';
      } else {
        _idealWeightInfo =
            'Рекомендуется набрать ${(-diff).toStringAsFixed(1)} кг';
      }
    } else {
      _bmi = 'ИМТ: недостаточно данных (укажите рост и вес)';
      _idealWeightInfo = '';
    }
    setState(() {});
  }

  String _getBMIAssessment(double bmi) {
    if (bmi < 18.5) return 'дефицит массы тела';
    if (bmi < 25) return 'норма';
    if (bmi < 30) return 'избыточная масса тела (предожирение)';
    if (bmi < 35) return 'ожирение I степени';
    if (bmi < 40) return 'ожирение II степени';
    return 'ожирение III степени';
  }

  Future<void> _clearSettings() async {
    if (_clearing) return;
    _debounce?.cancel();
    _debounce = null;
    _pendingPatch = null;
    _pendingProfileId = null;
    _saveFailed = false;
    // Всё, что вернётся из in-flight, уже не должно восстановить pending.
    _saveGeneration++;
    setState(() => _clearing = true);
    try {
      final inFlight = _inFlight;
      if (inFlight != null) await inFlight;
      if (!mounted) return;
      final result = await safeStoreCall<void>(
        context: context,
        action: 'очистить настройки',
        call: () => _store.clearSettings(),
      );
      if (result is Ok && mounted) {
        _formEpoch++;
        _loadSettings();
        MessageNotifier.showInfo('Настройки очищены', context);
      }
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  /// Сброс размеров шрифтов на дефолты — сразу в store.
  void _resetFontSizes() {
    _applyNow(SettingsPatch(treeFontSizes: TreeFontSizes.standard));
  }

  /// Локальное превью размера; запись — по `onChangeEnd`.
  void _setFontSize(TreeFontSizes sizes) {
    _applyLocal(SettingsPatch(treeFontSizes: sizes));
  }

  void _commitFontSize() {
    _enqueue(SettingsPatch(treeFontSizes: _settings!.treeFontSizes));
  }

  /// Строка ползунка одной роли размера шрифта.
  ///
  /// `Slider` забирает остаток ширины (`Expanded`), число — non-flex
  /// справа. `ConstrainedBox(minWidth: 32)` вместо жёсткого
  /// `SizedBox(width: 32)`: при `textScaler 2.0` двузначное число не
  /// обрезается, а колонка сохраняет выравнивание.
  ///
  /// `Semantics(label:)` даёт скринридеру роль; значение `Slider`
  /// объявляет сам, поэтому `MergeSemantics` не используем — он склеил
  /// бы подпись с числом и скрыл бы `Slider` как отдельный adjustable.
  Widget _fontSlider({
    required String sliderKey,
    required String label,
    required int value,
    required ValueChanged<int> onChanged,
    required ValueChanged<int> onChangeEnd,
    required bool disabled,
  }) {
    final labelStyle = TextStyle(
      fontSize: 13,
      color: Theme.of(context).colorScheme.onSurface,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: labelStyle),
          // `Semantics` оборачивает только `Slider` + число: подпись-`Text`
          // выше остаётся отдельным узлом и не дублируется в объявлении.
          Semantics(
            label: label,
            child: Row(
              children: [
                Expanded(
                  child: Slider(
                    key: Key(sliderKey),
                    min: TreeFontSizes.minSize.toDouble(),
                    max: TreeFontSizes.maxSize.toDouble(),
                    divisions: TreeFontSizes.maxSize - TreeFontSizes.minSize,
                    value: value.toDouble(),
                    label: '$value',
                    onChanged: disabled ? null : (v) => onChanged(v.round()),
                    onChangeEnd: disabled
                        ? null
                        : (v) => onChangeEnd(v.round()),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 32),
                    child: Text(
                      '$value',
                      key: Key('${sliderKey}Value'),
                      textAlign: TextAlign.end,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Секция «Размер шрифта в списках»: заголовок, подсказка, превью,
  /// пять ползунков-ролей и «Сбросить размеры».
  Widget _buildFontSizeSection() {
    final sizes = _settings!.treeFontSizes;
    final disabled = !_store.canMutate;
    final hintStyle = TextStyle(
      fontSize: 11,
      color: Theme.of(context).colorScheme.onSurface.withAlpha(160),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        const Divider(),
        const SizedBox(height: 8),
        const Align(
          alignment: Alignment.centerLeft,
          child: Text(
            'Размер шрифта в списках',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
        ),
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            'Настройте читаемость журнала, измерений, упражнений и дней. '
            'Год — заголовок верхнего уровня (в справочниках это категория); '
            'месяц — второй уровень (в днях это название дня); день — третий '
            'уровень; «Название» — заголовок карточки или строки; «Данные» — '
            'подходы, вес, 1ПМ, тоннаж, комментарий. Превью ниже показывает '
            'эти роли на примере журнала; остальные списки используют те же '
            'размеры ролей.',
            style: hintStyle,
          ),
        ),
        const SizedBox(height: 8),
        TreeFontPreview(sizes: sizes),
        const SizedBox(height: 8),
        _fontSlider(
          sliderKey: 'fontSizeYearSlider',
          label: 'Год / категория',
          value: sizes.year,
          disabled: disabled,
          onChanged: (v) => _setFontSize(sizes.copyWith(year: v)),
          onChangeEnd: (_) => _commitFontSize(),
        ),
        _fontSlider(
          sliderKey: 'fontSizeMonthSlider',
          label: 'Месяц / день-плитка',
          value: sizes.month,
          disabled: disabled,
          onChanged: (v) => _setFontSize(sizes.copyWith(month: v)),
          onChangeEnd: (_) => _commitFontSize(),
        ),
        _fontSlider(
          sliderKey: 'fontSizeDaySlider',
          label: 'День',
          value: sizes.day,
          disabled: disabled,
          onChanged: (v) => _setFontSize(sizes.copyWith(day: v)),
          onChangeEnd: (_) => _commitFontSize(),
        ),
        _fontSlider(
          sliderKey: 'fontSizeEntryTitleSlider',
          label: 'Название упражнения / категории',
          value: sizes.entryTitle,
          disabled: disabled,
          onChanged: (v) => _setFontSize(sizes.copyWith(entryTitle: v)),
          onChangeEnd: (_) => _commitFontSize(),
        ),
        _fontSlider(
          sliderKey: 'fontSizeEntryDetailsSlider',
          label: 'Данные упражнения / измерения',
          value: sizes.entryDetails,
          disabled: disabled,
          onChanged: (v) => _setFontSize(sizes.copyWith(entryDetails: v)),
          onChangeEnd: (_) => _commitFontSize(),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const Key('fontSizeResetButton'),
            onPressed: disabled ? null : _resetFontSizes,
            icon: const Icon(Icons.restart_alt, size: 18),
            label: const Text('Сбросить размеры'),
          ),
        ),
      ],
    );
  }

  /// Секция «Выполнение упражнений»: отметка подходов и автостарт
  /// таймера отдыха.
  ///
  /// Вторая настройка (`autoStartRestTimer`) действует только вместе с
  /// первой: без «по подходам» двойной тап — обычный toggle, и запускать
  /// таймер нечему. Поэтому без первой она `disabled`, но **сохранённое**
  /// значение не сбрасывается — при повторном включении оно снова активно.
  ///
  /// Переключатели пишут в store сразу, как и остальные дискретные поля.
  Widget _buildExecutionSection() {
    final disabled = !_store.canMutate;
    final hintStyle = TextStyle(
      fontSize: 11,
      color: Theme.of(context).colorScheme.onSurface.withAlpha(160),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        const Divider(),
        const SizedBox(height: 8),
        const Align(
          alignment: Alignment.centerLeft,
          child: Text(
            'Выполнение упражнений',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
        ),
        SwitchListTile(
          key: const Key('setsProgressSwitch'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Выполнять упражнение по подходам'),
          subtitle: const Text(
            'Двойной тап отмечает подходы: ◐ Выполнено 1 из 3 → ✅ '
            'на последнем.',
          ),
          value: _settings!.trackSetsProgress,
          onChanged: disabled
              ? null
              : (value) => _applyNow(SettingsPatch(trackSetsProgress: value)),
        ),
        SwitchListTile(
          key: const Key('autoRestTimerSwitch'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Запускать таймер между подходами'),
          subtitle: const Text(
            'Работает вместе с отметкой подходов: после каждого '
            'промежуточного подхода стартует таймер отдыха на последнее '
            'сохранённое значение.',
          ),
          value: _settings!.autoStartRestTimer,
          onChanged: (disabled || !_settings!.trackSetsProgress)
              ? null
              : (value) => _applyNow(SettingsPatch(autoStartRestTimer: value)),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: Text(
            'Завершение упражнения останавливает активный таймер отдыха.',
            style: hintStyle,
          ),
        ),
      ],
    );
  }

  void _flushTextNow() {
    _debounce?.cancel();
    _debounce = null;
    unawaited(_flush());
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    final disabled = !_store.canMutate;

    final content = GradientScaffold(
      appBar: GlassAppBar(
        title: 'Настройки',
        baseColor: Colors.blueAccent,
        elevation: 0,
        onProfileTap: _openProfileTable,
      ),
      body: SingleChildScrollView(
        key: ValueKey('settings_${_store.currentProfileId}_$_formEpoch'),
        padding: const EdgeInsets.all(16.0),
        child: Column(
          children: [
            KeyedSubtree(
              key: ValueKey('themeEpoch$_themeFieldEpoch'),
              child: DropdownButtonFormField<String>(
                key: const Key('themeSelector'),
                decoration: const InputDecoration(
                  labelText: 'Тема оформления',
                  border: OutlineInputBorder(),
                ),
                initialValue: _settings!.themeMode,
                items: const [
                  DropdownMenuItem(value: 'system', child: Text('Системная')),
                  DropdownMenuItem(value: 'light', child: Text('Светлая')),
                  DropdownMenuItem(value: 'dark', child: Text('Тёмная')),
                ],
                onChanged: disabled
                    ? null
                    : (value) {
                        if (value == null) return;
                        _applyNow(SettingsPatch(themeMode: value));
                      },
              ),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              key: const Key('genderSelector'),
              decoration: const InputDecoration(
                labelText: 'Пол',
                border: OutlineInputBorder(),
              ),
              initialValue: _settings!.gender,
              items: _genders
                  .map(
                    (g) => DropdownMenuItem(
                      value: g == 'Мужской' ? 'male' : 'female',
                      child: Text(g),
                    ),
                  )
                  .toList(),
              onChanged: disabled
                  ? null
                  : (value) {
                      if (value == null) {
                        _applyNow(const SettingsPatch(clearGender: true));
                      } else {
                        _applyNow(SettingsPatch(gender: value));
                      }
                      // Целевой ИМТ зависит от пола — пересчитываем сразу.
                      _updateBMI();
                    },
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: const Key('ageField'),
              focusNode: _ageFocus,
              enabled: !disabled,
              decoration: const InputDecoration(
                labelText: 'Возраст (лет)',
                border: OutlineInputBorder(),
              ),
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              textInputAction: TextInputAction.done,
              initialValue: _settings!.age?.toString() ?? '',
              onChanged: (value) {
                if (value.trim().isEmpty) {
                  _applyDebounced(const SettingsPatch(clearAge: true));
                } else {
                  final parsed = int.tryParse(value.trim());
                  if (parsed != null && parsed > 0) {
                    _applyDebounced(SettingsPatch(age: parsed));
                  }
                }
              },
              onFieldSubmitted: (_) => _flushTextNow(),
            ),
            const SizedBox(height: 8),
            TextFormField(
              key: const Key('heightField'),
              focusNode: _heightFocus,
              enabled: !disabled,
              decoration: const InputDecoration(
                labelText: 'Рост (см)',
                border: OutlineInputBorder(),
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
              ],
              textInputAction: TextInputAction.done,
              initialValue: _settings!.height?.toString() ?? '',
              onChanged: (value) {
                if (value.trim().isEmpty) {
                  _applyDebounced(const SettingsPatch(clearHeight: true));
                } else {
                  final parsed = tryParseDecimal(value);
                  if (parsed != null && parsed > 0) {
                    _applyDebounced(SettingsPatch(height: parsed));
                  }
                }
                _updateBMI();
              },
              onFieldSubmitted: (_) => _flushTextNow(),
            ),
            const SizedBox(height: 8),
            TextFormField(
              key: const Key('weightField'),
              focusNode: _weightFocus,
              enabled: !disabled,
              decoration: const InputDecoration(
                labelText: 'Вес (кг)',
                border: OutlineInputBorder(),
              ),
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
              ],
              textInputAction: TextInputAction.done,
              initialValue: _settings!.weight?.toString() ?? '',
              onChanged: (value) {
                if (value.trim().isEmpty) {
                  _applyDebounced(const SettingsPatch(clearWeight: true));
                } else {
                  final parsed = tryParseDecimal(value);
                  if (parsed != null && parsed > 0) {
                    _applyDebounced(SettingsPatch(weight: parsed));
                  }
                }
                _updateBMI();
              },
              onFieldSubmitted: (_) => _flushTextNow(),
            ),
            const SizedBox(height: 16),
            const Divider(),
            const SizedBox(height: 8),
            const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Значения по умолчанию для упражнений',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    key: const Key('defaultSetsField'),
                    focusNode: _defaultSetsFocus,
                    enabled: !disabled,
                    decoration: const InputDecoration(
                      labelText: 'Подходы',
                      border: OutlineInputBorder(),
                    ),
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    textInputAction: TextInputAction.done,
                    initialValue: _settings!.defaultSets.toString(),
                    onChanged: (value) {
                      final parsed = int.tryParse(value);
                      if (parsed != null && parsed > 0) {
                        _applyDebounced(SettingsPatch(defaultSets: parsed));
                      }
                    },
                    onFieldSubmitted: (_) => _flushTextNow(),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    key: const Key('defaultRepsField'),
                    focusNode: _defaultRepsFocus,
                    enabled: !disabled,
                    decoration: const InputDecoration(
                      labelText: 'Повторения',
                      border: OutlineInputBorder(),
                    ),
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    textInputAction: TextInputAction.done,
                    initialValue: _settings!.defaultReps.toString(),
                    onChanged: (value) {
                      final parsed = int.tryParse(value);
                      if (parsed != null && parsed > 0) {
                        _applyDebounced(SettingsPatch(defaultReps: parsed));
                      }
                    },
                    onFieldSubmitted: (_) => _flushTextNow(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Подставляются автоматически при добавлении упражнения '
                'в тренировку или тренировочный день.',
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.onSurface.withAlpha(160),
                ),
              ),
            ),
            _buildExecutionSection(),
            _buildFontSizeSection(),
            const SizedBox(height: 24),
            Align(
              alignment: Alignment.center,
              child: GlassButton(
                key: const Key('settingsClearButton'),
                onPressed: (!disabled && !_clearing) ? _clearSettings : null,
                icon: Icons.delete,
                label: 'Очистить',
                color: deleteButton,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Изменения сохраняются автоматически',
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.onSurface.withAlpha(160),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              _bmi,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
            ),
            const SizedBox(height: 8),
            Text(
              _idealWeightInfo,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w400,
                color: Theme.of(context).colorScheme.onSurface.withAlpha(160),
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );

    return PopScope<Object?>(
      canPop:
          _popConfirmed ||
          (!_saveFailed &&
              _pendingPatch == null &&
              _inFlight == null &&
              _debounce == null),
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        unawaited(_handleBack());
      },
      child: content,
    );
  }
}
