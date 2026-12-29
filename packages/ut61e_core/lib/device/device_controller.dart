/// Общий интерфейс драйвера для UI: Windows (изолят + hidapi FFI) и
/// Android (главный изолят + USB Host-канал) реализуют его одинаково,
/// поэтому экран не знает о платформе.
library;

import 'dart:async';

import '../protocol/measurement.dart';
import 'device_messages.dart';

abstract class DeviceController {
  Stream<Measurement> get measurements;
  Stream<DeviceEvent> get events;
  Stream<ParserStats> get stats;

  bool get isRunning;

  /// Результат придёт событием connected / connectFailed в [events].
  Future<void> connect({String adapterKind = 'auto'});

  void sendCommandCode(int code);
  void sendCommandName(String name);
  void setRawLogging(bool on);

  Future<void> disconnect();
  Future<void> dispose();
}
