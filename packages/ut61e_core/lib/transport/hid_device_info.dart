/// Плоское описание HID-устройства для UI/логов.
/// Выделено из hid_ffi.dart, чтобы Android-транспорт (без FFI) мог
/// использовать тот же тип в событиях connectFailed.
library;

class HidDeviceInfo {
  HidDeviceInfo({
    required this.path,
    required this.vid,
    required this.pid,
    required this.product,
    required this.manufacturer,
    required this.usagePage,
    required this.usage,
    required this.interfaceNumber,
  });
  final String path;
  final int vid, pid;
  final String product, manufacturer;
  final int usagePage, usage, interfaceNumber;

  String get vidPidHex =>
      '0x${vid.toRadixString(16).toUpperCase().padLeft(4, '0')}:'
      '0x${pid.toRadixString(16).toUpperCase().padLeft(4, '0')}';

  @override
  String toString() =>
      '$vidPidHex  $product  $manufacturer  '
      'usage_page=$usagePage usage=$usage iface=$interfaceNumber  $path';
}
