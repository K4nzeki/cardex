import 'package:cupertino_ui/cupertino_ui.dart';

import '../core/app_theme.dart';

/// Pulsing skeleton placeholder for a single card tile.
///
/// Mirrors the real Browse tile (card artwork + name line + badge line)
/// so the grid doesn't jump when real cards land. The pulse is a soft
/// iOS-style opacity breath; with reduced-motion (disableAnimations) it
/// renders static.
class SkeletonCard extends StatefulWidget {
  const SkeletonCard({super.key});

  @override
  State<SkeletonCard> createState() => _SkeletonCardState();
}

class _SkeletonCardState extends State<SkeletonCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _animate = true;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    _animate = !reduce;
    if (_animate) {
      _controller.repeat(reverse: true);
    } else {
      _controller.stop();
      _controller.value = 0.7;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: AppTheme.tertiaryFill,
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
        const SizedBox(height: 5),
        Container(
          height: 13,
          width: double.infinity,
          decoration: BoxDecoration(
            color: AppTheme.tertiaryFill,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
        const SizedBox(height: 4),
        Container(
          height: 12,
          width: 52,
          decoration: BoxDecoration(
            color: AppTheme.secondaryGrouped,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ],
    );
    if (!_animate) return body;
    return FadeTransition(
      opacity: Tween<double>(begin: 0.45, end: 0.9).animate(
        CurvedAnimation(parent: _controller, curve: Curves.easeInOut),
      ),
      child: body,
    );
  }
}

/// A full 3-column skeleton grid matching the Browse grid delegate
/// (childAspectRatio 0.68, spacing 10/12), shown while the first page
/// of a search loads.
class SkeletonGrid extends StatelessWidget {
  final int count;

  const SkeletonGrid({super.key, this.count = 12});

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        childAspectRatio: 0.68,
        crossAxisSpacing: 10,
        mainAxisSpacing: 12,
      ),
      itemCount: count,
      itemBuilder: (_, _) => const SkeletonCard(),
    );
  }
}

/// Trailing skeleton row shown while the next page loads (infinite
/// scroll): a single row of tiles in grid flow, no scroll hijack.
class SkeletonRow extends StatelessWidget {
  const SkeletonRow({super.key});

  @override
  Widget build(BuildContext context) {
    return const Row(
      children: [
        Expanded(child: AspectRatio(aspectRatio: 0.68, child: SkeletonCard())),
        SizedBox(width: 10),
        Expanded(child: AspectRatio(aspectRatio: 0.68, child: SkeletonCard())),
        SizedBox(width: 10),
        Expanded(child: AspectRatio(aspectRatio: 0.68, child: SkeletonCard())),
      ],
    );
  }
}
