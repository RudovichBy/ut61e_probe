/// Android-транспорт: USB Host API через Kotlin-плагин (MethodChannel).
/// Реализует тот же Ut61eAdapter, что и Windows hidapi-адаптеры, поэтому
/// цикл опроса (DeviceLoop) и весь протокол остаются общими (правила 1–2).
///
/// Обрамирование отчётов — android_frames.dart (ядро). Соответствие
/// сырых отчётов дескриптору CH9329 проверяется на живом устройстве.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:ut61e_core/ut61e_core.dart';

/// Типизированная обёртка над каналом плагина.
class UsbHostChannel {
  static const _method = MethodChannel('ut61e/usb_host');
  static const _events = EventChannel('ut61e/usb_events');

  Stream<Map<String, Object?>> get events =>
      _events.receiveBroadcastStream().map((e) => Map<String, Object?>.from(e as Map));

  Future<List<HidDeviceInfo>> enumerate() async {
    final list = await _method.invokeMethod<List<dynamic>>('enumerate');
    return [
      for (final e in list ?? const [])
        HidDeviceInfo(
          path: (e as Map)['deviceName'] as String? ?? '',
          vid: e['vid'] as int,
          pid: e['pid'] as int,
          product: e['product'] as String? ?? '',
          manufacturer: e['manufacturer'] as String? ?? '',
          usagePage: 0,
          usage: 0,
          interfaceNumber: e['interfaceNumber'] as int? ?? -1,
        ),
    ];
  }

  /// Открытие с запросом разрешения USB внутри Kotlin (диалог системы).
  Future<({int handle, String deviceName})> open(int vid, int pid) async {
    final r = await _method.invokeMethod<Map<dynamic, dynamic>>(
      'open',
      {'vid': vid, 'pid': pid},
    );
    return (
      handle: r!['handle'] as int,
      deviceName: r['deviceName'] as String? ?? '',
    );
  }

  Future<void> write(
    int handle,
    Uint8List data, {
    int reportId = 0,
    bool useControl = false,
  }) async {
    await _method.invokeMethod<int>('write', {
      'handle': handle,
      'data': data,
      'reportId': reportId,
      'useControl': useControl,
    });
  }

  Future<Uint8List?> read(int handle, int timeoutMs) async {
    final r = await _method.invokeMethod<Uint8List?>('read', {
      'handle': handle,
      'timeoutMs': timeoutMs,
    });
    return r;
  }

  Future<void> feature(int handle, Uint8List data, {int reportId = 0}) async {
    await _method.invokeMethod<int>('feature', {
      'handle': handle,
      'data': data,
      'reportId': reportId,
    });
  }

  Future<void> close(int handle) async {
    await _method.invokeMethod<void>('close', {'handle': handle});
  }
}

/// Адаптер USB Host: WCH (основной, подтверждён) или CP2110 (экспериментально).
class UsbHostAdapter extends Ut61eAdapter {
  UsbHostAdapter({required this.kind, required this.channel});

  /// 'wch' | 'cp2110'
  final String kind;
  final UsbHostChannel channel;

  int? _handle;
  Timer? _presenceTimer;
  bool _presentCached = true;
  List<HidDeviceInfo> _enumCached = const [];

  bool get _isWch => kind == 'wch';

  @override
  int get vid => _isWch ? wchVid : cp2110Vid;
  @override
  int get pid => _isWch ? wchPid : cp2110Pid;
  @override
  bool get isOpen => _handle != null;
  @override
  int get pollDelayMs => _isWch ? wchPollDelayMs : cp2110PollDelayMs;
  @override
  int get errorDelayMs =>
      _isWch ? wchLoopErrorDelayMs : cp2110LoopErrorDelayMs;
  @override
  String get protocolName => _isWch ? 'WCH HID (OTG)' : 'CP2110 (OTG)';

  /// Присутствие — из кэша: enumerate асинхронен, watchdog синхронен.
  /// Кэш обновляется таймером и событиями attach/detach плагина.
  @override
  bool isPresent() => _presentCached;

  @override
  List<HidDeviceInfo> enumerateAll() => _enumCached;

  /// Событие USB_DETACHED от плагина — мгновенный обрыв (без ожидания watchdog).
  void onUsbDetached(int vid, int pid) {
    if (vid == this.vid && pid == this.pid) {
      _presentCached = false;
      markFatal('устройство исчезло из системы (USB отключён)');
    }
  }

