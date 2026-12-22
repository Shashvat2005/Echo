import 'dart:io';
import 'package:flutter/material.dart';

abstract final class EchoDesign {
  static const gutter = 24.0;
  static const rowGap = 8.0;
  static const radius = BorderRadius.all(Radius.circular(7));
  static Duration motion(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : const Duration(milliseconds: 160);

  static ThemeData theme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    Color tone(int light, int night) => Color(dark ? night : light);
    final ink = tone(0xff152d31, 0xffecf4f2);
    final muted = tone(0xff4c6369, 0xffacc1c4);
    final green = tone(0xff006b59, 0xff69e2bf);
    final paper = tone(0xfffdfefe, 0xff152025);
    final line = tone(0xffd6e1e1, 0xff34474c);
    final tint = tone(0xffd7f2e9, 0xff174d45);
    final low = tone(0xffeff5f5, 0xff1d2b31);
    final c = ColorScheme.fromSeed(seedColor: green, brightness: brightness)
        .copyWith(
          surface: paper,
          surfaceContainerLowest: paper,
          surfaceContainerLow: low,
          surfaceContainer: low,
          surfaceContainerHigh: tone(0xffe2edec, 0xff273941),
          surfaceContainerHighest: tone(0xffdbe7e6, 0xff2a4048),
          onSurface: ink,
          onSurfaceVariant: muted,
          primary: green,
          onPrimary: tone(0xffffffff, 0xff062d29),
          primaryContainer: tint,
          onPrimaryContainer: ink,
          secondaryContainer: tint,
          onSecondaryContainer: ink,
          secondary: tone(0xff335f91, 0xffa8cdff),
          outline: tone(0xff75888b, 0xff879b9e),
          outlineVariant: line,
          error: tone(0xffae3528, 0xffffad9c),
          errorContainer: tone(0xffffe9e2, 0xff502b29),
          onErrorContainer: tone(0xff8e251c, 0xffffc4b8),
          onError: tone(0xffffffff, 0xff48120b),
          surfaceTint: Colors.transparent,
        );
    final family = Platform.isMacOS ? '.SF Pro Text' : 'Segoe UI';
    TextStyle type(
      double size,
      FontWeight weight, {
      Color? color,
      double spacing = 0,
    }) => TextStyle(
      fontFamily: Platform.isMacOS && size >= 20 ? '.SF Pro Display' : family,
      fontSize: size,
      height: 1.32,
      fontWeight: weight,
      letterSpacing: spacing,
      color: color ?? ink,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    const medium = FontWeight.w500, strong = FontWeight.w600;
    final text = TextTheme(
      headlineMedium: type(25, FontWeight.w700, spacing: -.6),
      headlineSmall: type(21, strong, spacing: -.45),
      titleLarge: type(19, strong, spacing: -.3),
      titleMedium: type(15, strong, spacing: -.16),
      titleSmall: type(13, strong),
      bodyLarge: type(15, FontWeight.w400),
      bodyMedium: type(14, FontWeight.w400),
      bodySmall: type(12, FontWeight.w400, color: muted),
      labelLarge: type(13, strong),
      labelMedium: type(12, medium),
      labelSmall: type(11, medium),
    );
    const shape = RoundedRectangleBorder(borderRadius: radius);
    final border = OutlineInputBorder(
      borderRadius: radius,
      borderSide: BorderSide(color: c.outline),
    );
    final base = ButtonStyle(
      animationDuration: const Duration(milliseconds: 130),
      minimumSize: const WidgetStatePropertyAll(Size(56, 43)),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 17, vertical: 9),
      ),
      shape: const WidgetStatePropertyAll(shape),
      textStyle: WidgetStatePropertyAll(text.labelLarge),
      iconSize: const WidgetStatePropertyAll(17),
      side: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.focused)
            ? BorderSide(color: c.secondary, width: 2)
            : null,
      ),
    );
    return ThemeData(
      brightness: brightness,
      colorScheme: c,
      fontFamily: family,
      textTheme: text,
      scaffoldBackgroundColor: paper,
      visualDensity: VisualDensity.compact,
      splashFactory: NoSplash.splashFactory,
      hoverColor: green.withValues(alpha: .07),
      focusColor: c.secondary.withValues(alpha: .18),
      highlightColor: green.withValues(alpha: .10),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      iconTheme: IconThemeData(size: 19, color: muted),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          iconSize: 19,
          minimumSize: const Size(40, 40),
          shape: shape,
        ),
      ),
      dividerTheme: DividerThemeData(color: line, space: 1, thickness: 1),
      filledButtonTheme: FilledButtonThemeData(style: base),
      textButtonTheme: TextButtonThemeData(
        style: base.copyWith(
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 13, vertical: 8),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: base.copyWith(
          side: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.focused)
                ? BorderSide(color: c.secondary, width: 2)
                : BorderSide(color: line),
          ),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: base.copyWith(
          side: WidgetStatePropertyAll(BorderSide(color: line)),
          backgroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? tint : paper,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationThemeData(
        filled: true,
        fillColor: paper,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 13,
        ),
        hintStyle: type(13, FontWeight.w400, color: muted),
        labelStyle: type(13, medium, color: muted),
        border: border,
        enabledBorder: border.copyWith(borderSide: BorderSide(color: line)),
        focusedBorder: border.copyWith(
          borderSide: BorderSide(color: green, width: 1.8),
        ),
      ),
      listTileTheme: ListTileThemeData(
        dense: true,
        minLeadingWidth: 18,
        horizontalTitleGap: 10,
        titleTextStyle: text.bodyMedium,
        subtitleTextStyle: text.bodySmall,
        iconColor: muted,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        shape: shape,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: paper,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
        titleTextStyle: text.headlineSmall,
        contentTextStyle: text.bodyMedium,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: paper,
        textStyle: text.bodyMedium,
        shape: shape,
        elevation: 5,
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 450),
        textStyle: type(12, medium, color: paper),
        decoration: BoxDecoration(color: ink, borderRadius: radius),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: green,
        linearTrackColor: c.surfaceContainerHighest,
      ),
      expansionTileTheme: const ExpansionTileThemeData(
        shape: Border(),
        collapsedShape: Border(),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: green,
        unselectedLabelColor: muted,
        dividerColor: line,
        labelStyle: text.labelLarge,
        unselectedLabelStyle: text.labelLarge,
      ),
    );
  }
}

class Destination extends StatelessWidget {
  const Destination(
    this.label, {
    super.key,
    this.moving = false,
    this.locked = false,
  });
  final String label;
  final bool moving, locked;
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final color = moving
        ? c.error
        : locked
        ? c.onSurfaceVariant
        : c.primary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          moving
              ? Icons.delete_outline_rounded
              : locked
              ? Icons.lock_outline_rounded
              : Icons.check_rounded,
          color: color,
          size: 16,
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: color,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class EmptyView extends StatelessWidget {
  const EmptyView(this.icon, this.title, this.hint, {super.key, this.action});
  final IconData icon;
  final String title, hint;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 32,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 5),
            Text(
              hint,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (action != null) ...[const SizedBox(height: 12), action!],
          ],
        ),
      ),
    ),
  );
}
