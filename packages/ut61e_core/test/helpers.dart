import 'dart:typed_data';

/// Сборка полного пакета из payload: AB CD 10 <payload14> <sum16>.
/// Контрольная сумма включает заголовок и байт длины (промт §4.5).
Uint8List packetFromPayload(List<int> payload) {
  final body = <int>[0xAB, 0xCD, payload.length + 2, ...payload];
  var sum = 0;
  for (final b in body) {
    sum += b;
  }
  sum &= 0xFFFF;
  return Uint8List.fromList([...body, (sum >> 8) & 0xFF, sum & 0xFF]);
}

/// Обёртка полезной нагрузки в HID-отчёт: [len, ...bytes].
Uint8List hidReport(List<int> bytes) =>
    Uint8List.fromList([bytes.length, ...bytes]);

/// Payload 14 байт: mode, range, 7 символов дисплея, progress, маски.
Uint8List payload({
  required int mode,
  required String range,
  required String display7,
  int b9 = 0,
  int b10 = 0,
  int b11 = 0x30,
  int b12 = 0x30,
  int b13 = 0x30,
}) {
  assert(display7.length == 7);
  return Uint8List.fromList([
    mode,
    range.codeUnitAt(0),
    ...display7.codeUnits,
    b9,
    b10,
    b11,
    b12,
    b13,
  ]);
}
