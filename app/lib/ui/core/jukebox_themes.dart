import 'package:material_ui/material_ui.dart';

/// Custom industrial palette tokens matching `assets/branding/theme-tokens.json` (ADR-012).
class JukeboxPalette extends ThemeExtension<JukeboxPalette> {
  const JukeboxPalette({
    required this.id,
    required this.name,
    required this.isDark,
    required this.tagline,
    required this.canvas,
    required this.surface,
    required this.raised,
    required this.border,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.accent,
    required this.accentText,
    required this.secondaryAccent,
    required this.success,
    required this.warning,
    required this.danger,
  });

  final String id;
  final String name;
  final bool isDark;
  final String tagline;
  final Color canvas;
  final Color surface;
  final Color raised;
  final Color border;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color accent;
  final Color accentText;
  final Color secondaryAccent;
  final Color success;
  final Color warning;
  final Color danger;

  @override
  JukeboxPalette copyWith({
    String? id,
    String? name,
    bool? isDark,
    String? tagline,
    Color? canvas,
    Color? surface,
    Color? raised,
    Color? border,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? accent,
    Color? accentText,
    Color? secondaryAccent,
    Color? success,
    Color? warning,
    Color? danger,
  }) {
    return JukeboxPalette(
      id: id ?? this.id,
      name: name ?? this.name,
      isDark: isDark ?? this.isDark,
      tagline: tagline ?? this.tagline,
      canvas: canvas ?? this.canvas,
      surface: surface ?? this.surface,
      raised: raised ?? this.raised,
      border: border ?? this.border,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      accent: accent ?? this.accent,
      accentText: accentText ?? this.accentText,
      secondaryAccent: secondaryAccent ?? this.secondaryAccent,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      danger: danger ?? this.danger,
    );
  }

