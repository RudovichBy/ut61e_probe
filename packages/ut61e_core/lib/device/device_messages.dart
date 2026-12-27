/// Сообщения между главным изолятом и изолятом драйвера.
/// Драйвер только публикует данные; файловый I/O — в главном изоляте
/// (промт §3, грабля §12.5).
library;

import 'dart:isolate';

import '../transport/hid_ffi.dart';

/// Параметры запуска изолята.
class IsolateInit {
  IsolateInit({
    required this.mainSend,
    this.adapterKind = 'auto',
    this.dllPath,
  });
  final SendPort mainSend;
  final String adapterKind;
  final String? dllPath;
}

/// Команда главному -> драйверу.
class DeviceCommand {
  DeviceCommand.command(this.code)
      : kind = 'command',
        rawOn = false;
  DeviceCommand.disconnect()
      : kind = 'disconnect',
        code = 0,
        rawOn = false;
  DeviceCommand.raw(this.rawOn)
      : kind = 'raw',
        code = 0;
  final String kind;
  final int code;
  final bool rawOn;
}

enum DeviceEventType {
  connected,
  connectFailed,
  disconnected,
  error,
  stats,
  raw,
}

/// Событие драйвер -> главному.
class DeviceEvent {
  DeviceEvent(this.type, {
    this.protocolName = '',
    this.deviceName,
    this.reason = '',
    this.hidDevices = const [],
    this.stats,
    this.rawHex = '',
    DateTime? at,
  }) : at = at ?? DateTime.now();

  final DeviceEventType type;
  final String protocolName;
  final String? deviceName;
  final String reason;
  final List<HidDeviceInfo> hidDevices;
  final ParserStats? stats;
  final String rawHex;
  final DateTime at;
}

/// Счётчики парсера/транспорта для метрик скорости и качества.
class ParserStats {
  ParserStats({
    required this.packetsOk,
    required this.checksumErrors,
    required this.resyncDiscards,
    required this.bytesFed,
    required this.hidReads,
    required this.measurementsEmitted,
  });
  final int packetsOk;
  final int checksumErrors;
  final int resyncDiscards;
  final int bytesFed;
  final int hidReads;
  final int measurementsEmitted;
}
