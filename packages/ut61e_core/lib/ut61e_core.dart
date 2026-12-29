/// Ядро UT61E+: протокол, транспорт, цикл опроса.
/// Чистый Dart — переиспользуется основным приложением-портом.
/// probe v0.4.0: транспортно-независимый цикл (Windows FFI / Android USB Host).
library;

export 'core/tuning.dart';
export 'protocol/ut61e_protocol.dart';
export 'protocol/measurement.dart';
export 'protocol/packet_parser.dart';
export 'transport/hid_device_info.dart';
export 'transport/hid_ffi.dart';
export 'transport/adapters.dart';
export 'transport/android_frames.dart';
export 'device/device_messages.dart';
export 'device/device_controller.dart';
export 'device/link_watchdog.dart';
export 'device/device_loop.dart';
export 'device/device_isolate.dart';
export 'device/device_service.dart';
