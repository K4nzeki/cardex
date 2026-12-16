import 'package:cupertino_ui/cupertino_ui.dart';

/// Design tokens matching the "Poké Vault" Figma designs.
///
/// Features a light, warm palette (`#F8F7F3`), bold indigo brand accent (`#4138C2`),
/// and soft pastel card surfaces for the elemental Pokémon types.
abstract final class AppTheme {
  // Main surfaces — dynamic so CupertinoTheme brightness flips them in dark mode.
  // Light values are unchanged; darkColor gives readable dark surfaces.
  static const Color background = CupertinoDynamicColor.withBrightness(
    color: Color(0xFFF8F7F3),
    darkColor: Color(0xFF000000),
  );
  static const Color backgroundAlt = CupertinoDynamicColor.withBrightness(
    color: Color(0xFFF5F4F0),
    darkColor: Color(0xFF1C1C1E),
  );
  static const Color surface = CupertinoDynamicColor.withBrightness(
    color: Color(0xFFFFFFFF),
    darkColor: Color(0xFF1C1C1E),
  );
  static const Color surfaceAlt = CupertinoDynamicColor.withBrightness(
    color: Color(0xFFF0EFEA),
    darkColor: Color(0xFF2C2C2E),
  );
  static const Color separator = CupertinoDynamicColor.withBrightness(
    color: Color(0xFFE5E3DC),
    darkColor: Color(0xFF38383A),
  );

  // Brand & actions (from Figma banner, primary buttons)
  static const Color brandIndigo = Color(0xFF4138C2);
  static const Color brandIndigoLight = Color(0xFF5A52D5);
  static const Color brandIndigoMuted = CupertinoDynamicColor.withBrightness(
    color: Color(0xFFECEBFA),
    darkColor: Color(0xFF2C2C4A),
  );
  static const Color brandIndigoText = Color(0xFF4138C2);

  // New Design System tokens
  static const Color actionBlue = CupertinoDynamicColor.withBrightness(
    color: Color(0xFF007AFF),
    darkColor: Color(0xFF0A84FF),
  );
  static const Color sheetBackground = CupertinoDynamicColor.withBrightness(
    color: Color(0xFFF2F2F7),
    darkColor: Color(0xFF000000),
  );
  static const Color elevatedSurface = CupertinoDynamicColor.withBrightness(
    color: Color(0xFFFFFFFF),
    darkColor: Color(0xFF2C2C2E),
  );
  static const Color hairline = CupertinoDynamicColor.withBrightness(
    color: Color(0x243C3C43),
    darkColor: Color(0x61545458),
  );
  static const Color successGreen = CupertinoDynamicColor.withBrightness(
    color: Color(0xFF34C759),
    darkColor: Color(0xFF30D158),
  );

  // Typography colors — resolved from the Cupertino system palette so
  // text stays readable in both brightnesses.
  static const Color textPrimary = CupertinoColors.label;
  static const Color textSecondary = CupertinoColors.secondaryLabel;
  static const Color textMuted = CupertinoColors.tertiaryLabel;
  static const Color textWhite = Color(0xFFFFFFFF);