  @override
  JukeboxPalette lerp(ThemeExtension<JukeboxPalette>? other, double t) {
    if (other is! JukeboxPalette) return this;
    return JukeboxPalette(
      id: t < 0.5 ? id : other.id,
      name: t < 0.5 ? name : other.name,
      isDark: t < 0.5 ? isDark : other.isDark,
      tagline: t < 0.5 ? tagline : other.tagline,
      canvas: Color.lerp(canvas, other.canvas, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      raised: Color.lerp(raised, other.raised, t)!,
      border: Color.lerp(border, other.border, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentText: Color.lerp(accentText, other.accentText, t)!,
      secondaryAccent: Color.lerp(secondaryAccent, other.secondaryAccent, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
    );
  }
}

/// Curated 6 dark & bright themes for Guido's Jukebox.
class JukeboxThemes {
  static const obsidianStudio = JukeboxPalette(
    id: 'obsidian-studio',
    name: 'Obsidian Studio',
    isDark: true,
    tagline: 'Mastering Desk / Matte Hi-Fi Hardware',
    canvas: Color(0xFF111214),
    surface: Color(0xFF181A1D),
    raised: Color(0xFF212428),
    border: Color(0xFF2B2F36),
    textPrimary: Color(0xFFF2F3F5),
    textSecondary: Color(0xFF9EA4AE),
    textMuted: Color(0xFF666D77),
    accent: Color(0xFFF05A28),
    accentText: Color(0xFFFFFFFF),
    secondaryAccent: Color(0xFFE0A44B),
    success: Color(0xFF34B37E),
    warning: Color(0xFFE5A038),
    danger: Color(0xFFE55353),
  );

  static const midnightVinyl = JukeboxPalette(
    id: 'midnight-vinyl',
    name: 'Midnight Vinyl',
    isDark: true,
    tagline: 'Warm Nocturnal Listening Bar',
    canvas: Color(0xFF141210),
    surface: Color(0xFF1D1A17),
    raised: Color(0xFF27231F),
    border: Color(0xFF352F29),
    textPrimary: Color(0xFFF4EFE8),
    textSecondary: Color(0xFFB3A89C),
    textMuted: Color(0xFF7B7065),
    accent: Color(0xFFD9913B),
    accentText: Color(0xFF141210),
    secondaryAccent: Color(0xFFC86B58),
    success: Color(0xFF5FA876),
    warning: Color(0xFFE0A03B),
    danger: Color(0xFFD95B5B),
  );

  static const nordicSlate = JukeboxPalette(
    id: 'nordic-slate',
    name: 'Nordic Slate',
    isDark: true,
    tagline: 'Architectural Cool Dark',
    canvas: Color(0xFF0F1419),
    surface: Color(0xFF161D24),
    raised: Color(0xFF1F2832),
    border: Color(0xFF2B3642),
    textPrimary: Color(0xFFEEF2F6),
    textSecondary: Color(0xFF96A4B3),
    textMuted: Color(0xFF627282),
    accent: Color(0xFF3B8EEA),
    accentText: Color(0xFFFFFFFF),
    secondaryAccent: Color(0xFF3BB793),
    success: Color(0xFF3BB793),
    warning: Color(0xFFE0A646),
    danger: Color(0xFFE05D6F),
  );

  static const dieterCeramic = JukeboxPalette(
    id: 'dieter-ceramic',
    name: 'Dieter Ceramic',
    isDark: false,
    tagline: 'Braun / Swiss Industrial Daylight',
    canvas: Color(0xFFF5F4F0),
    surface: Color(0xFFFFFFFF),
    raised: Color(0xFFEAE8E1),
    border: Color(0xFFDCD9D0),
    textPrimary: Color(0xFF161719),
    textSecondary: Color(0xFF5A5E66),
    textMuted: Color(0xFF8A8F98),
    accent: Color(0xFFE54D1F),
    accentText: Color(0xFFFFFFFF),
    secondaryAccent: Color(0xFF3C6E57),
    success: Color(0xFF2F855A),
    warning: Color(0xFFC87D1A),
    danger: Color(0xFFC93B3B),
  );

  static const sunlitLinen = JukeboxPalette(
    id: 'sunlit-linen',
    name: 'Sunlit Linen',
    isDark: false,
    tagline: 'Warm Living Room / Editorial Bright',
    canvas: Color(0xFFFAF6F0),
    surface: Color(0xFFFFFDF9),
    raised: Color(0xFFEFE8DD),
    border: Color(0xFFDFD5C6),
    textPrimary: Color(0xFF1F1B17),
    textSecondary: Color(0xFF665B50),
    textMuted: Color(0xFF95887A),
    accent: Color(0xFFC45335),
    accentText: Color(0xFFFFFFFF),
    secondaryAccent: Color(0xFF4E7A62),
    success: Color(0xFF3E7C59),
    warning: Color(0xFFBF7A22),
    danger: Color(0xFFC24141),
  );

  static const alabasterCobalt = JukeboxPalette(
    id: 'alabaster-cobalt',
    name: 'Alabaster Cobalt',
    isDark: false,
    tagline: 'Crisp Native Daylight',
    canvas: Color(0xFFF4F6F9),
    surface: Color(0xFFFFFFFF),
    raised: Color(0xFFE8EDF3),
    border: Color(0xFFD6DEE8),
    textPrimary: Color(0xFF111827),
    textSecondary: Color(0xFF4F5B6B),
    textMuted: Color(0xFF8592A3),
    accent: Color(0xFF2563EB),
    accentText: Color(0xFFFFFFFF),
    secondaryAccent: Color(0xFF0D9488),
    success: Color(0xFF15803D),
    warning: Color(0xFFB45309),
    danger: Color(0xFFDC2626),
  );

  static const List<JukeboxPalette> all = [
    obsidianStudio,
    midnightVinyl,
    nordicSlate,
    dieterCeramic,
    sunlitLinen,
    alabasterCobalt,
  ];

  static JukeboxPalette byId(String? id) {
    return all.firstWhere(
      (p) => p.id == id,
      orElse: () => obsidianStudio,
    );
  }

  static ThemeData buildThemeData(JukeboxPalette p) {
    final brightness = p.isDark ? Brightness.dark : Brightness.light;
    final scheme = ColorScheme(
      brightness: brightness,
      primary: p.accent,
      onPrimary: p.accentText,
      secondary: p.secondaryAccent,
      onSecondary: p.accentText,
      error: p.danger,
      onError: Colors.white,
      surface: p.surface,
      onSurface: p.textPrimary,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: p.canvas,
      dividerColor: p.border,
      cardTheme: CardThemeData(
        color: p.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: p.border, width: 1),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: p.border, width: 1),
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: p.accent,
        inactiveTrackColor: p.raised,
        thumbColor: p.accent,
        overlayColor: p.accent.withValues(alpha: 0.14),
        trackHeight: 4,
      ),
      extensions: [p],
    );
  }
}

extension JukeboxPaletteContext on BuildContext {
  JukeboxPalette get palette =>
      Theme.of(this).extension<JukeboxPalette>() ?? JukeboxThemes.obsidianStudio;
}
