import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ut61e_probe/ui/probe_app.dart';

/// Компоновка probe v0.3.0 (решение пользователя 2026-12-28):
/// диагностика — отдельная вкладка; метрики внизу рядом с журналом,
/// область сворачиваемая; текущее значение крупное.
void main() {
  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const ProbeApp());
    await tester.pump();
  }

  testWidgets('две вкладки: Прибор и Диагностика', (tester) async {
    await pumpApp(tester);
    expect(find.text('Прибор'), findsOneWidget);
    expect(find.text('Диагностика'), findsOneWidget);
    // Основная вкладка: значение и график, без чек-листа.
    expect(find.text('ТЕКУЩЕЕ ЗНАЧЕНИЕ'), findsOneWidget);
    expect(find.text('ЧЕК-ЛИСТ РЕЖИМОВ'), findsNothing);
  });

  testWidgets('диагностика содержит чек-лист, команды и экспорт лога',
      (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('Диагностика'));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text('ЧЕК-ЛИСТ РЕЖИМОВ'), findsOneWidget);
    expect(find.text('ПРОВЕРКА КОМАНД УПРАВЛЕНИЯ'), findsOneWidget);
    expect(find.text('Экспорт лога'), findsOneWidget);
    expect(find.text('Сырые HID'), findsOneWidget);
  });

  testWidgets('метрики внизу сворачиваются и разворачиваются',
      (tester) async {
    await pumpApp(tester);
    expect(find.text('ЖУРНАЛ И МЕТРИКИ'), findsOneWidget);
    expect(find.text('СКОРОСТЬ'), findsOneWidget);
    expect(find.text('СЧЁТЧИКИ'), findsOneWidget);
    expect(find.text('СЕССИЯ'), findsOneWidget);

    await tester.tap(find.byTooltip('Свернуть'));
    await tester.pump();
    expect(find.text('СКОРОСТЬ'), findsNothing);
    expect(find.text('СЧЁТЧИКИ'), findsNothing);
    expect(find.text('СЕССИЯ'), findsNothing);
    // Журнал тоже прячется, график получает место.
    expect(find.text('ЖУРНАЛ (последние 200 событий)'), findsNothing);

    await tester.tap(find.byTooltip('Развернуть'));
    await tester.pump();
    expect(find.text('СКОРОСТЬ'), findsOneWidget);
    expect(find.text('СЕССИЯ'), findsOneWidget);
  });

  testWidgets('текущее значение крупное (72)', (tester) async {
    await pumpApp(tester);
    // '—' встречается и в метриках; ищем именно крупный дисплей.
    final texts = tester.widgetList<Text>(find.text('—'));
    expect(texts.any((t) => t.style?.fontSize == 72), isTrue);
  });
}