  // Element theme palettes (new naming: tint, accent)
  static const Color lightningTint = Color(0xFFFDF4C8);
  static const Color lightningAccent = Color(0xFFD89B1E);
  static const Color grassTint = Color(0xFFE1EEDB);
  static const Color grassAccent = Color(0xFF4F8A4B);
  static const Color fireTint = Color(0xFFF8E3D5);
  static const Color fireAccent = Color(0xFFD66031);
  static const Color waterTint = Color(0xFFDFE9FB);
  static const Color waterAccent = Color(0xFF3F72AF);
  static const Color psychicTint = Color(0xFFEDE4F8);
  static const Color psychicAccent = Color(0xFF7E4EAC);
  static const Color fightingTint = Color(0xFFF6DFD7);
  static const Color fightingAccent = Color(0xFFB84A27);
  static const Color darknessTint = Color(0xFFE2E4E9);
  static const Color darknessAccent = Color(0xFF3C4252);
  static const Color metalTint = Color(0xFFE5EAEF);
  static const Color metalAccent = Color(0xFF526475);
  static const Color dragonTint = Color(0xFFF5EBD6);
  static const Color dragonAccent = Color(0xFFA87928);
  static const Color fairyTint = Color(0xFFFCE4EC);
  static const Color fairyAccent = Color(0xFFC24B74);
  static const Color colorlessTint = Color(0xFFECEAE4);
  static const Color colorlessAccent = Color(0xFF68645B);
  static const Color bugTint = Color(0xFFECF2D8);
  static const Color bugAccent = Color(0xFF6C8228);
  static const Color poisonTint = Color(0xFFF1E3F5);
  static const Color poisonAccent = Color(0xFF864399);
  static const Color groundTint = Color(0xFFF5E8D5);
  static const Color groundAccent = Color(0xFFA66D29);
  static const Color rockTint = Color(0xFFEDE5DC);
  static const Color rockAccent = Color(0xFF7A6248);
  static const Color ghostTint = Color(0xFFE5E3F6);
  static const Color ghostAccent = Color(0xFF5950A6);
  static const Color iceTint = Color(0xFFDFF3F6);
  static const Color iceAccent = Color(0xFF2E8B9A);
  static const Color flyingTint = Color(0xFFE6ECFA);
  static const Color flyingAccent = Color(0xFF4E6BB5);

  // Legacy aliases to keep existing code working
  static const Color lightningBg = lightningTint;
  static const Color lightningCard = lightningTint;
  static const Color lightningAccentLegacy = lightningAccent;
  static const Color grassBg = grassTint;
  static const Color grassCard = grassTint;
  static const Color grassAccentLegacy = grassAccent;
  static const Color fireBg = fireTint;
  static const Color fireCard = fireTint;
  static const Color fireAccentLegacy = fireAccent;
  static const Color waterBg = waterTint;
  static const Color waterCard = waterTint;
  static const Color waterAccentLegacy = waterAccent;
  static const Color psychicBg = psychicTint;
  static const Color psychicCard = psychicTint;
  static const Color psychicAccentLegacy = psychicAccent;
  static const Color neutralBg = colorlessTint;
  static const Color neutralCard = colorlessTint;
  static const Color neutralAccent = colorlessAccent;

  static ({Color tint, Color accent}) typeStyle(String? type) {
    final t = type?.trim().toLowerCase();
    switch (t) {
      case 'electric':
      case 'lightning':
        return (tint: lightningTint, accent: lightningAccent);
      case 'grass':
        return (tint: grassTint, accent: grassAccent);
      case 'fire':
        return (tint: fireTint, accent: fireAccent);
      case 'water':
        return (tint: waterTint, accent: waterAccent);
      case 'psychic':
        return (tint: psychicTint, accent: psychicAccent);
      case 'fighting':
        return (tint: fightingTint, accent: fightingAccent);
      case 'dark':
      case 'darkness':
        return (tint: darknessTint, accent: darknessAccent);
      case 'steel':
      case 'metal':
        return (tint: metalTint, accent: metalAccent);
      case 'dragon':
        return (tint: dragonTint, accent: dragonAccent);
      case 'fairy':
        return (tint: fairyTint, accent: fairyAccent);
      case 'bug':
        return (tint: bugTint, accent: bugAccent);
      case 'poison':
        return (tint: poisonTint, accent: poisonAccent);
      case 'ground':
        return (tint: groundTint, accent: groundAccent);
      case 'rock':
        return (tint: rockTint, accent: rockAccent);
      case 'ghost':
        return (tint: ghostTint, accent: ghostAccent);
      case 'ice':
        return (tint: iceTint, accent: iceAccent);
      case 'flying':
        return (tint: flyingTint, accent: flyingAccent);
      case 'normal':
      case 'colorless':
      default:
        return (tint: colorlessTint, accent: colorlessAccent);
    }
  }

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

