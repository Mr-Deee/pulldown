import 'dart:io';

import 'package:flutter/material.dart';

import '../models.dart';
import '../theme.dart';

/// The thumbnail is the progress bar: its color is pulled down over a gray copy as bytes arrive.
class PullThumb extends StatelessWidget {
  const PullThumb(this.job, {super.key});

  final Job job;

  static const _gray = ColorFilter.matrix(<double>[
    0.2126, 0.7152, 0.0722, 0, 0, //
    0.2126, 0.7152, 0.0722, 0, 0, //
    0.2126, 0.7152, 0.0722, 0, 0, //
    0, 0, 0, 1, 0,
  ]);

  @override
  Widget build(BuildContext context) {
    final target = job.status == JobStatus.done ? 1.0 : job.progress;
    final still = MediaQuery.of(context).disableAnimations;
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: 104,
          height: 78,
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: target),
            duration: still ? Duration.zero : const Duration(milliseconds: 350),
            builder: (context, p, _) => Stack(
              fit: StackFit.expand,
              children: [
                if (p < 1)
                  Opacity(
                    opacity: 0.45,
                    child: ColorFiltered(colorFilter: _gray, child: _picture(context)),
                  ),
                ClipRect(clipper: _TopPart(p), child: _picture(context)),
                if (p > 0 && p < 1)
                  Positioned(
                    top: 78 * p - 1.5,
                    left: 0,
                    right: 0,
                    height: 3,
                    child: const ColoredBox(color: pullLine),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _picture(BuildContext context) {
    final blank = _Blank(audio: job.spec.isAudio);
    if (job.thumb.isEmpty) return blank;
    Widget failed(BuildContext _, Object __, StackTrace? ___) => blank;
    return job.thumb.startsWith('http')
        ? Image.network(job.thumb,
            fit: BoxFit.cover, cacheWidth: 360, gaplessPlayback: true, errorBuilder: failed)
        : Image.file(File(job.thumb),
            fit: BoxFit.cover, cacheWidth: 360, gaplessPlayback: true, errorBuilder: failed);
  }
}

class _Blank extends StatelessWidget {
  const _Blank({required this.audio});

  final bool audio;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: scheme.primary,
      child: Icon(audio ? Icons.music_note : Icons.play_arrow, color: scheme.onPrimary, size: 32),
    );
  }
}

class _TopPart extends CustomClipper<Rect> {
  const _TopPart(this.fraction);

  final double fraction;

  @override
  Rect getClip(Size size) => Rect.fromLTWH(0, 0, size.width, size.height * fraction);

  @override
  bool shouldReclip(_TopPart old) => old.fraction != fraction;
}
