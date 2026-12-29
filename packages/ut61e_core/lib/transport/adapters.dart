/// Адаптеры WCH CH9329 и CP2110 — перенос ut61e_driver.py 1:1
/// (включая исправления v3.12.0-alpha.8: единый буферизованный парсер).
/// Решение Q6: сохраняем поведение кода, а не упрощённый вариант промта.
///
/// probe v0.4.0: базовый класс стал транспортно-независимым — Windows
/// (hidapi FFI) и Android (USB Host API через Kotlin-канал) реализуют
/// один интерфейс, цикл опроса общий (device_loop.dart).
library;

import 'dart:async';
import 'dart:typed_data';

import '../core/tuning.dart';
import '../protocol/packet_parser.dart';
import '../protocol/ut61e_protocol.dart';
import 'hid_ffi.dart';

/// Колбэк сырых HID-отчётов для диагностики (probe).
typedef RawReportSink = void Function(Uint8List report);

abstract class Ut61eAdapter {
  final PacketParser parser = PacketParser();

  RawReportSink? onRawReport;

  /// Фатальная ошибка чтения (HIDException у CP2110 останавливает цикл,
  /// как self.running = False в _cp_read).
  bool fatal = false;

  /// Причина фатального обрыва — уходит в событие disconnected.
  String fatalReason = '';

  int hidReads = 0;

  /// Момент последнего принятого HID-отчёта (любого, включая мусор).
  /// Для watchdog обрыва: при выдёргивании кабеля со стороны прибора
  /// ошибок HID нет — отчёты просто перестают приходить (промт §4.10).
  DateTime lastReportAt = DateTime.now();

  /// Идентификатор открытого устройства — для проверки присутствия.
  String? openedPath;

  int get vid;
  int get pid;

  /// Открыто ли устройство (для getName до цикла опроса).
  bool get isOpen;

  /// Пауза цикла опроса: WCH 300 мс, CP2110 без паузы (код 1:1).
  int get pollDelayMs;

  /// Пауза при ошибке цикла (код 1:1).
  int get errorDelayMs;

  void markFatal(String reason) {
    fatal = true;
    fatalReason = reason;
  }

  /// Устройство всё ещё видно в системе.
  /// Ловит выдернутый USB, даже если чтение возвращает 0 вместо ошибки.
  bool isPresent();

  /// Полный список HID-устройств для диалога ошибки (промт §4.1).
  List<HidDeviceInfo> enumerateAll();

  String get protocolName;

  Future<bool> connect();

  Future<void> writeCommand(List<int> cmd);

  Future<Uint8List?> readResponse({int timeoutMs = readResponseTimeoutMs});

  /// Имя устройства: строго ДО старта цикла опроса (промт §4.8).
  /// Как BaseDriver.get_name: до 2 чтений, берём последний непустой
  /// печатаемый ASCII-текст.
  Future<String?> getName() async {
    if (!isOpen) return null;
    try {
      await writeCommand(ut61eGetNameCommand);
      String? name;
      for (var i = 0; i < getNameMaxReads; i++) {
        final resp = await readResponse();
        if (resp == null) break;
        final txt = String.fromCharCodes(
          resp.where((c) => c >= 32 && c < 127),
        ).trim();
        if (txt.isNotEmpty) name = txt;
      }
      return name;
    } catch (_) {
      return null;
    }
  }

  Future<void> close();

  void feedReport(Uint8List report) {
    hidReads++;
    lastReportAt = DateTime.now();
    onRawReport?.call(report);
    parser.feed(report);
  }
}

/// WCH CH9329 — китайский кабель (подтверждён: HID\VID_1A86&PID_E429).
class WchAdapter extends Ut61eAdapter {
  WchAdapter(this.api);
  final HidApi api;
  HidDevice? dev;

  @override
  int get vid => wchVid;
  @override
  int get pid => wchPid;
  @override
  bool get isOpen => dev != null;
  @override
  int get pollDelayMs => wchPollDelayMs;
  @override
  int get errorDelayMs => wchLoopErrorDelayMs;

  @override
  String get protocolName => 'WCH HID';

  @override
  bool isPresent() {
    final p = openedPath;
    if (p == null) return false;
    try {
      return api.enumerate(vid, pid).any((d) => d.path == p);
    } catch (_) {
      // Сбой самого enumerate — не доказательство исчезновения устройства.
      return true;
    }
  }

  @override
  List<HidDeviceInfo> enumerateAll() => api.enumerate(0, 0);

