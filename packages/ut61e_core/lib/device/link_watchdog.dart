/// Watchdog обрыва связи (промт §4.10, probe v0.3.0).
/// Ошибок HID недостаточно: кабель UT61E+ — USB-HID мост, и при обрыве
/// со стороны прибора (или выключении прибора) HID-устройство остаётся
/// в системе: hid_read возвращает «нет данных», а не ошибку. Поэтому
/// обрыв определяется двумя независимыми признаками:
/// 1) тишина в эфире — ни одного HID-отчёта дольше stallTimeout;
/// 2) устройство исчезло из hid_enumerate (выдернут USB).
library;

class LinkWatchdog {
  LinkWatchdog({
    required this.stallTimeout,
    required this.presencePeriod,
  });

  /// Сколько ждать отчёты до признания обрыва (HOLD/OL отчёты не прерывают).
  final Duration stallTimeout;

  /// Как часто опрашивать hid_enumerate (вызов не бесплатен).
  final Duration presencePeriod;

  DateTime? _lastPresenceCheck;

  /// null — связь жива; иначе — причина обрыва для события disconnected.
  String? check({
    required DateTime now,
    required DateTime lastReportAt,
    required bool Function() isPresent,
  }) {
    if (now.difference(lastReportAt) > stallTimeout) {
      return 'нет данных от прибора ${stallTimeout.inMilliseconds} мс '
          '(проверьте кабель со стороны прибора и его питание)';
    }
    final last = _lastPresenceCheck;
    if (last == null || now.difference(last) >= presencePeriod) {
      _lastPresenceCheck = now;
      if (!isPresent()) {
        return 'устройство исчезло из системы (USB отключён)';
      }
    }
    return null;
  }
}