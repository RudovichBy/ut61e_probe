/// Android-сторона драйвера: DeviceLoop в главном изоляте.
/// В отличие от Windows (синхронный hidapi FFI в отдельном изоляте),
/// USB Host-канал асинхронен и не блокирует UI — отдельный изолят не нужен.
/// Поведение цикла то же самое (общий DeviceLoop, правила 1–2).
library;

import 'dart:async';

import 'package:ut61e_core/ut61e_core.dart';

import '../transport/usb_host_android.dart';

class AndroidDeviceService implements DeviceController {
  final _channel = UsbHostChannel();

  final _measurements = StreamController<Measurement>.broadcast();
  final _events = StreamController<DeviceEvent>.broadcast();
  final _stats = StreamController<ParserStats>.broadcast();

  StreamController<DeviceCommand>? _cmds;
  StreamSubscription<Map<String, Object?>>? _usbEvents;
  Future<void>? _loopDone;

  @override
  Stream<Measurement> get measurements => _measurements.stream;
  @override
  Stream<DeviceEvent> get events => _events.stream;
  @override
  Stream<ParserStats> get stats => _stats.stream;

  @override
  bool get isRunning => _loopDone != null;

  @override
  Future<void> connect({String adapterKind = 'auto'}) async {
    if (isRunning) return;
    final cmds = StreamController<DeviceCommand>();
    _cmds = cmds;

    UsbHostAdapter? adapter;
    try {
      adapter = await detectAndroidAdapter(_channel, kind: adapterKind);
    } catch (e) {
      _events.add(DeviceEvent(
        DeviceEventType.connectFailed,
        reason: 'USB Host недоступен: $e',
      ));
      await cmds.close();
      _cmds = null;
      return;
    }
    if (adapter == null) {
      List<HidDeviceInfo> list = const [];
      try {
        list = await _channel.enumerate();
      } catch (_) {}
      _events.add(DeviceEvent(
        DeviceEventType.connectFailed,
        reason: 'Адаптер не найден (WCH $wchVid:$wchPid / CP2110). '
            'Проверьте OTG-переходник и питание.',
        hidDevices: list,
      ));
      await cmds.close();
      _cmds = null;
      return;
    }
    // Мгновенный обрыв по системному событию USB_DETACHED.
    _usbEvents = _channel.events.listen((e) {
      final vid = e['vid'];
      final pid = e['pid'];
      if (vid is! int || pid is! int) return;
      switch (e['type']) {
        case 'detached':
          adapter!.onUsbDetached(vid, pid);
        case 'attached':
          adapter!.onUsbAttached(vid, pid);
      }
    });

    final loop = DeviceLoop(
      adapter: adapter,
      emit: _route,
      commands: cmds.stream,
    );
    _loopDone = loop.run().then((_) => _teardown());
  }

  void _route(Object msg) {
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
    }
  }

  @override
  void sendCommandCode(int code) => _cmds?.add(DeviceCommand.command(code));

  @override
  void sendCommandName(String name) {
    final code = ut61eCommandCodes[name];
    if (code != null) sendCommandCode(code);
  }

  @override
  void setRawLogging(bool on) => _cmds?.add(DeviceCommand.raw(on));

  @override
  Future<void> disconnect({Duration timeout = const Duration(seconds: 5)}) async {
    final cmds = _cmds;
    if (cmds == null) return;
    final done = _events.stream
        .firstWhere((e) => e.type == DeviceEventType.disconnected)
        .timeout(timeout, onTimeout: () => DeviceEvent(
              DeviceEventType.disconnected,
              reason: 'таймаут остановки',
            ));
    cmds.add(DeviceCommand.disconnect());
    await done;
    await _loopDone;
  }

  void _teardown() {
    _usbEvents?.cancel();
    _usbEvents = null;
    _cmds?.close();
    _cmds = null;
    _loopDone = null;
  }

  @override
  Future<void> dispose() async {
    if (isRunning) await disconnect();
    await _measurements.close();
    await _events.close();
    await _stats.close();
  }
}
