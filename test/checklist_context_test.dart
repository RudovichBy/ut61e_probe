import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:ut61e_core/ut61e_core.dart';
import 'package:ut61e_probe/checklist.dart';

Measurement m(String mode, {bool overload = false}) => Measurement.parse(
      Uint8List.fromList([
        ut61eModes.indexOf(mode),
        '0'.codeUnitAt(0),
        ...(overload ? ' OL.   ' : ' 0.0001').codeUnits,
        0, 0, 0x30, 0x30, 0x30,
      ]),
      receivedAt: DateTime(2026, 12, 27),
      seq: 1,
    );

void main() {
  test('чек-лист: 18 режимов, без C/F/Live/LozV (решение 2026-12-27)', () {
    final list = buildModeChecklist();
    expect(list.length, 18);
    expect(list.map((x) => x.mode), isNot(contains('C')));
    expect(list.map((x) => x.mode), isNot(contains('F')));
    expect(list.map((x) => x.mode), isNot(contains('Live')));
    expect(list.map((x) => x.mode), isNot(contains('LozV')));
  });

  group('commandContextBlock (по фактам лога 2026-12-27 и мануалу)', () {
    final checks = {for (final c in buildCommandChecks()) c.id: c};

    test('PEAK в OHM блокируется с подсказкой (прибор игнорирует)', () {
      final r = commandContextBlock(checks['peak']!, m('OHM'));
      expect(r, isNotNull);
      expect(r, contains('DCV'));
    });

    test('PEAK в DCV разрешён (мануал: напряжение/ток)', () {
      expect(commandContextBlock(checks['peak']!, m('DCV')), isNull);
      expect(commandContextBlock(checks['peak']!, m('ACmA')), isNull);
    });

    test('REL при OL блокируется (эталон берётся от реального значения)', () {
      final r = commandContextBlock(checks['rel']!, m('DCV', overload: true));
      expect(r, isNotNull);
      expect(r, contains('OL'));
    });

    test('REL с реальным показанием разрешён', () {
      expect(commandContextBlock(checks['rel']!, m('OHM')), isNull);
    });

    test('HOLD/RANGE/MIN-MAX не ограничены режимом (работали в OHM по логу)', () {
      for (final id in ['hold', 'range_auto', 'minmax']) {
        expect(commandContextBlock(checks[id]!, m('OHM', overload: true)), isNull);
      }
    });

    test('без данных — подсказка подключиться', () {
      expect(commandContextBlock(checks['hold']!, null), isNotNull);
    });
  });
}
