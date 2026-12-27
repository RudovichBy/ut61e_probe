import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:ut61e_core/ut61e_core.dart';

import 'helpers.dart';

Measurement parse(List<int> payload) => Measurement.parse(
      Uint8List.fromList(payload),
      receivedAt: DateTime(2026, 12, 27),
      seq: 1,
    );

void main() {
  group('Measurement: эталонные пакеты из промта §13.1', () {
    test('ACV', () {
      final m = parse([
        0x00, 0x30, 0x20, 0x30, 0x2e, 0x31, 0x31, 0x33,
        0x34, 0x00, 0x02, 0x30, 0x30, 0x38,
      ]);
      expect(m.mode, 'ACV');
      expect(m.rangeChar, '0');
      expect(m.display, '0.1134');
      expect(m.displayUnit, 'V');
      expect(m.isAutoRange, isTrue);
      expect(m.acDc, 'AC');
      expect(m.progress, 2);
      expect(m.displayValue, closeTo(0.1134, 1e-12));
    });

    test('ACmV (MANUAL по инверсии !Auto)', () {
      final m = parse([
        0x01, 0x30, 0x20, 0x20, 0x39, 0x32, 0x2e, 0x30,
        0x35, 0x01, 0x08, 0x30, 0x34, 0x38,
      ]);
      expect(m.mode, 'ACmV');
      expect(m.display, '92.05');
      expect(m.displayUnit, 'mV');
      expect(m.baseUnit, 'V');
      expect(m.baseValue, closeTo(0.09205, 1e-12));
      expect(m.isAutoRange, isFalse);
      expect(m.acDc, 'AC');
      expect(m.progress, 18);
    });

    test('DCV', () {
      final m = parse([
        0x02, 0x30, 0x20, 0x30, 0x2e, 0x30, 0x30, 0x30,
        0x31, 0x00, 0x02, 0x30, 0x30, 0x31,
      ]);
      expect(m.mode, 'DCV');
      expect(m.display, '0.0001');
      expect(m.displayUnit, 'V');
      expect(m.isAutoRange, isTrue);
      expect(m.acDc, 'DC');
      expect(m.barPolarity, isTrue);
    });

    test('DCmV (бит DC=1, но род тока DC по имени режима — грабля §12.2)', () {
      final m = parse([
        0x03, 0x30, 0x20, 0x20, 0x36, 0x34, 0x2e, 0x34,
        0x30, 0x00, 0x03, 0x30, 0x34, 0x38,
      ]);
      expect(m.mode, 'DCmV');
      expect(m.display, '64.40');
      expect(m.displayUnit, 'mV');
      expect(m.rawDcBit, isTrue); // сырой бит врёт — диагностика
      expect(m.acDc, 'DC'); // истина — по имени режима
      expect(m.isAutoRange, isFalse);
      expect(m.progress, 3);
    });
  });

  group('Measurement: масштабирование и перегрузка', () {
    test('10.017 MΩ -> displayValue 10.017, baseValue 10017000, baseUnit Ω', () {
      final m = parse(payload(
        mode: 6,
        range: '4',
        display7: ' 10.017',
      ));
      expect(m.mode, 'OHM');
      expect(m.displayUnit, 'MΩ');
      expect(m.displayValue, closeTo(10.017, 1e-12));
      expect(m.baseValue, closeTo(10017000, 0.001));
      expect(m.baseUnit, 'Ω');
    });

    test('overload -> baseValue NaN, без исключения', () {
      final m = parse(payload(mode: 6, range: '4', display7: ' OL.   '));
      expect(m.isOverload, isTrue);
      expect(m.baseValue.isNaN, isTrue);
      expect(m.display, 'OL.');
    });

    test('все варианты OL распознаются', () {
      for (final s in ['.OL', 'O.L', 'OL.', 'OL', '-.OL', '-O.L', '-OL.', '-OL']) {
        final m = parse(payload(
          mode: 6,
          range: '0',
          display7: s.padRight(7),
        ));
        expect(m.isOverload, isTrue, reason: s);
      }
    });

    test('NCV: уровни 0..5, не число', () {
      final m = parse(payload(mode: 20, range: '0', display7: '-----  '));
      expect(m.ncvLevel, 5);
      expect(m.isOverload, isFalse);
    });

    test('неизвестный диапазон -> единица "?"', () {
      final m = parse(payload(mode: 2, range: '7', display7: ' 0.0001'));
      expect(m.displayUnit, '?');
    });

    test('короткий payload -> FormatException', () {
      expect(() => parse([0, 1, 2]), throwsFormatException);
    });

    test('неизвестный индекс режима -> FormatException', () {
      expect(
        () => parse(payload(mode: 99, range: '0', display7: ' 0.0001')),
        throwsFormatException,
      );
    });
  });

  group('Measurement: битовые маски (промт §5.3)', () {
    test('hold/rel/min/max из байта 11', () {
      final m = parse(payload(
        mode: 2, range: '0', display7: ' 0.0001',
        b11: 0x30 | 8 | 4 | 2 | 1,
      ));
      expect(m.isMax, isTrue);
      expect(m.isMin, isTrue);
      expect(m.isHold, isTrue);
      expect(m.isRel, isTrue);
    });

    test('battery/hv из байта 12, auto инвертирован', () {
      final m = parse(payload(
        mode: 2, range: '0', display7: ' 0.0001',
        b12: 0x30 | 2 | 1,
      ));
      expect(m.hasBatteryWarning, isTrue);
      expect(m.hasHvWarning, isTrue);
      expect(m.isAutoRange, isTrue);
    });

    test('peak_max/peak_min из байта 13', () {
      final m = parse(payload(
        mode: 2, range: '0', display7: ' 0.0001',
        b13: 0x30 | 4 | 2,
      ));
      expect(m.isPeakMax, isTrue);
      expect(m.isPeakMin, isTrue);
    });
  });

  group('acDc только по имени режима (промт §5.6)', () {
    test('таблица соответствий', () {
      expect(ut61eAcDc('DCV'), 'DC');
      expect(ut61eAcDc('ACV'), 'AC');
      expect(ut61eAcDc('DCmV'), 'DC');
      expect(ut61eAcDc('ACmV'), 'AC');
      expect(ut61eAcDc('OHM'), isNull);
      expect(ut61eAcDc('CONT'), isNull);
      expect(ut61eAcDc('DIDOE'), isNull);
      expect(ut61eAcDc('CAP'), isNull);
      expect(ut61eAcDc('Hz'), isNull);
      expect(ut61eAcDc('AC+DC'), 'AC+DC');
      expect(ut61eAcDc('AC/DC'), 'AC+DC');
      expect(ut61eAcDc('AC+DC2'), 'AC+DC');
    });
  });

  test('toString — полный дамп одной строкой', () {
    final m = parse(payload(mode: 2, range: '0', display7: ' 0.0001'));
    final s = m.toString();
    for (final key in [
      'mode=', 'range=', 'display=', 'unit=', 'value=', 'overload=',
      'auto=', 'ac_dc=', 'hold=', 'rel=', 'min=', 'max=',
      'peak_max=', 'peak_min=', 'bat=', 'hv=', 'progress=',
    ]) {
      expect(s, contains(key));
    }
    expect(s.contains('\n'), isFalse);
  });
}
