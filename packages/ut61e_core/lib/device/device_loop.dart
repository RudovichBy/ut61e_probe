/// Единый цикл опроса прибора для всех платформ (probe v0.4.0).
/// Выделен из deviceIsolateMain без изменения поведения: очередь команд
/// сливается ПЕРЕД каждым get_data (промт §4.9), getName до цикла (§4.8),
/// watchdog обрыва (§4.10), возврат auto при активной фиксации (§6.6).
/// Windows запускает его в изоляте (синхронный FFI), Android — в главном
/// изоляте (асинхронный USB Host-канал не блокирует UI).
library;

import 'dart:async';
import 'dart:typed_data';

import '../core/tuning.dart';
import '../protocol/measurement.dart';
import '../protocol/ut61e_protocol.dart';
import '../transport/adapters.dart';
import 'device_messages.dart';
import 'link_watchdog.dart';

class DeviceLoop {
  DeviceLoop({
    required this.adapter,
    required this.emit,
    required this.commands,
  });

  final Ut61eAdapter adapter;

  /// Measurement | DeviceEvent наружу (в изолят — SendPort, в UI — стримы).
  final void Function(Object msg) emit;

  /// Команды из UI: command / disconnect / raw.
  final Stream<DeviceCommand> commands;

  Future<void> run() async {
    final pendingCommands = <int>[];
    var running = true;
    var rawOn = false;
    var seq = 0;
    var emitted = 0;
    var rangeActive = false;

    final cmdSub = commands.listen((msg) {
      switch (msg.kind) {
        case 'command':
          pendingCommands.add(msg.code);
        case 'disconnect':
          running = false;
        case 'raw':
          rawOn = msg.rawOn;
      }
    });

    adapter.onRawReport = (report) {
      if (rawOn) {
        emit(DeviceEvent(
          DeviceEventType.raw,
          rawHex: report
              .map((b) => b.toRadixString(16).padLeft(2, '0'))
              .join(' '),
        ));
      }
    };

    var connected = false;
    try {
      if (await adapter.connect()) {
        // getName строго до цикла опроса (промт §4.8).
        final name = await adapter.getName();
        emit(DeviceEvent(
          DeviceEventType.connected,
          protocolName: adapter.protocolName,
          deviceName: name,
        ));
        connected = true;
      } else {
        emit(DeviceEvent(
          DeviceEventType.connectFailed,
          reason: 'Не удалось открыть устройство ${adapter.protocolName}',
          hidDevices: adapter.enumerateAll(),
        ));
      }
    } catch (e) {
      emit(DeviceEvent(DeviceEventType.connectFailed, reason: '$e'));
    }
    if (!connected) {
      await cmdSub.cancel();
      return;
    }

    final pollDelay = adapter.pollDelayMs;
    final errorDelay = adapter.errorDelayMs;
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
            emit(m);
          } catch (e) {
            emit(DeviceEvent(DeviceEventType.error, reason: 'parse: $e'));
          }
        }

        final now = DateTime.now();
        if (now.difference(lastStats).inMilliseconds >= statsPublishPeriodMs) {
          lastStats = now;
          emit(DeviceEvent(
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
          emit(DeviceEvent(DeviceEventType.error, reason: 'loop: $e'));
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
    } catch (_) {}

    emit(DeviceEvent(
      DeviceEventType.disconnected,
      reason: adapter.fatal
          ? (adapter.fatalReason.isEmpty ? 'обрыв связи' : adapter.fatalReason)
          : 'остановлено',
    ));
    await cmdSub.cancel();
  }
}

/// Утилита для дампа пакета в hex (логи).
String hexOf(Uint8List b) =>
    b.map((x) => x.toRadixString(16).padLeft(2, '0')).join(' ');
