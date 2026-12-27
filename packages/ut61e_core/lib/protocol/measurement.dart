/// Модель измерения — перенос Measurement из ut61e_driver.py 1:1.
/// Отличие порта: перегрузка хранится как double.nan (промт §5.5),
/// а не decimal.Overflow; логика опирается на флаг isOverload.
library;

import 'dart:typed_data';

import '../core/tuning.dart';
import 'ut61e_protocol.dart';

class Measurement {
  Measurement._({
    required this.raw,
    required this.mode,
    required this.rangeChar,
    required this.display,
    required this.isOverload,
    required this.ncvLevel,
    required this.displayUnit,
    required this.baseUnit,
    required this.displayValue,
    required this.baseValue,
    required this.progress,
    required this.isMax,
    required this.isMin,
    required this.isHold,
    required this.isRel,
    required this.isAutoRange,
    required this.hasBatteryWarning,
    required this.hasHvWarning,
    required this.rawDcBit,
    required this.isPeakMax,
    required this.isPeakMin,
    required this.barPolarity,
    required this.receivedAt,
    required this.seq,
  });

  /// Разбор payload (packet[3:-2], обычно 14 байт).
  /// Бросает FormatException при коротком пакете или неизвестном режиме —
  /// как ValueError/IndexError в оригинале.
  factory Measurement.parse(
    Uint8List b, {
    required DateTime receivedAt,
    required int seq,
  }) {
    if (b.length < measurementMinPayload) {
      throw FormatException('Invalid packet length: ${b.length}');
    }
    if (b[0] >= ut61eModes.length) {
      throw FormatException('Unknown mode index: ${b[0]}');
    }
    final mode = ut61eModes[b[0]];
    final rangeChar = String.fromCharCode(b[1]);
    final display = String.fromCharCodes(b.sublist(2, 9)).replaceAll(' ', '');
    var overload = ut61eOverloadStrings.contains(display);
    int? ncvLevel;
    double displayValue;
    if (overload) {
      displayValue = double.nan;
    } else if (ut61eNcvLevels.containsKey(display)) {
      ncvLevel = ut61eNcvLevels[display];
      displayValue = ncvLevel!.toDouble();
    } else {
      final v = double.tryParse(display);
      if (v == null) {
        // Как в оригинале: неразбираемая строка -> перегрузка.
        overload = true;
        displayValue = double.nan;
      } else {
        displayValue = v;
      }
    }

    final displayUnit = ut61eUnits[mode]?[rangeChar] ?? '?';
    var baseUnit = displayUnit;
    var baseValue = displayValue;
    // Масштабирование приставки: умножение на степень десяти (промт §5.5,
    // грабля §12.7: не «поворот» цифр).
    if (!overload && displayUnit.isNotEmpty) {
      final exp = ut61eExponents[displayUnit[0]];
      if (exp != null) {
        baseValue = displayValue * _pow10(exp);
        baseUnit = displayUnit.substring(1);
      }
    }

    return Measurement._(
      raw: b,
      mode: mode,
      rangeChar: rangeChar,
      display: display,
      isOverload: overload,
      ncvLevel: ncvLevel,
      displayUnit: displayUnit,
      baseUnit: baseUnit,
      displayValue: displayValue,
      baseValue: baseValue,
      progress: b[9] * 10 + b[10],
      isMax: (b[11] & 8) != 0,
      isMin: (b[11] & 4) != 0,
      isHold: (b[11] & 2) != 0,
      isRel: (b[11] & 1) != 0,
      // Внимание: !Auto ИНВЕРТИРОВАН (промт §5.3).
      isAutoRange: (b[12] & 4) == 0,
      hasBatteryWarning: (b[12] & 2) != 0,
      hasHvWarning: (b[12] & 1) != 0,
      rawDcBit: (b[13] & 8) != 0,
      isPeakMax: (b[13] & 4) != 0,
      isPeakMin: (b[13] & 2) != 0,
      barPolarity: (b[13] & 1) != 0,
      receivedAt: receivedAt,
      seq: seq,
    );
  }

  final Uint8List raw;
  final String mode;
  final String rangeChar;
  final String display;
  final bool isOverload;
  final int? ncvLevel;
  final String displayUnit;
  final String baseUnit;
  final double displayValue;
  final double baseValue;
  final int progress;
  final bool isMax, isMin, isHold, isRel;
  final bool isAutoRange, hasBatteryWarning, hasHvWarning;

  /// Сырой бит b[13]&8 — только для диагностики (не дискриминатор AC/DC).
  final bool rawDcBit;
  final bool isPeakMax, isPeakMin, barPolarity;
  final DateTime receivedAt;

  /// Монотонный счётчик из изолята — для дедупликации (промт §5.7).
  final int seq;

  String? get acDc => ut61eAcDc(mode);

  static double _pow10(int exp) {
    var r = 1.0;
    for (var i = 0; i < exp.abs(); i++) {
      r *= 10;
    }
    return exp >= 0 ? r : 1 / r;
  }

  /// Полный дамп одной строкой (промт §5.7).
  @override
  String toString() =>
      'mode=$mode range=$rangeChar display=$display unit=$displayUnit '
      'value=${isOverload ? 'OL' : baseValue} overload=$isOverload '
      'auto=$isAutoRange ac_dc=$acDc hold=$isHold rel=$isRel '
      'min=$isMin max=$isMax peak_max=$isPeakMax peak_min=$isPeakMin '
      'bat=$hasBatteryWarning hv=$hasHvWarning progress=$progress';
}
