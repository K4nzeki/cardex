/// Legal / terms texts shown in Settings → Legal & Terms.
///
/// Kept as plain constants so the wording can be edited without
/// touching widgets. Verified against the codebase: collection and
/// profile data live only in the on-device SQLite database, there is
/// no account, analytics or crash reporting, the app fetches card
/// data and images from TCGdex over the internet, and there is no
/// camera/scanner code in the app.
abstract final class LegalTexts {
  static const String unofficialNotice =
      'Cardex is an unofficial, fan-made companion app. It is not '
      'affiliated with, endorsed, sponsored or approved by Nintendo, '
      'Game Freak, Creatures Inc., or The Pokémon Company. Pokémon '
      'and all related names, images and marks are trademarks of '
      'their respective owners.';

  static const String termsOfUseTitle = 'Terms of Use';

  static const String termsOfUse = '''
Cardex is provided "as is", without warranty of any kind. Use it at
your own risk, for personal, non-commercial use.

Card prices shown in the app are indications only, gathered from
third-party sources. They are not financial advice, and they may be
incomplete, delayed or wrong. Always check the value of a card
yourself before buying, selling or trading.

You are responsible for the cards and data you keep in the app.
''';

  static const String privacyPolicyTitle = 'Privacy Policy';

  static const String privacyPolicy = '''
Your collection and profile are stored only on this device, in the
app's local database. Nothing is uploaded to a Cardex server —
there is no account, no sign-in, and no analytics or crash
reporting in this app.

To show you cards, the app contacts the TCGdex service to load card
data and card images, so those requests go over the internet like
any web request. If you use the optional price lookup, the app
also contacts the PokéWallet service.

This app has no camera or scanner feature, so no camera permission
is used and no photos are taken or processed.
''';

  static const String attributionTitle = 'Open-source & data attribution';

  static const String attributionBody = '''
Card data and card images: TCGdex (https://www.tcgdex.net).

Fallback card images may come from pokemon-tcg-data (PokemonTCG
project, https://github.com/PokemonTCG/pokemon-tcg-data), used at
catalog build time.

Prices, when shown, come from TCGdex pricing data and PokéWallet.

Open-source software licenses for the packages used by this app are
available from the button below.
''';

  static const String licensesButtonLabel = 'Open-source licenses';
}
