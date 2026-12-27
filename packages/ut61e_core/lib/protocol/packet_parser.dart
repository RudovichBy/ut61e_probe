/// Буферизованный парсер пакетов AB CD — перенос _install_buffered_parser
/// из ut61e_driver.py 1:1 (единый для WCH и CP2110, промт §4.6).
/// Персистентный буфер живёт между чтениями; обязателен ресинхрон.
library;

import 'dart:typed_data';

import '../core/tuning.dart';

class PacketParser {
  final List<int> _buf = [];

  // Счётчики для диагностики скорости/качества (probe).
  int bytesFed = 0;
  int packetsOk = 0;
  int checksumErrors = 0;
  int resyncDiscards = 0;

  int get buffered => _buf.length;

  /// Кладём полезную нагрузку HID-отчёта: [0] — число значащих байт.
  /// КРИТИЧНО: data[1 : 1+data[0]], не data[1:2] (грабля промта §4.4).
  void feed(Uint8List report) {
    if (report.isEmpty) return;
    final n = report[0];
    bytesFed += report.length;
    if (n > 0 && n <= report.length - 1) {
      _buf.addAll(report.sublist(1, 1 + n));
    } else {
      _buf.addAll(report.sublist(1));
    }
    if (_buf.length > parserBufTrimThreshold) {
      _buf.removeRange(0, _buf.length - parserBufTrimKeep);
    }
  }

  /// Возвращает payload или null, если целого корректного пакета ещё нет.
  Uint8List? extract() {
    while (true) {
      final i = _indexOfHeader();
      if (i < 0) {
        // Заголовок может разорваться между чтениями — оставляем 1 байт.
        if (_buf.length > 1) {
          _buf.removeRange(0, _buf.length - 1);
        }
        return null;
      }
      if (i > 0) {
        _buf.removeRange(0, i); // мусор до заголовка
        resyncDiscards++;
      }
      if (_buf.length < 3) return null; // ждём байт длины
      final plen = _buf[2];
      final total = 3 + plen;
      if (plen < parserMinPayloadLen || total > parserMaxPacketTotal) {
        _buf.removeRange(0, 2); // ложный заголовок
        resyncDiscards++;
        continue;
      }
      if (_buf.length < total) return null; // ждём остаток
      final packet = Uint8List.fromList(_buf.sublist(0, total));
      _buf.removeRange(0, total);
      // Контрольная сумма включает заголовок и байт длины (промт §4.5).
      var calc = 0;
      for (var k = 0; k < packet.length - 2; k++) {
        calc += packet[k];
      }
      calc &= 0xFFFF;
      final recv = (packet[packet.length - 2] << 8) | packet[packet.length - 1];
      if (calc == recv) {
        packetsOk++;
        return Uint8List.fromList(packet.sublist(3, packet.length - 2));
      }
      checksumErrors++;
      // Сумма не сошлась — ищем следующий заголовок.
    }
  }

  void reset() {
    _buf.clear();
  }

  int _indexOfHeader() {
    for (var i = 0; i + 1 < _buf.length; i++) {
      if (_buf[i] == 0xAB && _buf[i + 1] == 0xCD) return i;
    }
    return -1;
  }
}
