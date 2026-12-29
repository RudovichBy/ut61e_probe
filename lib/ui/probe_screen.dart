import 'dart:async';
import 'dart:collection';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:ut61e_core/ut61e_core.dart';

import '../checklist.dart';
import '../device/android_device_service.dart';
import '../probe_logger.dart';
import 'probe_app.dart';
import 'strip_chart.dart';

enum _Conn { disconnected, connecting, connected }

class ProbeScreen extends StatefulWidget {
  const ProbeScreen({super.key});

  @override
  State<ProbeScreen> createState() => _ProbeScreenState();
}

class _ProbeScreenState extends State<ProbeScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  // Android: USB Host-канал в главном изоляте; Windows: изолят + hidapi FFI.
  // Интерфейс один (DeviceController), экран не знает о платформе.
  final DeviceController _service =
      Platform.isAndroid ? AndroidDeviceService() : DeviceService();
  final _logger = ProbeLogger();

  // Диагностика вынесена в отдельную вкладку (решение пользователя
  // 2026-12-28): основная вкладка — значение, график, журнал.
  late final TabController _tabs = TabController(length: 2, vsync: this);
  bool _bottomOpen = true;

  _Conn _conn = _Conn.disconnected;
  String _adapterName = '';
  String? _deviceName;
  String _failReason = '';
  List<HidDeviceInfo> _hidList = const [];

  Measurement? _latest;
  final List<Measurement> _pending = [];
  final List<double> _points = [];
  final List<int> _intervals = [];
  DateTime? _lastAt;
  DateTime? _sessionStart;
  int _total = 0;
  int _modeChanges = 0;
  ParserStats? _stats;

  final List<ModeCheck> _modes = buildModeChecklist();
  final List<CommandCheck> _checks = buildCommandChecks();
  CommandCheck? _active;

  final ListQueue<String> _tail = ListQueue();
  bool _rawOn = false;

  Timer? _batch;
  final List<StreamSubscription<dynamic>> _subs = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _subs.add(_service.measurements.listen(_pending.add));
    _subs.add(_service.events.listen(_onEvent));
    _subs.add(_service.stats.listen((s) {
      _stats = s;
      _logger.stats(s);
    }));
    // Батчинг UI 100 мс (промт §11.3): rebuild не на каждое измерение.
    _batch = Timer.periodic(
      const Duration(milliseconds: uiBatchPeriodMs),
      (_) => _drain(),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Android: в фоне USB-опрос останавливаем (система может отнять
    // устройство); возврат — вручную кнопкой «Подключить».
    if (Platform.isAndroid &&
        state == AppLifecycleState.paused &&
        _conn == _Conn.connected) {
      _logger.event('lifecycle_pause');
      unawaited(_disconnect());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _batch?.cancel();
    _tabs.dispose();
    for (final s in _subs) {
      s.cancel();
    }
    unawaited(_service.dispose());
    unawaited(_logger.stop());
    super.dispose();
  }

  // --- Подключение ---

  Future<void> _connect() async {
    setState(() {
      _conn = _Conn.connecting;
      _failReason = '';
    });
    await _logger.start();
    _logger.event('connect_attempt');
    _tailLine('подключение…');
    await _service.connect();
  }

  Future<void> _disconnect() async {
    _logger.event('disconnect_request');
    await _service.disconnect();
  }

  void _onEvent(DeviceEvent e) {
    if (!mounted) return;
    switch (e.type) {
      case DeviceEventType.connected:
        setState(() {
          _conn = _Conn.connected;
          _adapterName = e.protocolName;
          _deviceName = e.deviceName;
          _sessionStart = DateTime.now();
          // Метрики — на текущее подключение, без хвостов прошлой сессии.
          _total = 0;
          _modeChanges = 0;
          _points.clear();
          _intervals.clear();
          _lastAt = null;
        });
        _logger.event('connected', {
          'adapter': e.protocolName,
          'name': e.deviceName,
        });
        _tailLine('подключено: ${e.protocolName} · ${e.deviceName ?? 'имя не сообщено'}');
      case DeviceEventType.connectFailed:
        setState(() {
          _conn = _Conn.disconnected;
          _failReason = e.reason;
          _hidList = e.hidDevices;
        });
        _logger.event('connect_failed', {'reason': e.reason});
        _tailLine('ошибка: ${e.reason}');
        _showFailDialog(e);
      case DeviceEventType.disconnected:
        setState(() {
          _conn = _Conn.disconnected;
          _lastAt = null;
          _intervals.clear();
          // Причина обрыва видна в шапке (watchdog/ошибка HID/стоп).
          _failReason = e.reason;
        });
        _failActive('устройство отключено');
        _logger.event('disconnected', {'reason': e.reason});
        _tailLine('отключено: ${e.reason}');
      case DeviceEventType.error:
        _logger.event('error', {'reason': e.reason});
        _tailLine('ошибка: ${e.reason}');
      case DeviceEventType.raw:
        if (_rawOn) {
          _logger.raw(e.rawHex);
          _tailLine('raw ${e.rawHex}');
        }
      case DeviceEventType.stats:
        break;
    }
  }

  void _showFailDialog(DeviceEvent e) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Не удалось подключиться'),
        content: SizedBox(
          width: 640,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(e.reason),
              const SizedBox(height: 12),
              const Text('Найденные HID-устройства (сообщите этот список):'),
              const SizedBox(height: 6),
              Flexible(
                child: SingleChildScrollView(
                  child: SelectableText(
                    _hidList.isEmpty
                        ? '(список пуст)'
                        : _hidList.map((d) => d.toString()).join('\n'),
                    style: const TextStyle(fontFamily: Lab.mono, fontSize: 11),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Закрыть'),
          ),
        ],
      ),
    );
  }

  // --- Обработка измерений (батч 100 мс) ---

  void _drain() {
    if (!mounted) return;
    _checkDeadline();
    if (_pending.isEmpty) return;
    final batch = List<Measurement>.of(_pending);
    _pending.clear();
    for (final m in batch) {
      final prev = _latest;
      if (prev != null && prev.mode != m.mode) {
        _modeChanges++;
        _logger.event('mode_change', {'from': prev.mode, 'to': m.mode});
        _tailLine('смена режима: ${prev.mode} → ${m.mode}');
        _points.clear();
        _intervals.clear();
        _failActive('смена режима прибора');
      }
      _latest = m;
      _total++;
      if (_lastAt != null) {
        _intervals.add(m.receivedAt.difference(_lastAt!).inMilliseconds);
        if (_intervals.length > 30) _intervals.removeAt(0);
      }
      _lastAt = m.receivedAt;
      _points.add(m.isOverload ? double.nan : m.baseValue);
      if (_points.length > stripChartPoints) {
        _points.removeRange(0, _points.length - stripChartPoints);
      }
      final item = _modes.where((x) => x.mode == m.mode).firstOrNull;
      if (item != null && !item.detected) {
        item.detected = true;
        item.firstSeen = m.receivedAt;
        item.sample = '${m.display} ${m.displayUnit}';
        _logger.event('mode_detected', {'mode': m.mode, 'sample': item.sample});
      }
      _evalCommand(m);
      _logger.measurement(m);
      _tailLine(
        '${_hms(m.receivedAt)}  ${m.mode}  ${m.display} ${m.displayUnit}'
        '${m.isOverload ? '  [OL]' : ''}',
      );
    }
    setState(() {});
  }

  // --- Проверка команд ---

  void _startCheck(CommandCheck c) {
    if (_conn != _Conn.connected || _active != null) return;
    // Контекстный гейт: прибор игнорирует команды в неподдерживаемых
    // режимах/при OL (лог 2026-12-27: REL/PEAK в OHM+OL без эффекта).
    final block = commandContextBlock(c, _latest);
    if (block != null) {
      setState(() {
        c.status = CheckStatus.pending;
        c.detail = block;
      });
      _snack(block);
      _logger.event('command_blocked', {'check': c.id, 'reason': block});
      return;
    }
    c.reset();
    c.status = CheckStatus.running;
    _active = c;
    _sendPhase(c);
    setState(() {});
  }

  void _sendPhase(CommandCheck c) {
    final ph = c.phases[c.phaseIndex];
    _service.sendCommandCode(ph.code);
    _logger.event('command_sent', {'check': c.id, 'code': ph.code, 'phase': c.phaseIndex});
    c.deadline = DateTime.now().add(
      const Duration(milliseconds: commandEffectWaitMs),
    );
    c.detail = 'ждём: ${ph.label}';
    if (c.manual) {
      c.status = CheckStatus.manualWait;
      c.detail = 'подтвердите визуально';
    }
  }

  void _evalCommand(Measurement m) {
    final c = _active;
    if (c == null || c.status != CheckStatus.running) return;
    final ph = c.phases[c.phaseIndex];
    if (ph.predicate(m)) {
      _logger.event('command_phase_ok', {'check': c.id, 'phase': c.phaseIndex});
      c.phaseIndex++;
      if (c.phaseIndex >= c.phases.length) {
        c.status = CheckStatus.pass;
        c.detail = 'OK';
        _active = null;
        _tailLine('команда ${c.id}: OK');
      } else {
        _sendPhase(c);
      }
    }
  }

  void _checkDeadline() {
    final c = _active;
    if (c == null || c.status != CheckStatus.running) return;
    if (DateTime.now().isAfter(c.deadline)) {
      final m = _latest;
      final ctx = m == null
          ? ''
          : ' · режим ${m.mode}${m.isOverload ? ', OL' : ''}';
      c.status = CheckStatus.fail;
      c.detail = 'нет эффекта: ${c.phases[c.phaseIndex].label} '
          '($commandEffectWaitMs мс)$ctx';
      _logger.event('command_timeout', {'check': c.id});
      _tailLine('команда ${c.id}: ${c.detail}');
      _active = null;
      setState(() {});
    }
  }

  void _failActive(String reason) {
    final c = _active;
    if (c == null) return;
    c.status = CheckStatus.fail;
    c.detail = reason;
    _active = null;
  }

  void _manualVerdict(CommandCheck c, bool ok) {
    c.status = ok ? CheckStatus.pass : CheckStatus.fail;
    c.detail = ok ? 'подтверждено оператором' : 'не сработало (визуально)';
    _logger.event('command_manual', {'check': c.id, 'ok': ok});
    _active = null;
    setState(() {});
  }

  // --- Журнал ---

  void _tailLine(String s) {
    _tail.addLast(s);
    while (_tail.length > 200) {
      _tail.removeFirst();
    }
  }

  Future<void> _exportLog() async {
    if (_logger.path == null) {
      _snack('Журнал ещё не открыт — сначала подключитесь');
      return;
    }
    final loc = await getSaveLocation(
      suggestedName: 'ut61e_probe_log.jsonl',
      acceptedTypeGroups: const [
        XTypeGroup(label: 'JSONL', extensions: ['jsonl', 'txt']),
      ],
    );
    if (loc == null) return;
    try {
      await _logger.exportTo(loc.path);
      _snack('Журнал сохранён: ${loc.path}');
    } catch (e) {
      _snack('Ошибка экспорта: $e');
    }
  }

  void _snack(String s) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  void _toggleRaw(bool on) {
    setState(() => _rawOn = on);
    _service.setRawLogging(on);
    _logger.event('raw_logging', {'on': on});
  }

  // --- Метрики ---

  double get _avgMs => _intervals.isEmpty
      ? 0
      : _intervals.reduce((a, b) => a + b) / _intervals.length;

  String get _hz => _avgMs <= 0 ? '—' : (1000 / _avgMs).toStringAsFixed(2);

  String get _elapsed {
    final s = _sessionStart;
    if (s == null || _conn != _Conn.connected) return '--:--';
    final d = DateTime.now().difference(s);
    return '${_p2(d.inMinutes)}:${_p2(d.inSeconds % 60)}';
  }

  static String _p2(int n) => n.toString().padLeft(2, '0');
  static String _hms(DateTime t) => '${_p2(t.hour)}:${_p2(t.minute)}:${_p2(t.second)}';

  // --- UI ---

  @override
  Widget build(BuildContext context) {
    final detected = _modes.where((m) => m.detected).length;
    // Телефон/узкое окно: одноколоночная прокручиваемая компоновка.
    final narrow = MediaQuery.sizeOf(context).width < 720;
    return Scaffold(
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _header(narrow),
            const SizedBox(height: 8),
            TabBar(
              controller: _tabs,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              labelColor: Lab.accent,
              unselectedLabelColor: Lab.muted,
              indicatorColor: Lab.accent,
              dividerColor: Lab.border,
              tabs: const [
                Tab(text: 'Прибор'),
                Tab(text: 'Диагностика'),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: TabBarView(
                controller: _tabs,
                children: [
                  _instrumentTab(narrow),
                  _diagnosticsTab(detected, narrow),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Файл журнала: ${_logger.path ?? '— (откроется при подключении)'}',
              style: const TextStyle(color: Lab.muted, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chartCard() {
    return LabCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const LabCaption('ПРИЁМ · baseValue · разрывы на OL'),
          const SizedBox(height: 8),
          Expanded(child: StripChart(values: _points)),
        ],
      ),
    );
  }

  /// Основная вкладка: крупное значение, график, сворачиваемый низ.
  /// На телефоне — прокручиваемая колонка с фиксированной высотой графика.
  Widget _instrumentTab(bool narrow) {
    if (narrow) {
      return SingleChildScrollView(
        child: Column(
          children: [
            _valueCard(),
            const SizedBox(height: 12),
            SizedBox(height: 240, child: _chartCard()),
            const SizedBox(height: 12),
            _bottomArea(true),
          ],
        ),
      );
    }
    return Column(
      children: [
        _valueCard(),
        const SizedBox(height: 12),
        Expanded(child: _chartCard()),
        const SizedBox(height: 12),
        _bottomArea(false),
      ],
    );
  }

  /// Вкладка диагностики: чек-лист режимов, проверка команд, экспорт лога.
  Widget _diagnosticsTab(int detected, bool narrow) {
    final head = <Widget>[
      const LabCaption('ПРОВЕРКА УСТРОЙСТВА'),
      if (!narrow) const Spacer(),
      const Text('Сырые HID', style: TextStyle(fontSize: 12, color: Lab.muted)),
      Switch(
        value: _rawOn,
        onChanged: _conn == _Conn.connected ? _toggleRaw : null,
      ),
      const SizedBox(width: 8),
      OutlinedButton.icon(
        onPressed: _exportLog,
        icon: const Icon(Icons.download, size: 16),
        label: const Text('Экспорт лога'),
      ),
    ];
    return Column(
      children: [
        narrow
            ? Wrap(spacing: 4, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: head)
            : Row(children: head),
        const SizedBox(height: 12),
        Expanded(
          child: narrow
              ? SingleChildScrollView(
                  child: Column(
                    children: [
                      SizedBox(height: 340, child: _checklistCard(detected)),
                      const SizedBox(height: 12),
                      SizedBox(height: 400, child: _commandsCard()),
                    ],
                  ),
                )
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: _checklistCard(detected)),
                    const SizedBox(width: 12),
                    Expanded(child: _commandsCard()),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _speedCard() => _metricCard('СКОРОСТЬ', [
        ('Приём', '$_hz Hz'),
        ('Интервал avg', _avgMs <= 0 ? '—' : '${_avgMs.toStringAsFixed(0)} мс'),
        ('min / max', _intervals.isEmpty
            ? '—'
            : '${_intervals.reduce(math.min)} / ${_intervals.reduce(math.max)} мс'),
        ('UI-батч', '$uiBatchPeriodMs мс'),
      ]);

  Widget _countersCard() => _metricCard('СЧЁТЧИКИ', [
        ('Пакетов OK', '${_stats?.packetsOk ?? 0}'),
        ('Ошибок суммы', '${_stats?.checksumErrors ?? 0}'),
        ('Ресинхронизаций', '${_stats?.resyncDiscards ?? 0}'),
        ('HID-чтений', '${_stats?.hidReads ?? 0}'),
      ]);

  Widget _sessionCard(int detected) => _metricCard('СЕССИЯ', [
        ('Измерений', '$_total'),
        ('Время', _elapsed),
        ('Смен режима', '$_modeChanges'),
        ('Режимов найдено', '$detected / ${_modes.length}'),
      ]);

  /// Журнал + метрики внизу; область сворачивается, освобождая график.
  /// На телефоне метрики переносятся карточками под журналом.
  Widget _bottomArea(bool narrow) {
    final detected = _modes.where((m) => m.detected).length;
    final metrics = <Widget>[
      _speedCard(),
      _countersCard(),
      _sessionCard(detected),
    ];
    return LabCard(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const LabCaption('ЖУРНАЛ И МЕТРИКИ'),
              const Spacer(),
              IconButton(
                tooltip: _bottomOpen ? 'Свернуть' : 'Развернуть',
                onPressed: () => setState(() => _bottomOpen = !_bottomOpen),
                icon: Icon(
                  _bottomOpen ? Icons.expand_more : Icons.expand_less,
                  size: 18,
                  color: Lab.muted,
                ),
                visualDensity: VisualDensity.compact,
              ),
            ],
          ),
          if (_bottomOpen) ...[
            const SizedBox(height: 6),
            if (narrow) ...[
              SizedBox(height: 150, child: _logCard()),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final m in metrics) SizedBox(width: 170, child: m),
                ],
              ),
            ] else
              SizedBox(
                height: 170,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(flex: 3, child: _logCard()),
                    const SizedBox(width: 12),
                    Expanded(child: metrics[0]),
                    const SizedBox(width: 12),
                    Expanded(child: metrics[1]),
                    const SizedBox(width: 12),
                    Expanded(child: metrics[2]),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _header(bool narrow) {
    final (label, color) = switch (_conn) {
      _Conn.disconnected => ('Отключено', Lab.muted),
      _Conn.connecting => ('Определение…', Lab.amber),
      _Conn.connected => ('Подключено ($_adapterName)', Lab.green),
    };
    final children = <Widget>[
      const Text(
        'UT61E+ Probe',
        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Lab.text),
      ),
      const SizedBox(width: 6),
      const Text('диагностика v0.4.0', style: TextStyle(color: Lab.muted, fontSize: 12)),
      const SizedBox(width: 14),
      LabStatusChip(label: label, color: color),
      if (_conn == _Conn.disconnected && _failReason.isNotEmpty) ...[
        const SizedBox(width: 8),
        if (narrow)
          SizedBox(
            width: 180,
            child: Text(
              _failReason,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Lab.red, fontSize: 11),
            ),
          )
        else
          Flexible(
            child: Text(
              _failReason,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Lab.red, fontSize: 11),
            ),
          ),
      ],
      if (_deviceName != null) ...[
        const SizedBox(width: 8),
        LabStatusChip(label: _deviceName!, color: Lab.accent),
      ],
      if (!narrow) const Spacer(),
      if (_conn == _Conn.connected)
        OutlinedButton.icon(
          onPressed: _disconnect,
          icon: const Icon(Icons.usb_off, size: 16),
          label: const Text('Отключить'),
        )
      else
        FilledButton.icon(
          onPressed: _conn == _Conn.connecting ? null : _connect,
          icon: const Icon(Icons.usb, size: 16),
          label: const Text('Подключить'),
        ),
    ];
    // На телефоне шапка переносится по строкам, иначе не помещается.
    return narrow
        ? Wrap(spacing: 4, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: children)
        : Row(children: children);
  }

  /// Крупное текущее значение на всю ширину (решение пользователя
  /// 2026-12-28: сделать больше для наглядности).
  Widget _valueCard() {
    final m = _latest;
    final valueColor = m == null
        ? Lab.muted
        : m.isOverload
            ? Lab.red
            : Lab.green;
    final flags = <String>[
      if (m?.isHold ?? false) 'HOLD',
      if (m?.isRel ?? false) 'REL',
      if (m?.isMin ?? false) 'MIN',
      if (m?.isMax ?? false) 'MAX',
      if (m?.isPeakMax ?? false) 'PEAK↑',
      if (m?.isPeakMin ?? false) 'PEAK↓',
      if (m?.hasBatteryWarning ?? false) 'БАТАРЕЯ',
      if (m?.hasHvWarning ?? false) 'HV',
    ];
    final progress = m?.progress ?? 0;
    final barMax = math.max(60, progress);
    return LabCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const LabCaption('ТЕКУЩЕЕ ЗНАЧЕНИЕ'),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        m == null ? '—' : (m.isOverload ? 'OL' : m.display),
                        style: TextStyle(
                          fontFamily: Lab.mono,
                          fontSize: 72,
                          height: 1.05,
                          fontWeight: FontWeight.w700,
                          color: valueColor,
                        ),
                      ),
                    ),
                    Text(
                      m == null
                          ? 'нет данных'
                          : '${m.mode} · ${m.displayUnit} · R${m.rangeChar} · '
                              '${m.isAutoRange ? 'AUTO' : 'MANUAL'}'
                              '${m.acDc != null ? ' · ${m.acDc}' : ''}',
                      style: const TextStyle(color: Lab.muted, fontSize: 13),
                    ),
                  ],
                ),
              ),
              if (flags.isNotEmpty)
                Flexible(
                  child: Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    alignment: WrapAlignment.end,
                    children: [
                      for (final f in flags)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: Lab.amber.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(f,
                              style: const TextStyle(color: Lab.amber, fontSize: 12, fontWeight: FontWeight.w700)),
                        ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const Text('Шкала: ', style: TextStyle(color: Lab.muted, fontSize: 11)),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: progress / barMax,
                    minHeight: 6,
                    backgroundColor: Lab.accentSoft,
                    color: Lab.accent,
                  ),
                ),
              ),
              Text(' $progress', style: const TextStyle(fontFamily: Lab.mono, fontSize: 11)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _metricCard(String caption, List<(String, String)> rows) {
    return LabCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LabCaption(caption),
          const SizedBox(height: 6),
          for (final (k, v) in rows)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(child: Text(k, style: const TextStyle(color: Lab.muted, fontSize: 11))),
                  Text(v, style: const TextStyle(fontFamily: Lab.mono, fontSize: 12, fontWeight: FontWeight.w600)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _checklistCard(int detected) {
    return LabCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const LabCaption('ЧЕК-ЛИСТ РЕЖИМОВ'),
              const Spacer(),
              Text('$detected / ${_modes.length}',
                  style: const TextStyle(fontFamily: Lab.mono, fontSize: 12, color: Lab.muted)),
              TextButton(
                onPressed: () {
                  setState(() {
                    for (final m in _modes) {
                      m.detected = false;
                      m.firstSeen = null;
                      m.sample = '';
                    }
                  });
                },
                child: const Text('Сброс'),
              ),
            ],
          ),
          const Text(
            'Переключайте режимы мультиметром — отметка ставится автоматически.',
            style: TextStyle(color: Lab.muted, fontSize: 11),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: ListView.builder(
              itemCount: _modes.length,
              itemBuilder: (ctx, i) {
                final m = _modes[i];
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    children: [
                      Icon(
                        m.detected ? Icons.check_circle : Icons.radio_button_unchecked,
                        size: 16,
                        color: m.detected ? Lab.green : Lab.border,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(m.label,
                            style: TextStyle(
                              fontSize: 12,
                              color: m.detected ? Lab.text : Lab.muted,
                            )),
                      ),
                      if (m.detected)
                        Text(
                          '${m.sample}  ${m.firstSeen != null ? _hms(m.firstSeen!) : ''}',
                          style: const TextStyle(fontFamily: Lab.mono, fontSize: 10, color: Lab.muted),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _commandsCard() {
    return LabCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const LabCaption('ПРОВЕРКА КОМАНД УПРАВЛЕНИЯ'),
          const Text(
            'Команды уходят через очередь в цикле опроса; эффект ~0.3–0.6 с.',
            style: TextStyle(color: Lab.muted, fontSize: 11),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: ListView(
              children: [
                for (final c in _checks) _commandRow(c),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _commandRow(CommandCheck c) {
    final (label, color) = switch (c.status) {
      CheckStatus.pending => (
          c.detail.isEmpty ? 'не проверено' : c.detail,
          c.detail.isEmpty ? Lab.muted : Lab.amber,
        ),
      CheckStatus.running => (c.detail, Lab.amber),
      CheckStatus.manualWait => (c.detail, Lab.amber),
      CheckStatus.pass => ('OK · ${c.detail}', Lab.green),
      CheckStatus.fail => ('ПРОВАЛ · ${c.detail}', Lab.red),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(c.title,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              ),
              if (c.status == CheckStatus.manualWait) ...[
                TextButton(
                  onPressed: () => _manualVerdict(c, true),
                  child: const Text('Подтвердить'),
                ),
                TextButton(
                  onPressed: () => _manualVerdict(c, false),
                  child: const Text('Не работает'),
                ),
              ] else
                TextButton(
                  onPressed: _conn == _Conn.connected && _active == null
                      ? () => _startCheck(c)
                      : null,
                  child: const Text('Проверить'),
                ),
            ],
          ),
          Text(label, style: TextStyle(fontSize: 11, color: color)),
          if (c.note.isNotEmpty)
            Text(c.note, style: const TextStyle(fontSize: 10, color: Lab.muted)),
        ],
      ),
    );
  }

  Widget _logCard() {
    final lines = _tail.toList().reversed.toList();
    return LabCard(
      padding: const EdgeInsets.all(10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const LabCaption('ЖУРНАЛ (последние 200 событий)'),
          const SizedBox(height: 4),
          Expanded(
            child: ListView.builder(
              reverse: true,
              itemCount: lines.length,
              itemBuilder: (ctx, i) => Text(
                lines[i],
                style: const TextStyle(fontFamily: Lab.mono, fontSize: 10.5, color: Lab.text),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
