import 'package:opencv_dart/opencv_dart.dart' as cv;

enum ArtLayout { standard, vintage, fullArt }

extension ArtLayoutValue on ArtLayout {
  int get value => switch (this) {
    ArtLayout.standard => 0,
    ArtLayout.vintage => 1,
    ArtLayout.fullArt => 2,
  };

  static ArtLayout fromValue(int value) => switch (value) {
    1 => ArtLayout.vintage,
    2 => ArtLayout.fullArt,
    _ => ArtLayout.standard,
  };

  static ArtLayout fromCatalog(String? rarity, String? releaseDate) {
    final rarityLower = (rarity ?? '').toLowerCase();
    const fullArtTokens = [
      'illustration rare',
      'special illustration rare',
      'full art',
      'alternate art',
      'gold',
      'hyper rare',
      'secret rare',
      'shiny rare',
      'ultra rare',
      'rare v',
    ];
    if (fullArtTokens.any(rarityLower.contains)) return ArtLayout.fullArt;
    if ((releaseDate ?? '').isNotEmpty &&
        releaseDate!.compareTo('2007-01-01') < 0) {
      return ArtLayout.vintage;
    }
    return ArtLayout.standard;
  }
}

abstract final class ArtCropper {
  static cv.Mat cropArt(cv.Mat rectifiedBgr, ArtLayout layout) {
    final (x0, y0, x1, y1) = switch (layout) {
      ArtLayout.standard => (0.07, 0.11, 0.93, 0.50),
      ArtLayout.vintage => (0.09, 0.10, 0.91, 0.50),
      ArtLayout.fullArt => (0.08, 0.08, 0.92, 0.92),
    };
    final left = (x0 * rectifiedBgr.width).floor();
    final top = (y0 * rectifiedBgr.height).floor();
    final right = (x1 * rectifiedBgr.width).ceil();
    final bottom = (y1 * rectifiedBgr.height).ceil();
    return cv.Mat.fromMat(
      rectifiedBgr,
      roi: cv.Rect(left, top, right - left, bottom - top),
    );
  }
}
