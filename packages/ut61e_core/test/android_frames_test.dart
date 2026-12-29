import 'package:test/test.dart';
import 'package:ut61e_core/ut61e_core.dart';

void main() {
  group('Android-обрамление отчётов (probe v0.4.0)', () {
    test('WCH: сырой отчёт 64 байта, [len, ...cmd], без ведущего 0x00', () {
      const cmd = ut61eGetDataCommand;
      final r = buildWchAndroidReport(cmd);
      expect(r.length, 64);
      expect(r[0], cmd.length);
      expect(r.sublist(1, 1 + cmd.length), cmd);
      expect(r.sublist(1 + cmd.length).every((b) => b == 0), isTrue);
      // На Windows hidapi снимает ведущий 0x00 и дополняет отчёт до
      // OutputReportByteLength (64) — wire-байты совпадают с Android.
      final windowsBuf = <int>[wchReportIdPrefix, cmd.length, ...cmd];
      while (windowsBuf.length < hidReportSize) {
        windowsBuf.add(0);
      }
      final wire = windowsBuf.sublist(1);
      while (wire.length < hidReportSize) {
        wire.add(0);
      }
      expect(r, wire);
    });

    test('CP2110: reportId = длина команды, данные = команда (как hidapi)', () {
      const cmd = ut61eGetDataCommand;
      final f = buildCp2110AndroidOutput(cmd);
      expect(f.reportId, cmd.length);
      expect(f.data, cmd);
    });

    test('UART-полезная нагрузка не меняется (правило 1)', () {
      const cmd = ut61eGetDataCommand;
      expect(buildWchAndroidReport(cmd).sublist(1, 7), cmd);
      expect(buildCp2110AndroidOutput(cmd).data, cmd);
    });
  });
}
