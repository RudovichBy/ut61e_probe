/// Все числовые константы ядра — в одном файле (правило 3 задания).
/// Происхождение каждой константы указано в комментарии: раздел промта
/// либо файл/версия оригинала, где параметр появился.
library;

// --- Идентификаторы адаптеров ---
// ut61e_driver.py (WCH_VID/WCH_PID); подтверждено пользователем 2026-12-27:
// устройство Windows HID\VID_1A86&PID_E429\7&2f3caccc&1&0000.
const int wchVid = 0x1A86;
const int wchPid = 0xE429;
// ut61e_driver.py (CP2110_VID/CP2110_PID), оригинальный кабель UNI-T.
const int cp2110Vid = 0x10C4;
const int cp2110Pid = 0xEA80;

// --- Кадры HID ---
// Размер HID-отчёта: ut61e_driver.py, dev.read(64) / паддинг до 64.
const int hidReportSize = 64;
// Ведущий байт кадра WCH: ut61e_driver.py _write_command -> [0x00, len, ...].
// 0x00 — HID report ID, который требует hidapi на Windows (решение Q6: код 1:1).
const int wchReportIdPrefix = 0x00;

// --- Инициализация CP2110 (порядок важен, промт §4.2 / ut61e_driver.py) ---
const List<int> cp2110UartEnable = [0x41, 0x01];
// 0x2580 = 9600 baud в формате Silicon Labs; 8N1.
const List<int> cp2110UartConfig = [
  0x50, 0x00, 0x00, 0x25, 0x80, 0x00, 0x00, 0x03, 0x00, 0x00,
];
const List<int> cp2110FifoReset = [0x43, 0x02];
// Проба при подключении CP2110: ut61e_driver.py connect(), read(64, 1000 мс).
const int cp2110ProbeTimeoutMs = 1000;

// --- Тайминги цикла опроса (ut61e_driver.py, решение Q6: код 1:1) ---
// WCH: time.sleep(0.3) в _read_loop.
const int wchPollDelayMs = 300;
// CP2110: в _read_loop паузы нет (блокирующее чтение).
const int cp2110PollDelayMs = 0;
// WCH: при ошибке цикла time.sleep(1.0).
const int wchLoopErrorDelayMs = 1000;
// CP2110: при ошибке цикла time.sleep(0.1).
const int cp2110LoopErrorDelayMs = 100;
// Общий таймаут ожидания пакета: _wch_read/_cp_read timeout=2.0.
const int readResponseTimeoutMs = 2000;
// CP2110: dev.read(64, timeout_ms=200) в _cp_read.
const int cp2110ReadChunkTimeoutMs = 200;
// Android: блокирующее чтение interrupt IN кусками по 200 мс вместо
// неблокирующего poll+sleep (транспортная деталь; каденция цикла та же).
// probe v0.4.0, собственное решение.
const int androidReadChunkTimeoutMs = 200;
// WCH: time.sleep(0.01) при пустом неблокирующем чтении.
const int wchIdleSleepMs = 10;
// CP2110: time.sleep(0.005) при пустом чтении.
const int cp2110IdleSleepMs = 5;
// get_name: max_reads=2 в BaseDriver.get_name.
const int getNameMaxReads = 2;
// Таймаут поглощения ответа на команду: _process_commands -> _read_response().
const int commandResponseTimeoutMs = 2000;

// --- Watchdog обрыва связи (probe v0.3.0, промт §4.10) ---
// Полевой результат 2026-12-27: выдёргивание кабеля со стороны прибора
// НЕ даёт ошибок HID — USB-HID мост остаётся в системе, hid_read возвращает
// «нет данных» (0), а не ошибку (-1). Одного fatal по HidException мало.
// 4000 мс = два полных цикла readResponseTimeoutMs без единого HID-отчёта;
// нормальная каденция ~400 мс, HOLD/OL отчёты не прерывают — ложных
// срабатываний нет. Собственное решение probe (в оригинале баг §4.10).
const int linkStallTimeoutMs = 4000;
// Период проверки присутствия устройства через hid_enumerate: ловит
// исчезновение USB-устройства, даже если hidapi продолжает возвращать 0
// вместо ошибки. 1000 мс — как период публикации статистики.
const int presenceCheckPeriodMs = 1000;

// --- Буферизованный парсер (ut61e_driver.py _install_buffered_parser) ---
// Защита от разрастания: len(buf) > 4096 -> оставить хвост 2048.
const int parserBufTrimThreshold = 4096;
const int parserBufTrimKeep = 2048;
// Ложный заголовок: plen < 4 или total > 512 -> выбросить 2 байта.
const int parserMinPayloadLen = 4;
const int parserMaxPacketTotal = 512;
// Минимальная длина payload модели: Measurement.__init__, len(b) < 14.
const int measurementMinPayload = 14;

// --- Команды (ut61e_driver.py CMD_CODES / промт §4.7) ---
// sum = code + 379; проверено на реальном приборе.
const int commandSumBase = 379;

// --- Изолят / UI ---
// Период UI-батчинга: промт §3/§6.2 (100 мс).
const int uiBatchPeriodMs = 100;
// Период публикации статистики парсера из изолята (probe, собственное решение).
const int statsPublishPeriodMs = 1000;
// Ожидание эффекта команды в чек-листе: эффект ~0.3–0.6 с (промт §4.7).
// probe v0.1.0: 2000 мс; v0.2.0: 4000 мс — запас на очередь команд и
// поглощение ответа (по логу 2026-12-27 фактическая задержка эффекта ≤0.9 с).
const int commandEffectWaitMs = 4000;
// Пауза перед закрытием после команды 'auto': промт §6.6 (~450 мс).
const int autoReleaseWaitMs = 450;
// Точек на мини-графике probe (собственное решение probe; у основного
// приложения будет 1000 по промту §6.2).
const int stripChartPoints = 300;
