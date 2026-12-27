import 'package:ut61e_core/ut61e_core.dart';

/// Чек-лист режимов: отметка ставится автоматически, когда прибор реально
/// сообщил режим и корректный пакет разобран.
class ModeCheck {
  ModeCheck(this.mode, this.label);
  final String mode;
  final String label;
  bool detected = false;
  DateTime? firstSeen;
  String sample = '';
}

List<ModeCheck> buildModeChecklist() => [
      ModeCheck('DCV', 'DC V — постоянное напряжение'),
      ModeCheck('DCmV', 'DC mV'),
      ModeCheck('ACV', 'AC V — переменное напряжение'),
      ModeCheck('ACmV', 'AC mV'),
      ModeCheck('OHM', 'Ω — сопротивление'),
      ModeCheck('CONT', 'Прозвонка'),
      ModeCheck('DIDOE', 'Диод (в протоколе DIDOE)'),
      ModeCheck('CAP', 'Ёмкость'),
      ModeCheck('Hz', 'Частота / скважность'),
      ModeCheck('%', 'Скважность %'),
      // Температуры (C/F) в данной модели нет, Live/LoZ не нужны —
      // исключены из чек-листа по решению пользователя 2026-12-27.
      ModeCheck('DCuA', 'DC µA'),
      ModeCheck('DCmA', 'DC mA'),
      ModeCheck('DCA', 'DC A'),
      ModeCheck('ACuA', 'AC µA'),
      ModeCheck('ACmA', 'AC mA'),
      ModeCheck('ACA', 'AC A'),
      ModeCheck('HFE', 'hFE транзистора'),
      ModeCheck('NCV', 'NCV — бесконтактный поиск'),
    ];

enum CheckStatus { pending, running, manualWait, pass, fail }

/// Фаза проверки команды: отправить код, дождаться предиката на измерении.
class CheckPhase {
  CheckPhase(this.code, this.label, this.predicate);
  final int code;
  final String label;
  final bool Function(Measurement m) predicate;
}

/// Проверка команды управления прибором (промт §4.7, §13.2 #4/19).
/// Эффект наступает через ~0.3–0.6 с; ждём до commandEffectWaitMs.
class CommandCheck {
  CommandCheck({
    required this.id,
    required this.title,
    required this.phases,
    this.manual = false,
    this.note = '',
    this.supportedModes,
    this.requiresValue = false,
  });

  final String id;
  final String title;
  final List<CheckPhase> phases;

  /// lamp: флага в пакете нет — подтверждается визуально оператором.
  final bool manual;
  final String note;

  /// Режимы, в которых прибор выполняет команду (null — без ограничения).
  /// PEAK: мануал UT61E/UT61E+ — «under voltage and current measurement
  /// mode»; в OHM прибор команду игнорирует (подтверждено логом 2026-12-27).
  final List<String>? supportedModes;

  /// Команде нужно реальное показание, не OL (REL хранит эталон от
  /// текущего значения — при OL эталона нет).
  final bool requiresValue;

  CheckStatus status = CheckStatus.pending;
  int phaseIndex = 0;
  DateTime deadline = DateTime.fromMillisecondsSinceEpoch(0);
  String detail = '';

  void reset() {
    status = CheckStatus.pending;
    phaseIndex = 0;
    detail = '';
  }
}

/// Контекстное ограничение перед отправкой команды.
/// Возвращает null, если проверку можно запускать, иначе — подсказку
/// оператору. Основано на фактах: лог 2026-12-27 (REL/PEAK в OHM+OL
/// игнорируются прибором) и мануал UT61E+ (PEAK — только V/A).
String? commandContextBlock(CommandCheck c, Measurement? latest) {
  if (latest == null) return 'Нет данных — подключите прибор';
  final modes = c.supportedModes;
  if (modes != null && !modes.contains(latest.mode)) {
    return 'Режим ${latest.mode} не поддерживает команду — '
        'переключите, например, в DCV';
  }
  if (c.requiresValue && latest.isOverload) {
    return 'Нужно реальное показание (не OL) — прикоснитесь щупами к цепи';
  }
  return null;
}

List<CommandCheck> buildCommandChecks() {
  const c = ut61eCommandCodes;
  return [
    CommandCheck(
      id: 'hold',
      title: 'HOLD — заморозка показания',
      phases: [
        CheckPhase(c['hold']!, 'hold=true', (m) => m.isHold),
        CheckPhase(c['hold']!, 'hold=false', (m) => !m.isHold),
      ],
    ),
    CommandCheck(
      id: 'rel',
      title: 'REL — относительные измерения',
      note: 'нужно реальное показание (не OL): эталон берётся от текущего значения',
      requiresValue: true,
      phases: [
        CheckPhase(c['rel']!, 'rel=true', (m) => m.isRel),
        CheckPhase(c['rel']!, 'rel=false', (m) => !m.isRel),
      ],
    ),
    CommandCheck(
      id: 'range_auto',
      title: 'RANGE/AUTO — фиксация диапазона',
      note: 'range фиксирует ТЕКУЩИЙ диапазон (не циклический), auto возвращает AUTO',
      phases: [
        CheckPhase(c['range']!, 'MANUAL', (m) => !m.isAutoRange),
        CheckPhase(c['auto']!, 'AUTO', (m) => m.isAutoRange),
      ],
    ),
    CommandCheck(
      id: 'minmax',
      title: 'MIN/MAX — аппаратный захват',
      note: 'флаги MIN/MAX могут появиться только при изменении сигнала',
      phases: [
        CheckPhase(c['min_max']!, 'min|max', (m) => m.isMin || m.isMax),
        CheckPhase(c['not_min_max']!, 'сброшено', (m) => !m.isMin && !m.isMax),
      ],
    ),
    CommandCheck(
      id: 'peak',
      title: 'PEAK — пиковый захват',
      note: 'мануал: только режимы напряжения/тока; в OHM прибор игнорирует',
      supportedModes: const [
        'ACV', 'DCV', 'ACmV', 'DCmV', 'LPF', 'LozV', 'AC/DC', 'AC+DC', 'AC+DC2',
        'ACuA', 'DCuA', 'ACmA', 'DCmA', 'ACA', 'DCA',
      ],
      phases: [
        CheckPhase(c['p_min_max']!, 'peak', (m) => m.isPeakMax || m.isPeakMin),
        CheckPhase(c['not_peak']!, 'сброшено', (m) => !m.isPeakMax && !m.isPeakMin),
      ],
    ),
    CommandCheck(
      id: 'lamp',
      title: 'Подсветка дисплея',
      note: 'флага подсветки в пакете нет — подтвердите визуально',
      manual: true,
      phases: [CheckPhase(c['lamp']!, 'визуально', (_) => false)],
    ),
  ];
}
