import 'package:cupertino_ui/cupertino_ui.dart';

/// Design tokens matching the "Poké Vault" Figma designs.
///
/// Features a light, warm palette (`#F8F7F3`), bold indigo brand accent (`#4138C2`),
/// and soft pastel card surfaces for the elemental Pokémon types.
abstract final class AppTheme {
  // Main surfaces
  static const Color background = Color(0xFFF8F7F3);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color surfaceAlt = Color(0xFFF0EFEA);
  static const Color separator = Color(0xFFE5E3DC);

  // Brand & actions (from Figma banner, primary buttons)
  static const Color brandIndigo = Color(0xFF4138C2);
  static const Color brandIndigoLight = Color(0xFF5A52D5);
  static const Color brandIndigoMuted = Color(0xFFECEBFA);
  static const Color brandIndigoText = Color(0xFF4138C2);

  // Typography colors
  static const Color textPrimary = Color(0xFF141416);
  static const Color textSecondary = Color(0xFF6B6A71);
  static const Color textMuted = Color(0xFF9B9AA1);
  static const Color textWhite = Color(0xFFFFFFFF);

  // Element theme palettes (matching Figma starter screens)
  // Lightning (Pikachu - Screen 03)
  static const Color lightningBg = Color(0xFFFDF4C8);
  static const Color lightningCard = Color(0xFFF9EDB2);
  static const Color lightningAccent = Color(0xFFD89B1E);

  // Grass (Bulbasaur - Screen 04)
  static const Color grassBg = Color(0xFFE8F2E4);
  static const Color grassCard = Color(0xFFE1EEDB);
  static const Color grassAccent = Color(0xFF4F8A4B);

  // Fire (Charmander - Screen 05)
  static const Color fireBg = Color(0xFFFBECE1);
  static const Color fireCard = Color(0xFFF4DECC);
  static const Color fireAccent = Color(0xFFD66031);

  // Water (Squirtle - Screen 06)
  static const Color waterBg = Color(0xFFEAF0FC);
  static const Color waterCard = Color(0xFFDAE4F7);
  static const Color waterAccent = Color(0xFF3F72AF);

  // Psychic / Default
  static const Color psychicBg = Color(0xFFF3EAFB);
  static const Color psychicCard = Color(0xFFE8DAF7);
  static const Color psychicAccent = Color(0xFF8B4BC8);

  // Neutral / Colorless
  static const Color neutralBg = Color(0xFFEFEFEF);
  static const Color neutralCard = Color(0xFFE5E5E5);
  static const Color neutralAccent = Color(0xFF757575);

  static const CupertinoThemeData cupertino = CupertinoThemeData(
    brightness: Brightness.light,
    primaryColor: brandIndigo,
    primaryContrastingColor: textWhite,
    scaffoldBackgroundColor: background,
    barBackgroundColor: Color(0xFAF8F7F3),
    textTheme: CupertinoTextThemeData(
      primaryColor: textPrimary,
      textStyle: TextStyle(
        fontFamily: '.SF Pro Text',
        fontSize: 17,
        color: textPrimary,
      ),
      navTitleTextStyle: TextStyle(
        fontFamily: '.SF Pro Text',
        fontSize: 17,
        fontWeight: FontWeight.w600,
        color: textPrimary,
      ),
      actionTextStyle: TextStyle(
        fontFamily: '.SF Pro Text',
        fontSize: 17,
        color: brandIndigo,
      ),
      tabLabelTextStyle: TextStyle(
        fontFamily: '.SF Pro Text',
        fontSize: 10,
        color: textSecondary,
      ),
    ),
  );

  static const TextStyle largeTitle = TextStyle(
    fontFamily: '.SF Pro Display',
    fontSize: 34,
    fontWeight: FontWeight.w800,
    color: textPrimary,
    letterSpacing: -0.5,
  );

  static const TextStyle heading = TextStyle(
    fontFamily: '.SF Pro Display',
    fontSize: 26,
    fontWeight: FontWeight.w800,
    color: textPrimary,
    letterSpacing: -0.3,
  );

  static const TextStyle title = TextStyle(
    fontFamily: '.SF Pro Text',
    fontSize: 20,
    fontWeight: FontWeight.w700,
    color: textPrimary,
  );

  static const TextStyle headline = TextStyle(
    fontFamily: '.SF Pro Text',
    fontSize: 16,
    fontWeight: FontWeight.w600,
    color: textPrimary,
  );

  static const TextStyle body = TextStyle(
    fontFamily: '.SF Pro Text',
    fontSize: 15,
    color: textPrimary,
  );

  static const TextStyle subhead = TextStyle(
    fontFamily: '.SF Pro Text',
    fontSize: 13,
    color: textSecondary,
  );

  static const TextStyle footnote = TextStyle(
    fontFamily: '.SF Pro Text',
    fontSize: 12,
    color: textSecondary,
  );

  static const TextStyle caption = TextStyle(
    fontFamily: '.SF Pro Text',
    fontSize: 11,
    color: textMuted,
  );

  static const TextStyle eyebrow = TextStyle(
    fontFamily: '.SF Pro Text',
    fontSize: 11,
    fontWeight: FontWeight.w700,
    color: textSecondary,
    letterSpacing: 1.2,
  );

  static const TextStyle navTitle = TextStyle(
    fontFamily: '.SF Pro Text',
    fontSize: 17,
    fontWeight: FontWeight.w600,
    color: textPrimary,
  );

