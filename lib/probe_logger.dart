import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:ut61e_core/ut61e_core.dart';

/// Журнал проверки: JSONL рядом с exe (Windows) или в каталоге документов
/// приложения (Android, probe v0.4.0). Fallback — системный temp.
/// Весь файловый I/O — в главном изоляте (промт §3, грабля §12.5).
class ProbeLogger {
  File? _file;
  IOSink? _sink;
  final StringBuffer _buf = StringBuffer();
  Timer? _flushTimer;

  String? get path => _file?.path;

  Future<void> start() async {
    if (_file != null) return;
    final ts = DateTime.now();
    final name = 'probe_log_'
        '${ts.year}${_p(ts.month)}${_p(ts.day)}_'
        '${_p(ts.hour)}${_p(ts.minute)}${_p(ts.second)}.jsonl';
    File f;
    try {
      final Directory dir;
      if (Platform.isAndroid) {
        // Рядом с exe на Android писать нельзя — каталог документов приложения.
        dir = await getApplicationDocumentsDirectory();
      } else {
        dir = File(Platform.resolvedExecutable).parent;
      }
      f = File('${dir.path}${Platform.pathSeparator}$name');
      f.createSync();
    } catch (_) {
      f = File('${Directory.systemTemp.path}${Platform.pathSeparator}$name');
    }
    _file = f;
    _sink = f.openWrite(mode: FileMode.append);
    _flushTimer = Timer.periodic(const Duration(seconds: 1), (_) => _flush());
    rec({'type': 'session_start', 'exe': Platform.resolvedExecutable});
  }

  void rec(Map<String, Object?> m) {
    m['ts'] = DateTime.now().toIso8601String();
    _buf.writeln(jsonEncode(m));
  }

  void measurement(Measurement m) {
    rec({
      'type': 'm',
      'seq': m.seq,
      'mode': m.mode,
      'range': m.rangeChar,
      'display': m.display,
      'unit': m.displayUnit,
      // NaN не сериализуется в JSON — перегрузка строкой 'OL'.
      'value': m.isOverload ? 'OL' : m.baseValue,
      'overload': m.isOverload,
      'ncv': m.ncvLevel,
      'auto': m.isAutoRange,
      'ac_dc': m.acDc,
      'hold': m.isHold,
      'rel': m.isRel,
      'min': m.isMin,
      'max': m.isMax,
      'peak_max': m.isPeakMax,
      'peak_min': m.isPeakMin,
      'bat': m.hasBatteryWarning,
      'hv': m.hasHvWarning,
      'progress': m.progress,
      'payload': hexOf(m.raw),
    });
  }

  void raw(String hex) => rec({'type': 'raw', 'hex': hex});

  void event(String name, [Map<String, Object?> extra = const {}]) =>
      rec({'type': 'event', 'name': name, ...extra});

  void stats(ParserStats s) => rec({
        'type': 'stats',
        'packets_ok': s.packetsOk,
        'checksum_errors': s.checksumErrors,
        'resync_discards': s.resyncDiscards,
        'bytes_fed': s.bytesFed,
        'hid_reads': s.hidReads,
        'measurements': s.measurementsEmitted,
      });

  void _flush() {
    final sink = _sink;
    if (sink == null || _buf.isEmpty) return;
    sink.write(_buf.toString());
    _buf.clear();
    unawaited(sink.flush());
  }

  /// Экспорт копии журнала в выбранный пользователем файл.
  Future<void> exportTo(String destPath) async {
    _flush();
    await _sink?.flush();
    final f = _file;
    if (f == null) throw StateError('журнал не открыт');
    await f.copy(destPath);
  }

  Future<void> stop() async {
    _flushTimer?.cancel();
    _flushTimer = null;
    _flush();
    await _sink?.flush();
    await _sink?.close();
    _sink = null;
    _file = null;
  }

  static String _p(int n) => n.toString().padLeft(2, '0');
}
