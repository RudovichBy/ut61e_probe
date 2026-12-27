/// FFI-биндинги hidapi (Windows). Все вызовы — только из изолята драйвера
/// (промт §11.1). Поведение кадров совпадает с Python-драйвером, который
/// использовал ту же библиотеку hidapi.
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../core/tuning.dart';

class HidException implements Exception {
  HidException(this.message);
  final String message;
  @override
  String toString() => 'HidException: $message';
}

/// struct hid_device_info из hidapi.h (порядок полей менять нельзя).
final class HidDeviceInfoC extends Struct {
  external Pointer<Utf8> path;
  @Uint16()
  external int vendorId;
  @Uint16()
  external int productId;
  external Pointer<Uint16> serialNumber;
  @Uint16()
  external int releaseNumber;
  external Pointer<Uint16> manufacturerString;
  external Pointer<Uint16> productString;
  @Uint16()
  external int usagePage;
  @Uint16()
  external int usage;
  @Int32()
  external int interfaceNumber;
  external Pointer<HidDeviceInfoC> next;
}

/// Плоское описание HID-устройства для UI/логов.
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

typedef _InitC = Int32 Function();
typedef _InitD = int Function();
typedef _EnumerateC = Pointer<HidDeviceInfoC> Function(Uint16, Uint16);
typedef _EnumerateD = Pointer<HidDeviceInfoC> Function(int, int);
typedef _FreeEnumC = Void Function(Pointer<HidDeviceInfoC>);
typedef _FreeEnumD = void Function(Pointer<HidDeviceInfoC>);
typedef _OpenPathC = Pointer<Void> Function(Pointer<Utf8>);
typedef _OpenPathD = Pointer<Void> Function(Pointer<Utf8>);
typedef _CloseC = Void Function(Pointer<Void>);
typedef _CloseD = void Function(Pointer<Void>);
typedef _WriteC = Int32 Function(Pointer<Void>, Pointer<Uint8>, IntPtr);
typedef _WriteD = int Function(Pointer<Void>, Pointer<Uint8>, int);
typedef _ReadTimeoutC = Int32 Function(
    Pointer<Void>, Pointer<Uint8>, IntPtr, Int32);
typedef _ReadTimeoutD = int Function(Pointer<Void>, Pointer<Uint8>, int, int);
typedef _FeatureC = Int32 Function(Pointer<Void>, Pointer<Uint8>, IntPtr);
typedef _FeatureD = int Function(Pointer<Void>, Pointer<Uint8>, int);
typedef _NonBlockC = Int32 Function(Pointer<Void>, Int32);
typedef _NonBlockD = int Function(Pointer<Void>, int);
typedef _ErrorC = Pointer<Uint16> Function(Pointer<Void>);
typedef _ErrorD = Pointer<Uint16> Function(Pointer<Void>);

class HidApi {
  HidApi._(this._lib) {
    _init = _lib.lookupFunction<_InitC, _InitD>('hid_init');
    _exit = _lib.lookupFunction<_InitC, _InitD>('hid_exit');
    _enumerate =
        _lib.lookupFunction<_EnumerateC, _EnumerateD>('hid_enumerate');
    _freeEnum =
        _lib.lookupFunction<_FreeEnumC, _FreeEnumD>('hid_free_enumeration');
    _openPath =
        _lib.lookupFunction<_OpenPathC, _OpenPathD>('hid_open_path');
    _close = _lib.lookupFunction<_CloseC, _CloseD>('hid_close');
    _write = _lib.lookupFunction<_WriteC, _WriteD>('hid_write');
    _readTimeout =
        _lib.lookupFunction<_ReadTimeoutC, _ReadTimeoutD>('hid_read_timeout');
    _read = _lib.lookupFunction<_WriteC, _WriteD>('hid_read');
    _feature =
        _lib.lookupFunction<_FeatureC, _FeatureD>('hid_send_feature_report');
    _nonBlock =
        _lib.lookupFunction<_NonBlockC, _NonBlockD>('hid_set_nonblocking');
    _error = _lib.lookupFunction<_ErrorC, _ErrorD>('hid_error');
    final r = _init();
    if (r != 0) throw HidException('hid_init вернул $r');
  }

  /// Поиск hidapi.dll: рядом с exe, затем third_party/hidapi/x64 вверх
  /// от папки exe (режим `flutter run`), затем системный PATH.
  static HidApi load({String? explicitPath}) {
    final candidates = <String>[];
    if (explicitPath != null) candidates.add(explicitPath);
    if (Platform.isWindows) {
      final exeDir = File(Platform.resolvedExecutable).parent;
      candidates.add('${exeDir.path}\\hidapi.dll');
      var dir = exeDir;
      for (var i = 0; i < 6; i++) {
        candidates.add('${dir.path}\\third_party\\hidapi\\x64\\hidapi.dll');
        final parent = dir.parent;
        if (parent.path == dir.path) break;
        dir = parent;
      }
      candidates.add('hidapi.dll');
    } else {
      // Для отладки на Linux/macOS (не целевая платформа).
      candidates.add('libhidapi-hidraw.so');
      candidates.add('libhidapi-libusb.so');
      candidates.add('libhidapi.dylib');
    }
    final errors = <String>[];
    for (final c in candidates) {
      try {
        return HidApi._(DynamicLibrary.open(c));
      } catch (e) {
        errors.add('$c: $e');
      }
    }
    throw HidException(
      'Не удалось загрузить hidapi. Пути:\n${errors.join('\n')}',
    );
  }

