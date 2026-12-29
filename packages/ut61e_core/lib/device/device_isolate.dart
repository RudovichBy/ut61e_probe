/// Изолят драйвера: цикл опроса, очередь команд, публикация измерений.
/// Команды из UI сливаются в цикле ПЕРЕД очередным get_data (промт §4.9) —
/// гонка «команда посреди чтения показания» исключена.
library;

import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import '../core/tuning.dart';
import '../protocol/measurement.dart';
import '../protocol/ut61e_protocol.dart';
import '../transport/adapters.dart';
import '../transport/hid_ffi.dart';
import 'device_messages.dart';
import 'link_watchdog.dart';

Future<void> deviceIsolateMain(IsolateInit init) async {
  final main = init.mainSend;
  final inbox = ReceivePort();
  final pendingCommands = <int>[];
  var running = true;
  var rawOn = false;
  var seq = 0;
  var emitted = 0;
  var rangeActive = false;

  inbox.listen((msg) {
    if (msg is DeviceCommand) {
      switch (msg.kind) {
        case 'command':
          pendingCommands.add(msg.code);
        case 'disconnect':
          running = false;
        case 'raw':
          rawOn = msg.rawOn;
      }
    }
  });
  // Первым сообщением отдаём свой SendPort для команд.
  main.send(inbox.sendPort);

  HidApi? api;
  Ut61eAdapter? adapter;
  try {
    api = HidApi.load(explicitPath: init.dllPath);
    adapter = detectAdapter(api, kind: init.adapterKind);
    if (adapter == null) {
      main.send(DeviceEvent(
        DeviceEventType.connectFailed,
        reason: 'Адаптер не найден (WCH $wchVid:$wchPid / CP2110)',
        hidDevices: enumerateAllHid(api),
      ));
      inbox.close();
      return;
    }
    adapter.onRawReport = (report) {
      if (rawOn) {
        main.send(DeviceEvent(
          DeviceEventType.raw,
          rawHex: report
              .map((b) => b.toRadixString(16).padLeft(2, '0'))
              .join(' '),
        ));
      }
    };
    if (!await adapter.connect()) {
      main.send(DeviceEvent(
        DeviceEventType.connectFailed,
        reason: 'Не удалось открыть устройство ${adapter.protocolName}',
        hidDevices: enumerateAllHid(api),
      ));
      inbox.close();
      return;
    }
    // getName строго до цикла опроса (промт §4.8).
    final name = await adapter.getName();
    main.send(DeviceEvent(
      DeviceEventType.connected,
      protocolName: adapter.protocolName,
      deviceName: name,
    ));
  } catch (e) {
    main.send(DeviceEvent(DeviceEventType.connectFailed, reason: '$e'));
    inbox.close();
    return;
  }

  final pollDelay = adapter is WchAdapter ? wchPollDelayMs : cp2110PollDelayMs;
  final errorDelay =
      adapter is WchAdapter ? wchLoopErrorDelayMs : cp2110LoopErrorDelayMs;
  var lastStats = DateTime.now();
  // Обрыв без ошибок HID: тишина в эфире или исчезновение устройства
  // из системы (промт §4.10, probe v0.3.0).
  final watchdog = LinkWatchdog(
    stallTimeout: const Duration(milliseconds: linkStallTimeoutMs),
    presencePeriod: const Duration(milliseconds: presenceCheckPeriodMs),
  );

  while (running) {
    try {
      // Слив очереди команд перед каждым get_data.
      while (pendingCommands.isNotEmpty && running) {
        final code = pendingCommands.removeAt(0);
        if (code == ut61eCommandCodes['range']) rangeActive = true;
        if (code == ut61eCommandCodes['auto']) rangeActive = false;
        await adapter.writeCommand(buildCommandPacket(code));
        await adapter.readResponse(timeoutMs: commandResponseTimeoutMs);
      }
      if (!running || adapter.fatal) break;

      await adapter.writeCommand(ut61eGetDataCommand);
      if (adapter.fatal) break; // ошибка записи — устройство исчезло
      final payload = await adapter.readResponse();
      if (adapter.fatal) break; // обрыв связи (ошибка чтения HID, §4.10)
      final linkIssue = watchdog.check(
        now: DateTime.now(),
        lastReportAt: adapter.lastReportAt,
        isPresent: adapter.isPresent,
      );
      if (linkIssue != null) {
        adapter.markFatal(linkIssue);
        break;
      }
      if (payload != null && running) {
        try {
          final m = Measurement.parse(
            payload,
            receivedAt: DateTime.now(),
            seq: ++seq,
          );
          emitted++;
          main.send(m);
        } catch (e) {
          main.send(DeviceEvent(DeviceEventType.error, reason: 'parse: $e'));
        }
      }

      final now = DateTime.now();
      if (now.difference(lastStats).inMilliseconds >= statsPublishPeriodMs) {
        lastStats = now;
        main.send(DeviceEvent(
          DeviceEventType.stats,
          stats: ParserStats(
            packetsOk: adapter.parser.packetsOk,
            checksumErrors: adapter.parser.checksumErrors,
            resyncDiscards: adapter.parser.resyncDiscards,
            bytesFed: adapter.parser.bytesFed,
            hidReads: adapter.hidReads,
            measurementsEmitted: emitted,
          ),
        ));
      }
      if (pollDelay > 0) {
        await Future<void>.delayed(Duration(milliseconds: pollDelay));
      }
    } catch (e) {
      if (running) {
        main.send(DeviceEvent(DeviceEventType.error, reason: 'loop: $e'));
      }
      await Future<void>.delayed(Duration(milliseconds: errorDelay));
    }
  }

  // Если диапазон был зафиксирован командой range — вернуть auto перед
  // закрытием и дать команде уйти (~450 мс, промт §6.6).
  try {
    if (rangeActive) {
      await adapter.writeCommand(
        buildCommandPacket(ut61eCommandCodes['auto']!),
      );
      await adapter.readResponse(timeoutMs: autoReleaseWaitMs);
      await Future<void>.delayed(
        const Duration(milliseconds: autoReleaseWaitMs),
      );
    }
    await adapter.close();
    api.exit();
  } catch (_) {}

  main.send(DeviceEvent(
    DeviceEventType.disconnected,
    reason: adapter.fatal
        ? (adapter.fatalReason.isEmpty ? 'обрыв связи' : adapter.fatalReason)
        : 'остановлено',
  ));
  inbox.close();
}

/// Утилита для дампа пакета в hex (логи).
String hexOf(Uint8List b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join(' ');