  static const CupertinoThemeData cupertinoDark = CupertinoThemeData(
    brightness: Brightness.dark,
    primaryColor: brandIndigoLight,
    primaryContrastingColor: textWhite,
    scaffoldBackgroundColor: background,
    barBackgroundColor: Color(0xE61C1C1E),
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
        color: brandIndigoLight,
      ),
      tabLabelTextStyle: TextStyle(
        fontFamily: '.SF Pro Text',
        fontSize: 10,
        color: textSecondary,
      ),
    ),
  );

  static CupertinoThemeData cupertinoTheme(Brightness brightness) =>
      brightness == Brightness.dark ? cupertinoDark : cupertino;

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
    if (lower.contains('pikachu') ||
        lower.contains('miraidon') ||
        lower.contains('zapdos') ||
        lower.contains('raichu') ||
        lower.contains('electabuzz')) {
      return const ElementColors(
        background: Color(0xFFFDF4C8),
        card: Color(0xFFF9EDB2),
        accent: Color(0xFFD89B1E),
        icon: CupertinoIcons.bolt_fill,
      );
    }
    // 2. Grass
    if (lower.contains('bulbasaur') ||
        lower.contains('ivysaur') ||
        lower.contains('venusaur') ||
        lower.contains('flabebe') ||
        lower.contains('caterpie')) {
      return const ElementColors(
        background: Color(0xFFE8F2E4),
        card: Color(0xFFE1EEDB),
        accent: Color(0xFF4F8A4B),
        icon: CupertinoIcons.tree,
      );
    }
    // 3. Fire
    if (lower.contains('charmander') ||
        lower.contains('charmeleon') ||
        lower.contains('charizard') ||
        lower.contains('vulpix') ||
        lower.contains('flareon')) {
      return const ElementColors(
        background: Color(0xFFFBECE1),
        card: Color(0xFFF4DECC),
        accent: Color(0xFFD66031),
        icon: CupertinoIcons.flame_fill,
      );
    }
    // 4. Water
    if (lower.contains('squirtle') ||
        lower.contains('wartortle') ||
        lower.contains('blastoise') ||
        lower.contains('gyarados') ||
        lower.contains('vaporeon')) {
      return const ElementColors(
        background: Color(0xFFEAF0FC),
        card: Color(0xFFDAE4F7),
        accent: Color(0xFF3F72AF),
        icon: CupertinoIcons.drop_fill,
      );
    }
    // 5. Psychic
    if (lower.contains('mew') ||
        lower.contains('gardevoir') ||
        lower.contains('mewtwo') ||
        lower.contains('alakazam')) {
      return const ElementColors(
        background: Color(0xFFF3EAFB),
        card: Color(0xFFE8DAF7),
        accent: Color(0xFF7E4EAC),
        icon: CupertinoIcons.sparkles,
      );
    }
    // 6. Dragon
    if (lower.contains('rayquaza') ||
        lower.contains('dragonite') ||
        lower.contains('garchomp')) {
      return const ElementColors(
        background: Color(0xFFFAF4E6),
        card: Color(0xFFF5EBD6),
        accent: Color(0xFFA87928),
        icon: CupertinoIcons.star_fill,
      );
    }
    // 7. Fairy
    if (lower.contains('clefairy') ||
        lower.contains('jigglypuff') ||
        lower.contains('sylveon')) {
      return const ElementColors(
        background: Color(0xFFFFF0F5),
        card: Color(0xFFFCE4EC),
        accent: Color(0xFFC24B74),
        icon: CupertinoIcons.heart_fill,
      );
    }
    // 8. Darkness
    if (lower.contains('umbreon') ||
        lower.contains('darkrai') ||
        lower.contains('gengar')) {
      return const ElementColors(
        background: Color(0xFFEFEFF2),
        card: Color(0xFFE2E4E9),
        accent: Color(0xFF3C4252),
        icon: CupertinoIcons.moon_fill,
      );
    }
    // 9. Steel / Metal
    if (lower.contains('steelix') ||
        lower.contains('scizor') ||
        lower.contains('metagross')) {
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