  final DynamicLibrary _lib;
  late final _InitD _init;
  late final _InitD _exit;
  late final _EnumerateD _enumerate;
  late final _FreeEnumD _freeEnum;
  late final _OpenPathD _openPath;
  late final _CloseD _close;
  late final _WriteD _write;
  late final _ReadTimeoutD _readTimeout;
  late final _WriteD _read;
  late final _FeatureD _feature;
  late final _NonBlockD _nonBlock;
  late final _ErrorD _error;

  List<HidDeviceInfo> enumerate(int vid, int pid) {
    final head = _enumerate(vid, pid);
    final out = <HidDeviceInfo>[];
    var p = head;
    while (p != nullptr) {
      final d = p.ref;
      out.add(HidDeviceInfo(
        path: d.path.toDartString(),
        vid: d.vendorId,
        pid: d.productId,
        product: _wchar(d.productString),
        manufacturer: _wchar(d.manufacturerString),
        usagePage: d.usagePage,
        usage: d.usage,
        interfaceNumber: d.interfaceNumber,
      ));
      p = d.next;
    }
    if (head != nullptr) _freeEnum(head);
    return out;
  }

  HidDevice? openPath(String path) {
    final cPath = path.toNativeUtf8();
    final dev = _openPath(cPath);
    calloc.free(cPath);
    if (dev == nullptr) return null;
    return HidDevice._(this, dev);
  }

  void exit() => _exit();

  String _wchar(Pointer<Uint16> p) {
    if (p == nullptr) return '';
    final units = <int>[];
    var i = 0;
    while (true) {
      final u = (p + i).value;
      if (u == 0) break;
      units.add(u);
      i++;
      if (i > 512) break; // защита от мусорного указателя
    }
    return String.fromCharCodes(units);
  }

  String deviceError(Pointer<Void> dev) {
    final p = _error(dev);
    return p == nullptr ? 'unknown' : _wchar(p);
  }
}

/// Открытое HID-устройство. Буфер чтения переиспользуется.
class HidDevice {
  HidDevice._(this._api, this._dev)
      : _buf = calloc<Uint8>(hidReportSize);

  final HidApi _api;
  final Pointer<Void> _dev;
  final Pointer<Uint8> _buf;
  bool _closed = false;

  bool get isOpen => !_closed;

  /// Запись отчёта. Первый байт — report ID (как требует hidapi).
  void write(List<int> data) {
    _checkOpen();
    final p = calloc<Uint8>(data.length);
    try {
      for (var i = 0; i < data.length; i++) {
        p[i] = data[i];
      }
      final n = _api._write(_dev, p, data.length);
      if (n < 0) throw HidException('hid_write: ${_api.deviceError(_dev)}');
    } finally {
      calloc.free(p);
    }
  }

  /// Неблокирующее чтение (hid_read). null — данных нет.
  Uint8List? readNonBlocking() {
    _checkOpen();
    final n = _api._read(_dev, _buf, hidReportSize);
    if (n < 0) throw HidException('hid_read: ${_api.deviceError(_dev)}');
    if (n == 0) return null;
    return Uint8List.fromList(_buf.asTypedList(n));
  }

  /// Чтение с таймаутом (hid_read_timeout). null — таймаут без данных.
  Uint8List? readTimeout(int ms) {
    _checkOpen();
    final n = _api._readTimeout(_dev, _buf, hidReportSize, ms);
    if (n < 0) throw HidException('hid_read_timeout: ${_api.deviceError(_dev)}');
    if (n == 0) return null;
    return Uint8List.fromList(_buf.asTypedList(n));
  }

  void sendFeatureReport(List<int> data) {
    _checkOpen();
    final p = calloc<Uint8>(data.length);
    try {
      for (var i = 0; i < data.length; i++) {
        p[i] = data[i];
      }
      final n = _api._feature(_dev, p, data.length);
      if (n < 0) {
        throw HidException('hid_send_feature_report: ${_api.deviceError(_dev)}');
      }
    } finally {
      calloc.free(p);
    }
  }

  void setNonBlocking(bool on) {
    _checkOpen();
    final r = _api._nonBlock(_dev, on ? 1 : 0);
    if (r < 0) {
      throw HidException('hid_set_nonblocking: ${_api.deviceError(_dev)}');
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _api._close(_dev);
    calloc.free(_buf);
  }

  void _checkOpen() {
    if (_closed) throw HidException('устройство закрыто');
  }
}
