import 'package:flutter/material.dart';

import 'probe_screen.dart';

/// Токены Clean Lab Light (черновой набор для probe; полная дизайн-система —
/// этап 1 основного порта). Значения — из анализа скриншота 10.
abstract final class Lab {
  static const bg = Color(0xFFF4F6FB);
  static const card = Color(0xFFFFFFFF);
  static const border = Color(0xFFE3E8F2);
  static const text = Color(0xFF0F172A);
  static const muted = Color(0xFF64748B);
  static const accent = Color(0xFF2563EB);
  static const accentSoft = Color(0xFFE8F0FE);
  static const teal = Color(0xFF14B8A6);
  static const green = Color(0xFF16A34A);
  static const red = Color(0xFFDC2626);
  static const amber = Color(0xFFD97706);
  static const mono = 'Consolas';
}

class ProbeApp extends StatelessWidget {
  const ProbeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'UT61E+ Probe',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: Lab.bg,
        colorScheme: ColorScheme.fromSeed(
          seedColor: Lab.accent,
          brightness: Brightness.light,
        ),
        fontFamily: 'Segoe UI',
        textTheme: const TextTheme(
          bodyMedium: TextStyle(color: Lab.text, fontSize: 13),
          bodySmall: TextStyle(color: Lab.muted, fontSize: 12),
        ),
      ),
      home: const ProbeScreen(),
    );
  }
}

/// Карточка Clean Lab: белая, тонкая граница, радиус 12, без тени.
class LabCard extends StatelessWidget {
  const LabCard({super.key, required this.child, this.padding = const EdgeInsets.all(14)});
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Lab.card,
        border: Border.all(color: Lab.border),
        borderRadius: BorderRadius.circular(12),
      ),
      padding: padding,
      child: child,
    );
  }
}

/// Маленькая подпись-заголовок карточки.
class LabCaption extends StatelessWidget {
  const LabCaption(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        color: Lab.muted,
        fontSize: 11,
        fontWeight: FontWeight.w600,
        letterSpacing: 0.4,
      ),
    );
  }
}

/// Чип состояния с точкой-индикатором.
class LabStatusChip extends StatelessWidget {
  const LabStatusChip({super.key, required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        border: Border.all(color: color.withValues(alpha: 0.45)),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(label, style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}