  void onUsbAttached(int vid, int pid) {
    if (vid == this.vid && pid == this.pid) _presentCached = true;
  }

  Future<void> _refreshPresence() async {
    try {
      _enumCached = await channel.enumerate();
      _presentCached = _enumCached.any((d) => d.vid == vid && d.pid == pid);
    } catch (_) {
      // Сбой канала — не доказательство исчезновения устройства.
    }
  }

  @override
  Future<bool> connect() async {
    try {
      _enumCached = await channel.enumerate();
      if (!_enumCached.any((d) => d.vid == vid && d.pid == pid)) return false;
      final r = await channel.open(vid, pid);
      _handle = r.handle;
      openedPath = r.deviceName;
      lastReportAt = DateTime.now();
      _presentCached = true;
      _presenceTimer = Timer.periodic(
        const Duration(milliseconds: presenceCheckPeriodMs),
        (_) => unawaited(_refreshPresence()),
      );
      if (_isWch) {
        // Как в Windows-коде: три feature report в try/ignore (решение Q6).
        try {
          await channel.feature(_handle!, Uint8List.fromList(cp2110UartEnable));
          await channel.feature(_handle!, Uint8List.fromList(cp2110UartConfig));
          await channel.feature(_handle!, Uint8List.fromList(cp2110FifoReset));
        } catch (_) {}
      } else {
        // CP2110: три feature report обязательны + проба get_data (код 1:1).
        await channel.feature(_handle!, Uint8List.fromList(cp2110UartEnable));
        await channel.feature(_handle!, Uint8List.fromList(cp2110UartConfig));
        await channel.feature(_handle!, Uint8List.fromList(cp2110FifoReset));
        await writeCommand(ut61eGetDataCommand);
        final resp = await channel.read(_handle!, cp2110ProbeTimeoutMs);
        if (resp == null || resp.isEmpty) {
          await close();
          return false;
        }
      }
      return true;
    } on PlatformException {
      return false;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> writeCommand(List<int> cmd) async {
    final h = _handle;
    if (h == null) return;
    try {
      if (_isWch) {
        await channel.write(h, buildWchAndroidReport(cmd));
      } else {
        final f = buildCp2110AndroidOutput(cmd);
        await channel.write(h, f.data, reportId: f.reportId, useControl: true);
      }
    } on PlatformException {
      markFatal('обрыв связи (ошибка USB при записи)');
    } catch (_) {}
  }

  @override
  Future<Uint8List?> readResponse({int timeoutMs = readResponseTimeoutMs}) async {
    final h = _handle;
    if (h == null) return null;
    final deadline = DateTime.now().add(Duration(milliseconds: timeoutMs));
    while (DateTime.now().isBefore(deadline)) {
      final pkt = parser.extract();
      if (pkt != null) return pkt;
      Uint8List? data;
      try {
        data = await channel.read(h, androidReadChunkTimeoutMs);
      } on PlatformException {
        markFatal('обрыв связи (ошибка USB при чтении)');
        return null;
      } catch (_) {
        return null;
      }
      if (data != null && data.isNotEmpty) {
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
    _presenceTimer?.cancel();
    _presenceTimer = null;
    parser.reset();
    final h = _handle;
    _handle = null;
    if (h != null) {
      try {
        await channel.close(h);
      } catch (_) {}
    }
  }
}

/// Автоопределение на Android: сначала WCH, потом CP2110 (как в оригинале).
Future<UsbHostAdapter?> detectAndroidAdapter(UsbHostChannel channel,
    {String kind = 'auto'}) async {
  if (kind == 'wch') return UsbHostAdapter(kind: 'wch', channel: channel);
  if (kind == 'cp2110') return UsbHostAdapter(kind: 'cp2110', channel: channel);
  final list = await channel.enumerate();
  if (list.any((d) => d.vid == wchVid && d.pid == wchPid)) {
    return UsbHostAdapter(kind: 'wch', channel: channel);
  }
  if (list.any((d) => d.vid == cp2110Vid && d.pid == cp2110Pid)) {
    return UsbHostAdapter(kind: 'cp2110', channel: channel);
  }
  return null;
}
