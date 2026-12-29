/// Обрамление HID-отчётов для Android USB Host (probe v0.4.0).
///
/// На Windows hidapi сам добавляет/снимает байт report ID: буфер записи
/// WCH начинается с 0x00, который hidapi снимает, если устройство не
/// использует нумерованные отчёты. На Android мы работаем с СЫРЫМИ
/// отчётами по дескриптору устройства, поэтому:
/// - WCH CH9329 (отчёты 64 байта, без нумерации): wire-отчёт =
///   [len, ...cmd] + нули до 64 — БЕЗ ведущего 0x00. Полезная нагрузка
///   UART (AB CD 03 ... sum) не меняется (правило 1).
/// - CP2110: Windows-код пишет [len, ...cmd], и hidapi трактует первый
///   байт как report ID. На Android это control-передача SET_REPORT
///   (Output) с reportId = len и данными = cmd.
///
/// ВНИМАНИЕ: соответствие обрамления проверяется на живом устройстве
/// (правило 5: не угадывать). WCH — подтверждённый кабель пользователя;
/// CP2110 на Android — экспериментально, требует полевой проверки.
library;

import 'dart:typed_data';

import '../core/tuning.dart';

/// Сырой 64-байтовый отчёт WCH для interrupt OUT / SET_REPORT(Output).
Uint8List buildWchAndroidReport(List<int> cmd) {
  final out = Uint8List(hidReportSize);
  out[0] = cmd.length;
  out.setRange(1, 1 + cmd.length, cmd);
  return out;
}

/// Output-отчёт CP2110: reportId = длина команды (как трактует hidapi
/// на Windows), данные — сама команда без ведущего байта длины.
({int reportId, Uint8List data}) buildCp2110AndroidOutput(List<int> cmd) =>
    (reportId: cmd.length, data: Uint8List.fromList(cmd));
