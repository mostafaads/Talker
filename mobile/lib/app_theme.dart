import 'package:flutter/material.dart';

const paper = Color(0xfff4f5ef);
const canvasCard = Color(0xfffffefa);
const ink = Color(0xff182f27);
const mutedInk = Color(0xff52685e);
const line = Color(0xffdce5db);
const jade = Color(0xff17674e);
const mist = Color(0xffd8f0e3);
const deepGreen = Color(0xff143c30);
const warmPaper = Color(0xfffff0d3);
const warmInk = Color(0xff644a20);

ThemeData talkerTheme() {
  final base = ThemeData(
    colorScheme: ColorScheme.fromSeed(
      seedColor: jade,
      primary: jade,
      surface: paper,
      onSurface: ink,
      onSurfaceVariant: mutedInk,
      primaryContainer: mist,
      onPrimaryContainer: deepGreen,
      outline: line,
    ),
    scaffoldBackgroundColor: paper,
    fontFamily: 'DM Sans',
  );
  final text = base.textTheme;
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(16),
    borderSide: const BorderSide(color: line),
  );
  return base.copyWith(
    textTheme: text.copyWith(
      headlineMedium: text.headlineMedium?.copyWith(
        fontWeight: FontWeight.w800,
        letterSpacing: -1.05,
      ),
      headlineSmall: text.headlineSmall?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -.55,
      ),
      titleLarge: text.titleLarge?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -.4,
      ),
      titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: paper,
      foregroundColor: ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      centerTitle: false,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: canvasCard,
      border: border,
      enabledBorder: border,
      focusedBorder: border.copyWith(
        borderSide: const BorderSide(color: jade, width: 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 44),
        textStyle: const TextStyle(
          fontFamily: 'DM Sans',
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 69,
      backgroundColor: canvasCard,
      surfaceTintColor: Colors.transparent,
      indicatorColor: mist,
      elevation: 0,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          color: states.contains(WidgetState.selected) ? jade : mutedInk,
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w700
              : FontWeight.w600,
          fontSize: 11,
        ),
      ),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: deepGreen,
      contentTextStyle: TextStyle(color: Colors.white),
      behavior: SnackBarBehavior.floating,
    ),
  );
}

class TalkerPanel extends StatelessWidget {
  const TalkerPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Material(
    color: canvasCard,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(22),
      side: const BorderSide(color: line),
    ),
    clipBehavior: Clip.antiAlias,
    child: Padding(padding: padding, child: child),
  );
}

class TalkerMark extends StatelessWidget {
  const TalkerMark({super.key});

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          color: jade,
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Icon(Icons.waves_rounded, size: 22, color: Colors.white),
      ),
      const SizedBox(width: 9),
      const Flexible(
        child: Text(
          'Talker',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontWeight: FontWeight.w800, letterSpacing: -.6),
        ),
      ),
    ],
  );
}
