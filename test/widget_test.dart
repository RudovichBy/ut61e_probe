// Smoke-тест приложения probe.
// ВАЖНО: файл должен существовать и быть валидным — CI-job Windows вызывает
// `flutter create .`, который регенерирует ОТСУТСТВУЮЩИЙ шаблонный
// widget_test.dart (счётчик MyApp из другого проекта) и роняет компиляцию.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ut61e_probe/ui/probe_app.dart';

void main() {
  testWidgets('приложение запускается: шапка и вкладки', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const ProbeApp());
    await tester.pump();
    expect(find.text('UT61E+ Probe'), findsOneWidget);
    expect(find.text('Прибор'), findsOneWidget);
    expect(find.text('Диагностика'), findsOneWidget);
  });
}