  @override
  Future<bool> connect() async {
    try {
      final devices = api.enumerate(wchVid, wchPid);
      if (devices.isEmpty) return false;
      final d = api.openPath(devices.first.path);
      if (d == null) return false;
      dev = d;
      openedPath = devices.first.path;
      lastReportAt = DateTime.now();
      d.setNonBlocking(true);
      // Как в коде: те же три feature report, что у CP2110, в try/ignore.
      // На WCH они не требуются, ошибка игнорируется (решение Q6).
      try {
        d.sendFeatureReport(cp2110UartEnable);
        d.sendFeatureReport(cp2110UartConfig);
        d.sendFeatureReport(cp2110FifoReset);
      } catch (_) {}
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> writeCommand(List<int> cmd) async {
    final d = dev;
    if (d == null) return;
    // Кадр кода 1:1: [0x00, len, ...cmd] + нули до 64.
    final payload = <int>[wchReportIdPrefix, cmd.length, ...cmd];
    while (payload.length < hidReportSize) {
      payload.add(0);
    }
    try {
      d.write(payload);
    } on HidException {
      // Обрыв связи: ошибка HID при записи — устройство исчезло.
      // Промт §4.10: в оригинале был баг «статус оставался Подключено»,
      // порт обязан остановить цикл и сообщить об отключении.
      markFatal('обрыв связи (ошибка HID при записи)');
    } catch (_) {
      // Прочие ошибки — как в коде: except: pass.
    }
  }

  @override
  Future<Uint8List?> readResponse({int timeoutMs = readResponseTimeoutMs}) async {
    final d = dev;
    if (d == null) return null;
    final deadline = DateTime.now().add(Duration(milliseconds: timeoutMs));
    while (DateTime.now().isBefore(deadline)) {
      final pkt = parser.extract();
      if (pkt != null) return pkt;
      Uint8List? data;
      try {
        data = d.readNonBlocking();
      } on HidException {
        // Обрыв кабеля: ошибка чтения HID -> цикл обязан остановиться
        // (промт §4.10, исправление бага оригинала).
        markFatal('обрыв связи (ошибка HID при чтении)');
        return null;
      } catch (_) {
        return null; // как _wch_read: except -> return None
      }
      if (data != null) {
        feedReport(data);
      } else {
        await Future<void>.delayed(
          const Duration(milliseconds: wchIdleSleepMs),
        );
      }
    }
    return null;
  }

  @override
  Future<void> close() async {
    parser.reset();
    dev?.close();
    dev = null;
    api.exit();
  }
}

/// Silicon Labs CP2110 — оригинальный кабель UNI-T.
class Cp2110Adapter extends Ut61eAdapter {
  Cp2110Adapter(this.api);
  final HidApi api;
  HidDevice? dev;

  @override
  int get vid => cp2110Vid;
  @override
  int get pid => cp2110Pid;
  @override
  bool get isOpen => dev != null;
  @override
  int get pollDelayMs => cp2110PollDelayMs;
  @override
  int get errorDelayMs => cp2110LoopErrorDelayMs;

  @override
  String get protocolName => 'CP2110';

  @override
  bool isPresent() {
    final p = openedPath;
    if (p == null) return false;
    try {
      return api.enumerate(vid, pid).any((d) => d.path == p);
    } catch (_) {
      return true;
    }
  }

  @override
  List<HidDeviceInfo> enumerateAll() => api.enumerate(0, 0);

  @override
  Future<bool> connect() async {
    try {
      final devices = api.enumerate(cp2110Vid, cp2110Pid);
      if (devices.isEmpty) return false;
      for (final info in devices) {
        HidDevice? d;
        try {
          d = api.openPath(info.path);
          if (d == null) continue;
          dev = d;
          openedPath = info.path;
          lastReportAt = DateTime.now();
          // Три feature report обязательны, порядок важен (промт §4.2).
          d.sendFeatureReport(cp2110UartEnable);
          d.sendFeatureReport(cp2110UartConfig);
          d.sendFeatureReport(cp2110FifoReset);
          // Проба кода 1:1: get_data + ответ в течение 1000 мс.
          await writeCommand(ut61eGetDataCommand);
          final resp = d.readTimeout(cp2110ProbeTimeoutMs);
          if (resp != null && resp.isNotEmpty) {
            d.setNonBlocking(true);
            return true;
          }
          d.close();
          dev = null;
        } catch (_) {
          d?.close();
          dev = null;
        }
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> writeCommand(List<int> cmd) async {
    final d = dev;
    if (d == null) return;
    // Кадр кода 1:1: [len, ...cmd] без ведущего нуля и без паддинга.
    try {
      d.write([cmd.length, ...cmd]);
    } on HidException {
      markFatal('обрыв связи (ошибка HID при записи)'); // промт §4.10
    } catch (_) {}
  }

  @override
  Future<Uint8List?> readResponse({int timeoutMs = readResponseTimeoutMs}) async {
    final d = dev;
    if (d == null) return null;
    final deadline = DateTime.now().add(Duration(milliseconds: timeoutMs));
    while (DateTime.now().isBefore(deadline)) {
      final pkt = parser.extract();
      if (pkt != null) return pkt;
      Uint8List? data;
      try {
        data = d.readTimeout(cp2110ReadChunkTimeoutMs);
      } on HidException {
        // Как _cp_read: HIDException -> running = False, цикл остановится.
        markFatal('обрыв связи (ошибка HID при чтении)');
        return null;
      } catch (_) {
        return null;
      }
      if (data != null) {
        feedReport(data);
      } else {
        await Future<void>.delayed(
          const Duration(milliseconds: cp2110IdleSleepMs),
        );
      }
    }
    return null;
  }

  @override
  Future<void> close() async {
    parser.reset();
    dev?.close();
    dev = null;
    api.exit();
  }
}

/// Автоопределение как detect_and_create_driver: сначала WCH, потом CP2110.
Ut61eAdapter? detectAdapter(HidApi api, {String kind = 'auto'}) {
  if (kind == 'wch') return WchAdapter(api);
  if (kind == 'cp2110') return Cp2110Adapter(api);
  if (api.enumerate(wchVid, wchPid).isNotEmpty) return WchAdapter(api);
  if (api.enumerate(cp2110Vid, cp2110Pid).isNotEmpty) return Cp2110Adapter(api);
  return null;
}

/// Полный список HID для диалога ошибки (промт §4.1).
List<HidDeviceInfo> enumerateAllHid(HidApi api) => api.enumerate(0, 0);
