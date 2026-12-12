import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../utils/decimal_parse.dart';

/// Поле ввода числа с кнопками "−" и "+" справа.
/// Поддерживает целые и дробные значения, ограничения по min/max.
///
/// [helperText] и [errorText] рендерятся отдельным [Text] под строкой,
/// чтобы не ломать вертикальное выравнивание кнопок. При наличии
/// [errorText] он показывается вместо [helperText] (приоритет выше),
/// стиль — `colorScheme.error`.
///
/// [errorText] управляется родителем: выставляется в момент нажатия
/// «Сохранить», сбрасывается в `onChanged` при любом изменении поля
/// или клике по кнопке «+»/«−» (клик тоже вызывает [onChanged]).
class NumberFieldWithButtons extends StatefulWidget {
  final TextEditingController controller;
  final String label;
  final String? helperText;
  final String? errorText;
  final bool isDecimal;
  final double step;
  final double? min;
  final double? max;
  final ValueChanged<String>? onChanged;
  final bool enabled;

  const NumberFieldWithButtons({
    super.key,
    required this.controller,
    required this.label,
    this.helperText,
    this.errorText,
    this.isDecimal = false,
    this.step = 1,
    this.min,
    this.max,
    this.onChanged,
    this.enabled = true,
  });

  @override
  State<NumberFieldWithButtons> createState() =>
      _NumberFieldWithButtonsState();
}

class _NumberFieldWithButtonsState extends State<NumberFieldWithButtons> {
  double _currentValue() =>
    tryParseDecimal(widget.controller.text) ?? 0;

  String _format(double v) {
    if (v == v.truncateToDouble()) return v.toInt().toString();
    return v.toStringAsFixed(1);
  }

  void _apply(double value) {
    double v = value;
    if (widget.min != null && v < widget.min!) v = widget.min!;
    if (widget.max != null && v > widget.max!) v = widget.max!;

    final formatted = _format(v);
    final selection = widget.controller.selection;
    // Позицию курсора сохраняем: при правке середины («50|.5») кнопки
    // «+»/«−» не должны перебрасывать его в конец. Клампим по длине
    // новой строки; невалидная selection (поле не в фокусе) — в конец,
    // как было раньше. Значение присваиваем одним TextEditingValue,
    // чтобы не проходить через промежуточный collapsed(-1).
    final offset = selection.isValid
        ? selection.baseOffset.clamp(0, formatted.length).toInt()
        : formatted.length;
    widget.controller.value = TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: offset),
    );
    widget.onChanged?.call(formatted);
    setState(() {});
  }

  void _increment() {
    _apply(_currentValue() + widget.step);
  }

  void _decrement() {
    _apply(_currentValue() - widget.step);
  }

  Widget _stepButton(IconData icon, VoidCallback? onPressed, String tooltip) {
    return SizedBox(
      width: 44,
      height: 48,
      child: IconButton(
        padding: EdgeInsets.zero,
        icon: Icon(icon, size: 20),
        onPressed: onPressed,
        tooltip: tooltip,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasError =
        widget.errorText != null && widget.errorText!.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextField(
                controller: widget.controller,
                enabled: widget.enabled,
                decoration: InputDecoration(
                  labelText: widget.label,
                  border: const OutlineInputBorder(),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 12,
                  ),
                ),
                keyboardType: widget.isDecimal
                    ? const TextInputType.numberWithOptions(decimal: true)
                    : TextInputType.number,
                inputFormatters: widget.isDecimal
                    ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))]
                    : [FilteringTextInputFormatter.digitsOnly],
                onChanged: widget.onChanged,
              ),
            ),
            const SizedBox(width: 4),
            _stepButton(
              Icons.remove,
              widget.enabled ? _decrement : null,
              'Уменьшить',
            ),
            const SizedBox(width: 4),
            _stepButton(
              Icons.add,
              widget.enabled ? _increment : null,
              'Увеличить',
            ),
          ],
        ),
        if (hasError)
          Padding(
            padding: const EdgeInsets.only(left: 12, top: 4, right: 4),
            child: Text(
              widget.errorText!,
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
          )
        else if (widget.helperText != null)
          Padding(
            padding: const EdgeInsets.only(left: 12, top: 4, right: 4),
            child: Text(
              widget.helperText!,
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).hintColor,
              ),
            ),
          ),
      ],
    );
  }
}