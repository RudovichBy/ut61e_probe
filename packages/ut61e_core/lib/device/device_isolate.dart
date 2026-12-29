/// Windows-изолят драйвера: hidapi FFI синхронен, поэтому цикл опроса
/// (DeviceLoop) живёт в отдельном изоляте и не блокирует UI.
/// На Android цикл запускается в главном изоляте (асинхронный канал).
library;

import 'dart:isolate';

import '../transport/adapters.dart';
import '../transport/hid_ffi.dart';
import 'device_loop.dart';
import 'device_messages.dart';

Future<void> deviceIsolateMain(IsolateInit init) async {
  final main = init.mainSend;
  final inbox = ReceivePort();
  // Первым сообщением отдаём свой SendPort для команд.
  main.send(inbox.sendPort);

  HidApi? api;
  Ut61eAdapter? adapter;
  try {
    api = HidApi.load(explicitPath: init.dllPath);
    adapter = detectAdapter(api, kind: init.adapterKind);
  } catch (e) {
    main.send(DeviceEvent(DeviceEventType.connectFailed, reason: '$e'));
    inbox.close();
    return;
  }
  if (adapter == null) {
    main.send(DeviceEvent(
      DeviceEventType.connectFailed,
      reason: 'Адаптер не найден (WCH / CP2110)',
      hidDevices: enumerateAllHid(api),
    ));
    inbox.close();
    return;
  }

  final loop = DeviceLoop(
    adapter: adapter,
    emit: main.send,
    commands: inbox.where((m) => m is DeviceCommand).cast<DeviceCommand>(),
  );
  await loop.run();
  inbox.close();
}
