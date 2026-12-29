import 'package:test/test.dart';
import 'package:ut61e_core/ut61e_core.dart';

/// Критерий промта §13.2 #13 / §4.10: «Отключить кабель → статус Отключено».
/// Полевой дефект v0.2.0: при обрыве со стороны прибора ошибок HID нет,
/// поэтому обрыв ловится watchdog'ом тишины и проверкой присутствия.
void main() {
  final t0 = DateTime(2026, 12, 28, 12, 0, 0);
  LinkWatchdog make() => LinkWatchdog(
        stallTimeout: const Duration(milliseconds: linkStallTimeoutMs),
        presencePeriod: const Duration(milliseconds: presenceCheckPeriodMs),
      );

  group('LinkWatchdog: тишина в эфире', () {
    test('свежие отчёты — связь жива', () {
      final w = make();
      expect(
        w.check(now: t0, lastReportAt: t0, isPresent: () => true),
        isNull,
      );
    });

    test('нормальная каденция ~400 мс не срабатывает', () {
      final w = make();
      for (var ms = 0; ms < 10000; ms += 400) {
        final now = t0.add(Duration(milliseconds: ms));
        expect(
          w.check(now: now, lastReportAt: now, isPresent: () => true),
          isNull,
        );
      }
    });

    test('пауза меньше порога — ещё не обрыв', () {
      final w = make();
      final now = t0.add(const Duration(milliseconds: linkStallTimeoutMs));
      expect(
        w.check(now: now, lastReportAt: t0, isPresent: () => true),
        isNull,
      );
    });

    test('тишина дольше порога — обрыв с причиной', () {
      final w = make();
      final now =
          t0.add(const Duration(milliseconds: linkStallTimeoutMs + 1));
      final reason =
          w.check(now: now, lastReportAt: t0, isPresent: () => true);
      expect(reason, isNotNull);
      expect(reason, contains('нет данных от прибора'));
    });

    test('отчёты возобновились — watchdog снова молчит', () {
      final w = make();
      final stale =
          t0.add(const Duration(milliseconds: linkStallTimeoutMs + 1));
      expect(
        w.check(now: stale, lastReportAt: t0, isPresent: () => true),
        isNotNull,
      );
      final fresh = stale.add(const Duration(milliseconds: 100));
      expect(
        w.check(now: fresh, lastReportAt: fresh, isPresent: () => true),
        isNull,
      );
    });
  });

  group('LinkWatchdog: присутствие устройства', () {
    test('устройство исчезло из enumerate — обрыв сразу', () {
      final w = make();
      final reason =
          w.check(now: t0, lastReportAt: t0, isPresent: () => false);
      expect(reason, isNotNull);
      expect(reason, contains('исчезло из системы'));
    });

    test('enumerate опрашивается не чаще presencePeriod', () {
      final w = make();
      var calls = 0;
      bool present() {
        calls++;
        return true;
      }

      // Первый вызов — проверка обязательна.
      w.check(now: t0, lastReportAt: t0, isPresent: present);
      expect(calls, 1);
      // Внутри периода — без повторного enumerate.
      for (var ms = 100; ms < presenceCheckPeriodMs; ms += 100) {
        w.check(
          now: t0.add(Duration(milliseconds: ms)),
          lastReportAt: t0.add(Duration(milliseconds: ms)),
          isPresent: present,
        );
      }
      expect(calls, 1);
      // Период истёк — снова проверяем.
      w.check(
        now: t0.add(const Duration(milliseconds: presenceCheckPeriodMs)),
        lastReportAt: t0.add(const Duration(milliseconds: presenceCheckPeriodMs)),
        isPresent: present,
      );
      expect(calls, 2);
    });

    test('исчезновение между проверками ловится на следующей', () {
      final w = make();
      var devicePresent = true;
      w.check(now: t0, lastReportAt: t0, isPresent: () => devicePresent);
      devicePresent = false;
      final next =
          t0.add(const Duration(milliseconds: presenceCheckPeriodMs));
      final reason = w.check(
        now: next,
        lastReportAt: next,
        isPresent: () => devicePresent,
      );
      expect(reason, contains('исчезло из системы'));
    });
  });
}