import 'dart:typed_data';

import 'package:test/test.dart';
import 'package:ut61e_core/ut61e_core.dart';

import 'helpers.dart';

void main() {
  final refPayload = [
    0x02, 0x30, 0x20, 0x30, 0x2e, 0x30, 0x30, 0x30,
    0x31, 0x00, 0x02, 0x30, 0x30, 0x31,
  ];

  group('PacketParser (критерии промта §13.1)', () {
    test('корректный пакет -> payload нужной длины', () {
      final p = PacketParser();
      p.feed(hidReport(packetFromPayload(refPayload)));
      final out = p.extract();
      expect(out, isNotNull);
      expect(out!.length, 14);
      expect(out, equals(refPayload));
      expect(p.packetsOk, 1);
    });

    test('пакет, разорванный между двумя чтениями -> собирается', () {
      final p = PacketParser();
      final full = packetFromPayload(refPayload);
      p.feed(hidReport(full.sublist(0, 7)));
      expect(p.extract(), isNull);
      p.feed(hidReport(full.sublist(7)));
      final out = p.extract();
      expect(out, equals(refPayload));
    });

    test('заголовок AB CD разорван между отчётами -> собирается', () {
      final p = PacketParser();
      final full = packetFromPayload(refPayload);
      // Первый отчёт заканчивается на AB, второй начинается с CD.
      p.feed(hidReport(full.sublist(0, 1)));
      expect(p.extract(), isNull);
      p.feed(hidReport(full.sublist(1)));
      expect(p.extract(), equals(refPayload));
    });

    test('мусор перед заголовком -> отбрасывается', () {
      final p = PacketParser();
      p.feed(hidReport([0x01, 0x02, 0x03, ...packetFromPayload(refPayload)]));
      expect(p.extract(), equals(refPayload));
      expect(p.resyncDiscards, greaterThanOrEqualTo(1));
    });

    test('неверная сумма -> пакет отброшен, следующий найден', () {
      final p = PacketParser();
      final bad = packetFromPayload(refPayload);
      bad[bad.length - 1] ^= 0xFF; // портим младший байт суммы
      final good = packetFromPayload(refPayload);
      p.feed(hidReport([...bad, ...good]));
      final out = p.extract();
      expect(out, equals(refPayload));
      expect(p.checksumErrors, 1);
      expect(p.packetsOk, 1);
    });

    test('ложный заголовок (plen < 4) -> ресинхрон', () {
      final p = PacketParser();
      // AB CD 02 — длина меньше минимума, за ним настоящий пакет.
      p.feed(hidReport([0xAB, 0xCD, 0x02, 0x00, ...packetFromPayload(refPayload)]));
      expect(p.extract(), equals(refPayload));
    });

    test('ложный заголовок с большой длиной -> не падает, ресинхрон по сумме', () {
      final p = PacketParser();
      // plen=0xFF: total=258 (максимум для однобайтовой длины); пакет
      // «доберётся» нулями, сумма не сойдётся, парсер продолжит поиск.
      final fake = <int>[0xAB, 0xCD, 0xFF, ...List<int>.filled(255, 0)];
      p.feed(hidReport(fake.sublist(0, 60)));
      expect(p.extract(), isNull); // ждём остаток
      p.feed(hidReport(fake.sublist(60, 120)));
      p.feed(hidReport(fake.sublist(120, 180)));
      p.feed(hidReport(fake.sublist(180)));
      expect(p.extract(), isNull);
      expect(p.checksumErrors, 1);
      // После мусора настоящий пакет находится.
      p.feed(hidReport(packetFromPayload(refPayload)));
      expect(p.extract(), equals(refPayload));
    });

    test('защита от разрастания буфера: >4096 -> хвост 2048', () {
      final p = PacketParser();
      // 68 отчётов по 60 байт = 4080 (порог не превышен),
      // 69-й -> 4140 > 4096 -> обрезка до хвоста 2048 (как del buf[:-2048]).
      for (var i = 0; i < 69; i++) {
        p.feed(hidReport(List<int>.filled(60, 0x55)));
      }
      expect(p.buffered, 2048);
      // Между обрезками буфер не превышает порога.
      for (var i = 0; i < 20; i++) {
        p.feed(hidReport(List<int>.filled(60, 0x55)));
      }
      expect(p.buffered, lessThanOrEqualTo(4096));
    });

    test('reset очищает буфер (startReading/disconnect)', () {
      final p = PacketParser();
      final full = packetFromPayload(refPayload);
      p.feed(hidReport(full.sublist(0, 5)));
      p.reset();
      p.feed(hidReport(full.sublist(5)));
      expect(p.extract(), isNull); // начало пакета потеряно после сброса
    });

    test('извлечение значащих байт: data[1:1+data[0]], не data[1:2]', () {
      final p = PacketParser();
      final full = packetFromPayload(refPayload);
      // Отчёт с паддингом нулями до 64 — значащих только full.length.
      final report = Uint8List(65);
      report[0] = full.length;
      report.setRange(1, 1 + full.length, full);
      p.feed(report);
      expect(p.extract(), equals(refPayload));
    });
  });
}
