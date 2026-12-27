/// Таблицы протокола UT61E+ — перенос ut61e_driver.py 1:1.
/// Индексы, ключи и строки менять нельзя (правило 1 задания).
library;

import '../core/tuning.dart';

/// Таблица режимов: индекс = байт 0 payload.
/// 'DIDOE' — опечатка оригинальной прошивки/драйвера; сохранена 1:1
/// (решение Q6: поведение кода). Алиас 'DIODE' принимается на входе UI.
const List<String> ut61eModes = [
  'ACV', 'ACmV', 'DCV', 'DCmV', 'Hz', '%', 'OHM', 'CONT', 'DIDOE', 'CAP',
  'C', 'F', 'DCuA', 'ACuA', 'DCmA', 'ACmA', 'DCA', 'ACA', 'HFE', 'Live',
  'NCV', 'LozV', 'ACA', 'DCA', 'LPF', 'AC/DC', 'LPF', 'AC+DC', 'LPF',
  'AC+DC2', 'INRUSH',
];

/// Единицы по режиму и диапазону (байт 1 как ASCII-символ '0'..'7').
/// Ключ 'DIDOE' — как в _UNITS оригинала.
const Map<String, Map<String, String>> ut61eUnits = {
  '%': {'0': '%'},
  'AC+DC': {'1': 'A'},
  'AC+DC2': {'1': 'A'},
  'AC/DC': {'0': 'V', '1': 'V', '2': 'V', '3': 'V'},
  'ACA': {'1': 'A'},
  'ACV': {'0': 'V', '1': 'V', '2': 'V', '3': 'V'},
  'ACmA': {'0': 'mA', '1': 'mA'},
  'ACmV': {'0': 'mV'},
  'ACuA': {'0': 'uA', '1': 'uA'},
  'CAP': {
    '0': 'nF', '1': 'nF', '2': 'uF', '3': 'uF', '4': 'uF',
    '5': 'mF', '6': 'mF', '7': 'mF',
  },
  'CONT': {'0': 'Ω'},
  'DCA': {'1': 'A'},
  'DCV': {'0': 'V', '1': 'V', '2': 'V', '3': 'V'},
  'DCmA': {'0': 'mA', '1': 'mA'},
  'DCmV': {'0': 'mV'},
  'DCuA': {'0': 'uA', '1': 'uA'},
  'DIDOE': {'0': 'V'},
  'Hz': {
    '0': 'Hz', '1': 'Hz', '2': 'kHz', '3': 'kHz', '4': 'kHz',
    '5': 'MHz', '6': 'MHz', '7': 'MHz',
  },
  'LPF': {'0': 'V', '1': 'V', '2': 'V', '3': 'V'},
  'LozV': {'0': 'V', '1': 'V', '2': 'V', '3': 'V'},
  'OHM': {
    '0': 'Ω', '1': 'kΩ', '2': 'kΩ', '3': 'kΩ',
    '4': 'MΩ', '5': 'MΩ', '6': 'MΩ',
  },
  'C': {'0': '°C', '1': '°C'},
  'F': {'0': '°F', '1': '°F'},
  'HFE': {'0': 'B'},
  'NCV': {'0': 'NCV'},
};

/// Строки перегрузки (Measurement._OVERLOAD).
const Set<String> ut61eOverloadStrings = {
  '.OL', 'O.L', 'OL.', 'OL', '-.OL', '-O.L', '-OL.', '-OL',
};

/// Уровни NCV (Measurement._NCV + switch).
const Map<String, int> ut61eNcvLevels = {
  'EF': 0, '-': 1, '--': 2, '---': 3, '----': 4, '-----': 5,
};

/// Приставки единиц (Measurement._EXPONENTS).
const Map<String, int> ut61eExponents = {'M': 6, 'k': 3, 'm': -3, 'u': -6, 'n': -9};

/// Род тока ТОЛЬКО по имени режима (промт §5.6, грабля §12.2:
/// бит b[13]&8 не различает AC/DC на прошивке UT61E+).
String? ut61eAcDc(String mode) {
  final m = mode.toUpperCase();
  if (m == 'AC/DC' || m == 'AC+DC' || m == 'AC+DC2') return 'AC+DC';
  if (m.startsWith('AC')) return 'AC';
  if (m.startsWith('DC')) return 'DC';
  return null;
}

/// Коды команд (ut61e_driver.py CMD_CODES, проверены на приборе).
const Map<String, int> ut61eCommandCodes = {
  'min_max': 65,
  'not_min_max': 66,
  'range': 70,
  'auto': 71,
  'rel': 72,
  'select2': 73,
  'hold': 74,
  'lamp': 75,
  'select1': 76,
  'p_min_max': 77,
  'not_peak': 78,
};

/// Запрос показания: AB CD 03 5E 01 D9 (sum = 0x5E + 379 = 0x01D9).
const List<int> ut61eGetDataCommand = [0xAB, 0xCD, 0x03, 0x5E, 0x01, 0xD9];

/// Запрос имени: AB CD 03 5F 01 DA (sum = 0x5F + 379 = 0x01DA).
const List<int> ut61eGetNameCommand = [0xAB, 0xCD, 0x03, 0x5F, 0x01, 0xDA];

/// Сборка пакета команды: sum = code + 379 (правило 1: не изобретать).
List<int> buildCommandPacket(int code) {
  final s = code + commandSumBase;
  return [0xAB, 0xCD, 0x03, code & 0xFF, (s >> 8) & 0xFF, s & 0xFF];
}
