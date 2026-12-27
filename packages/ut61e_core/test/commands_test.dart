import 'package:test/test.dart';
import 'package:ut61e_core/ut61e_core.dart';

void main() {
  group('Команды: sum = code + 379 (промт §4.7, проверено на приборе)', () {
    test('get_data = AB CD 03 5E 01 D9', () {
      expect(buildCommandPacket(0x5E), equals(ut61eGetDataCommand));
      expect(ut61eGetDataCommand, [0xAB, 0xCD, 0x03, 0x5E, 0x01, 0xD9]);
    });

    test('get_name = AB CD 03 5F 01 DA', () {
      expect(buildCommandPacket(0x5F), equals(ut61eGetNameCommand));
      expect(ut61eGetNameCommand, [0xAB, 0xCD, 0x03, 0x5F, 0x01, 0xDA]);
    });

    test('range (70): сумма 449 = 0x01C1', () {
      expect(buildCommandPacket(70), [0xAB, 0xCD, 0x03, 70, 0x01, 0xC1]);
    });

    test('все коды CMD_CODES совпадают с оригиналом', () {
      expect(ut61eCommandCodes, {
        'min_max': 65,
        'not_min_max': 66,
        'range': 70,
        'auto': 71,
        'rel': 72,
        'select2': 73,
        'hold': 74,
        'lamp': 75,
        'select1': 76,
        'p_min_max': 77,
        'not_peak': 78,
      });
    });

    test('для каждого кода сумма пакета = code + 379', () {
      for (final code in ut61eCommandCodes.values) {
        final pkt = buildCommandPacket(code);
        expect(pkt.length, 6);
        expect(pkt[0], 0xAB);
        expect(pkt[1], 0xCD);
        expect(pkt[2], 0x03);
        expect(pkt[3], code & 0xFF);
        final sum = (pkt[4] << 8) | pkt[5];
        expect(sum, code + 379);
      }
    });
  });

  group('Кадры адаптеров (решение Q6: поведение кода 1:1)', () {
    test('WCH: [0x00, len, ...cmd] + нули до 64', () {
      const cmd = ut61eGetDataCommand;
      final payload = <int>[wchReportIdPrefix, cmd.length, ...cmd];
      while (payload.length < hidReportSize) {
        payload.add(0);
      }
      expect(payload.length, 64);
      expect(payload[0], 0x00);
      expect(payload[1], 6);
      expect(payload.sublist(2, 8), cmd);
      expect(payload.sublist(8).every((b) => b == 0), isTrue);
    });

    test('CP2110: [len, ...cmd] без паддинга', () {
      const cmd = ut61eGetDataCommand;
      final frame = [cmd.length, ...cmd];
      expect(frame.length, 7);
      expect(frame[0], 6);
    });

    test('CP2110: три feature report в правильном порядке', () {
      expect(cp2110UartEnable, [0x41, 0x01]);
      expect(cp2110UartConfig,
          [0x50, 0x00, 0x00, 0x25, 0x80, 0x00, 0x00, 0x03, 0x00, 0x00]);
      expect(cp2110FifoReset, [0x43, 0x02]);
      // 0x2580 = 9600 baud.
      expect((cp2110UartConfig[3] << 8) | cp2110UartConfig[4], 9600);
    });
  });
}
