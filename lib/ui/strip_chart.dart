import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'probe_app.dart';

/// Мини-график приёма (probe). Overload (NaN) -> разрыв линии.
/// Поведение как у основного графика: разрывы на NaN (промт §7.2),
/// отрисовка — CustomPainter без зависимостей.
class StripChart extends StatelessWidget {
  const StripChart({super.key, required this.values});

  /// baseValue по порядку приёма; NaN — перегрузка.
  final List<double> values;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _StripPainter(values),
      size: Size.infinite,
    );
  }
}

class _StripPainter extends CustomPainter {
  _StripPainter(this.values);
  final List<double> values;

  @override
  void paint(Canvas canvas, Size size) {
    final bg = Paint()..color = const Color(0xFFFBFCFE);
    canvas.drawRect(Offset.zero & size, bg);

    final finite = values.where((v) => v.isFinite).toList();
    if (finite.isEmpty) return;
    var lo = finite.reduce(math.min);
    var hi = finite.reduce(math.max);
    if (hi - lo < 1e-12) {
      final pad = math.max(lo.abs() * 0.01, 1e-6);
      lo -= pad;
      hi += pad;
    } else {
      final pad = (hi - lo) * 0.08;
      lo -= pad;
      hi += pad;
    }

    final grid = Paint()
      ..color = Lab.border
      ..strokeWidth = 1;
    for (var i = 0; i <= 4; i++) {
      final y = size.height * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }

    double yOf(double v) => size.height * (1 - (v - lo) / (hi - lo));
    final n = values.length;
    double xOf(int i) => n <= 1 ? 0 : size.width * i / (n - 1);

    final line = Paint()
      ..color = Lab.teal
      ..strokeWidth = 1.6
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round;

    // Разрывы на NaN: отдельные сегменты между перегрузками.
    var path = Path();
    var open = false;
    for (var i = 0; i < n; i++) {
      final v = values[i];
      if (!v.isFinite) {
        if (open) {
          canvas.drawPath(path, line);
          path = Path();
          open = false;
        }
        continue;
      }
      final p = Offset(xOf(i), yOf(v));
      if (!open) {
        path.moveTo(p.dx, p.dy);
        open = true;
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    if (open) canvas.drawPath(path, line);

    // Подписи диапазона Y.
    _label(canvas, hi.toStringAsPrecision(4), const Offset(4, 2));
    _label(canvas, lo.toStringAsPrecision(4), Offset(4, size.height - 16));
  }

  void _label(Canvas canvas, String text, Offset at) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(color: Lab.muted, fontSize: 10, fontFamily: Lab.mono),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, at);
  }

  @override
  bool shouldRepaint(_StripPainter old) => true;
}
