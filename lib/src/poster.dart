import 'package:flutter/material.dart';
import 'data.dart';
import 'design.dart';

typedef OpenPoster = void Function(DramaInfo drama, Object tag);

/// Keep the tap target separate from the artwork that flies to the detail page.
class PosterLink {
  PosterLink(
    BuildContext context,
    this.drama,
    Object source, {
    required this.openDetail,
    required this.openPoster,
    this.radius = 10,
  }) : tag =
           openPoster == null ||
               drama.image.isEmpty ||
               MediaQuery.disableAnimationsOf(context)
           ? null
           : (source, drama.id);

  final DramaInfo drama;
  final ValueChanged<DramaInfo> openDetail;
  final OpenPoster? openPoster;
  final Object? tag;
  final double radius;

  void open() {
    // A network cover may finish loading after the row itself was built.
    if (tag != null &&
        (!drama.image.startsWith('http') || Art.hasPreview(drama.image))) {
      openPoster!(drama, tag!);
    } else {
      openDetail(drama);
    }
  }

  Widget wrap(Widget child) {
    if (tag == null) return child;
    return Hero(
      tag: tag!,
      flightShuttleBuilder: (_, animation, direction, from, to) =>
          AnimatedBuilder(
            animation: animation,
            child: Art(
              drama.image,
              key: const ValueKey('poster-flight'),
              scale: drama.posterScale,
              eager: true,
              cachedOnly: true,
              previewFromCache: true,
            ),
            builder: (_, image) => ClipRRect(
              borderRadius: BorderRadius.circular(
                radius + (22 - radius) * animation.value,
              ),
              child: image,
            ),
          ),
      child: child,
    );
  }
}
