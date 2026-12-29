/// Главная сторона драйвера: запуск изолята, стримы наружу.
/// UI подписывается и батчит обновления по таймеру (промт §11.3).
library;

import 'dart:async';
import 'dart:isolate';

import '../protocol/measurement.dart';
import '../protocol/ut61e_protocol.dart';
import 'device_controller.dart';
import 'device_isolate.dart';
import 'device_messages.dart';

class DeviceService implements DeviceController {
  Isolate? _isolate;
  ReceivePort? _fromIsolate;
  SendPort? _toIsolate;
  StreamSubscription<dynamic>? _sub;

  final _measurements = StreamController<Measurement>.broadcast();
  final _events = StreamController<DeviceEvent>.broadcast();
  final _stats = StreamController<ParserStats>.broadcast();

  @override
  Stream<Measurement> get measurements => _measurements.stream;
  @override
  Stream<DeviceEvent> get events => _events.stream;
  @override
  Stream<ParserStats> get stats => _stats.stream;

  @override
  bool get isRunning => _isolate != null;

  /// Запуск изолята и подключение. Результат придёт событием
  /// connected / connectFailed в [events].
  @override
  Future<void> connect({String adapterKind = 'auto', String? dllPath}) async {
    if (_isolate != null) return;
    final from = ReceivePort();
    _fromIsolate = from;
    final ready = Completer<void>();
    _sub = from.listen((msg) {
      if (msg is SendPort) {
        _toIsolate = msg;
        if (!ready.isCompleted) ready.complete();
        return;
      }
      if (msg is Measurement) {
        _measurements.add(msg);
        return;
      }
      if (msg is DeviceEvent) {
        if (msg.type == DeviceEventType.stats && msg.stats != null) {
          _stats.add(msg.stats!);
        } else {
          _events.add(msg);
        }
        if (msg.type == DeviceEventType.disconnected ||
            msg.type == DeviceEventType.connectFailed) {
          _teardown();
        }
      }
    });
    try {
      _isolate = await Isolate.spawn(
        deviceIsolateMain,
        IsolateInit(
          mainSend: from.sendPort,
          adapterKind: adapterKind,
          dllPath: dllPath,
        ),
      );
      await ready.future.timeout(const Duration(seconds: 5));
    } catch (e) {
      _teardown();
      _events.add(DeviceEvent(
        DeviceEventType.connectFailed,
        reason: 'Не удалось запустить драйвер: $e',
      ));
    }
  }

  @override
  void sendCommandCode(int code) => _toIsolate?.send(DeviceCommand.command(code));

  @override
  void sendCommandName(String name) {
    final code = ut61eCommandCodes[name];
    if (code != null) sendCommandCode(code);
  }

  @override
  void setRawLogging(bool on) => _toIsolate?.send(DeviceCommand.raw(on));

  /// Остановка: изолят сам вернёт auto при активной фиксации и закроет HID.
  @override
  Future<void> disconnect({Duration timeout = const Duration(seconds: 5)}) async {
    final to = _toIsolate;
    if (to == null) {
      _teardown();
      return;
    }
    final done = _events.stream
        .firstWhere((e) => e.type == DeviceEventType.disconnected)
        .timeout(timeout, onTimeout: () => DeviceEvent(
              DeviceEventType.disconnected,
              reason: 'таймаут остановки',
            ));
    to.send(DeviceCommand.disconnect());
    await done;
    _teardown();
  }

  void _teardown() {
    _sub?.cancel();
    _sub = null;
    _fromIsolate?.close();
    _fromIsolate = null;
    _isolate?.kill(priority: Isolate.beforeNextEvent);
    _isolate = null;
    _toIsolate = null;
  }

  @override
  Future<void> dispose() async {
    if (_isolate != null) await disconnect();
    await _measurements.close();
    await _events.close();
    await _stats.close();
  }
}
