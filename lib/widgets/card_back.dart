import 'package:cupertino_ui/cupertino_ui.dart';

/// Small circular lock badge overlaid on a locked card back.
class LockedBadge extends StatelessWidget {
  const LockedBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 26,
      height: 26,
      decoration: const BoxDecoration(
        color: Color(0xB3000000),
        shape: BoxShape.circle,
      ),
      child: const Icon(
        CupertinoIcons.lock_fill,
        size: 14,
        color: Color(0xFFFFFFFF),
        semanticLabel: 'Locked',
      ),
    );
  }
}

/// Reusable official Pokémon TCG card back widget (`assets/images/card_back.png`).
/// Fixed aspect ratio 63:88, cover fit, rounded corners (~6% width),
/// with an optional [locked] badge in the bottom-right corner.
class CardBack extends StatelessWidget {
  final bool locked;
  final int? cacheWidth;

  const CardBack({
    super.key,
    this.locked = false,
    this.cacheWidth = 360,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.hasBoundedWidth ? constraints.maxWidth : 140.0;
        final radius = (w * 0.06).clamp(6.0, 16.0);
        
        final image = ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: AspectRatio(
            aspectRatio: 63 / 88,
            child: Image.asset(
              'assets/images/card_back.png',
              cacheWidth: cacheWidth,
              fit: BoxFit.cover,
              gaplessPlayback: true,
            ),
          ),
        );

        if (!locked) return image;

        return Stack(
          fit: StackFit.expand,
          children: [
            image,
            const Positioned(
              right: 6,
              bottom: 6,
              child: LockedBadge(),
            ),
          ],
        );
      },
    );
  }
}