  static TextStyle priceStyle({
    double fontSize = 14,
    FontWeight fontWeight = FontWeight.w700,
    Color color = textPrimary,
  }) => TextStyle(
        fontFamily: '.SF Pro Display',
        fontSize: fontSize,
        fontWeight: fontWeight,
        color: color,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  static String formatCurrency(double value, {String symbol = '\$'}) {
    return '$symbol${value.toStringAsFixed(2)}';
  }

  // Compatibility aliases for existing screens
  static const Color systemBackground = background;
  static const Color barSurface = surface;
  static const Color groupedBackground = background;
  static const Color secondaryGrouped = surface;
  static const Color tertiaryFill = surfaceAlt;
  static const Color label = textPrimary;
  static const Color secondaryLabel = textSecondary;
  static const Color tertiaryLabel = textMuted;
  static const Color systemPurple = brandIndigo;
  static const Color systemBlue = brandIndigo;
  static const Color systemGreen = Color(0xFF30D158);
  static const Color systemRed = Color(0xFFFF453A);
  static const Color systemPink = Color(0xFFFF375F);
  static const Color systemYellow = Color(0xFFFFD60A);
  static const EdgeInsets pagePadding = EdgeInsets.symmetric(horizontal: 16);

  static BoxDecoration cardSurface({double radius = 16}) => BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: separator, width: 0.5),
      );
}

/// Element type palette container supporting all 18 Pokémon element types.
class ElementColors {
  final Color background;
  final Color card;
  final Color accent;
  final IconData icon;

  const ElementColors({
    required this.background,
    required this.card,
    required this.accent,
    required this.icon,
  });

  static ElementColors forCard(String cleanName) {
    final lower = cleanName.toLowerCase();
    
    // 1. Lightning / Electric
    if (lower.contains('pikachu') || lower.contains('miraidon') || lower.contains('zapdos') || lower.contains('raichu') || lower.contains('electabuzz')) {
      return const ElementColors(
        background: Color(0xFFFDF4C8),
        card: Color(0xFFF9EDB2),
        accent: Color(0xFFD89B1E),
        icon: CupertinoIcons.bolt_fill,
      );
    }
    // 2. Grass
    if (lower.contains('bulbasaur') || lower.contains('ivysaur') || lower.contains('venusaur') || lower.contains('flabebe') || lower.contains('caterpie')) {
      return const ElementColors(
        background: Color(0xFFE8F2E4),
        card: Color(0xFFE1EEDB),
        accent: Color(0xFF4F8A4B),
        icon: CupertinoIcons.tree,
      );
    }
    // 3. Fire
    if (lower.contains('charmander') || lower.contains('charmeleon') || lower.contains('charizard') || lower.contains('vulpix') || lower.contains('flareon')) {
      return const ElementColors(
        background: Color(0xFFFBECE1),
        card: Color(0xFFF4DECC),
        accent: Color(0xFFD66031),
        icon: CupertinoIcons.flame_fill,
      );
    }
    // 4. Water
    if (lower.contains('squirtle') || lower.contains('wartortle') || lower.contains('blastoise') || lower.contains('gyarados') || lower.contains('vaporeon')) {
      return const ElementColors(
        background: Color(0xFFEAF0FC),
        card: Color(0xFFDAE4F7),
        accent: Color(0xFF3F72AF),
        icon: CupertinoIcons.drop_fill,
      );
    }
    // 5. Psychic
    if (lower.contains('mew') || lower.contains('gardevoir') || lower.contains('mewtwo') || lower.contains('alakazam')) {
      return const ElementColors(
        background: Color(0xFFF3EAFB),
        card: Color(0xFFE8DAF7),
        accent: Color(0xFF7E4EAC),
        icon: CupertinoIcons.sparkles,
      );
    }
    // 6. Dragon
    if (lower.contains('rayquaza') || lower.contains('dragonite') || lower.contains('garchomp')) {
      return const ElementColors(
        background: Color(0xFFFAF4E6),
        card: Color(0xFFF5EBD6),
        accent: Color(0xFFA87928),
        icon: CupertinoIcons.star_fill,
      );
    }
    // 7. Fairy
    if (lower.contains('clefairy') || lower.contains('jigglypuff') || lower.contains('sylveon')) {
      return const ElementColors(
        background: Color(0xFFFFF0F5),
        card: Color(0xFFFCE4EC),
        accent: Color(0xFFC24B74),
        icon: CupertinoIcons.heart_fill,
      );
    }
    // 8. Darkness
    if (lower.contains('umbreon') || lower.contains('darkrai') || lower.contains('gengar')) {
      return const ElementColors(
        background: Color(0xFFEFEFF2),
        card: Color(0xFFE2E4E9),
        accent: Color(0xFF3C4252),
        icon: CupertinoIcons.moon_fill,
      );
    }
    // 9. Steel / Metal
    if (lower.contains('steelix') || lower.contains('scizor') || lower.contains('metagross')) {
      return const ElementColors(
        background: Color(0xFFF0F4F8),
        card: Color(0xFFE5EAEF),
        accent: Color(0xFF526475),
        icon: CupertinoIcons.shield_fill,
      );
    }
    // Default Colorless / Normal
    return const ElementColors(
      background: Color(0xFFF5F3ED),
      card: Color(0xFFECEAE4),
      accent: Color(0xFF68645B),
      icon: CupertinoIcons.circle_grid_hex_fill,
    );
  }
}

