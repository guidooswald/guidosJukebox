import 'package:material_ui/material_ui.dart';

import '../../core/models/playback_state.dart';
import '../core/jukebox_themes.dart';

/// Responsive header bar for the audio visualizer that degrades lyrics controls and
/// preset segments to compact icon-only buttons when horizontal space is tight.
class VisualizerHeaderBar extends StatelessWidget {
  const VisualizerHeaderBar({
    super.key,
    required this.activePreset,
    required this.onSelectPreset,
    required this.onToggleLyrics,
    required this.onSearchLyrics,
    this.compact = false,
    this.showLyrics = true,
    this.autoHiddenNoLyrics = false,
    this.hasCurrentTrack = false,
  });

  final VisualizerPreset activePreset;
  final ValueChanged<VisualizerPreset> onSelectPreset;
  final VoidCallback onToggleLyrics;
  final VoidCallback? onSearchLyrics;
  final bool compact;
  final bool showLyrics;
  final bool autoHiddenNoLyrics;
  final bool hasCurrentTrack;

  static IconData iconForPreset(VisualizerPreset preset) {
    switch (preset) {
      case VisualizerPreset.studioSpectrum:
        return Icons.equalizer;
      case VisualizerPreset.oscilloscopeWave:
        return Icons.show_chart;
      case VisualizerPreset.turntableHalo:
        return Icons.album_outlined;
    }
  }

  static double _measureTextWidth(
    String text,
    TextStyle style,
    TextScaler textScaler,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: 1,
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
    )..layout();
    return painter.width;
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.palette;
    final textScaler = MediaQuery.textScalerOf(context);
    final headerStyle = TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.7,
      color: pal.textMuted,
    );
    const btnTextStyle = TextStyle(fontSize: 11);
    const pillTextStyle = TextStyle(
      fontSize: 10.5,
      fontFamily: 'monospace',
      fontWeight: FontWeight.w700,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        final headerLabelW = !compact
            ? _measureTextWidth('AUDIO VISUALIZER', headerStyle, textScaler) + 10
            : 0.0;

        final searchTextW = (hasCurrentTrack && onSearchLyrics != null && !showLyrics)
            ? _measureTextWidth('Search Lyrics', btnTextStyle, textScaler) + 40
            : 0.0;
        final toggleOrPillTextW = autoHiddenNoLyrics
            ? _measureTextWidth('No Lyrics', pillTextStyle, textScaler) + 20
            : _measureTextWidth(
                  showLyrics ? 'Hide Lyrics' : 'Show Lyrics',
                  btnTextStyle,
                  textScaler,
                ) +
                40;
        final lyricsTextGap = searchTextW > 0 ? 6.0 : 0.0;
        final lyricsTextW = searchTextW + lyricsTextGap + toggleOrPillTextW;

        final lyricsIconCount =
            (hasCurrentTrack && onSearchLyrics != null && !showLyrics ? 1 : 0) + 1;
        final lyricsIconW = lyricsIconCount * 30.0 + (lyricsIconCount - 1) * 6.0;

        final widestPresetLabelW = VisualizerPreset.values
            .map((p) => _measureTextWidth(p.label, btnTextStyle, textScaler))
            .fold<double>(0.0, (a, b) => a > b ? a : b);
        final presetTextW =
            (widestPresetLabelW + 20.0) * VisualizerPreset.values.length + 4.0;
        const presetIconW = 32.0 * 3 + 4.0;

        final useIconPresets =
            maxWidth < (headerLabelW + lyricsTextW + presetTextW + 16);
        final showHeaderLabel = !compact &&
            maxWidth >= (headerLabelW + lyricsIconW + presetIconW + 20);
        final effectiveHeaderW = showHeaderLabel ? headerLabelW : 0.0;
        final useIconLyrics = maxWidth <
            (effectiveHeaderW +
                lyricsTextW +
                (useIconPresets ? presetIconW : presetTextW) +
                16);

        return Row(
          children: [
            if (showHeaderLabel) ...[
              Flexible(
                child: Text(
                  'AUDIO VISUALIZER',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: headerStyle,
                ),
              ),
              const SizedBox(width: 8),
            ],
            const Spacer(),
            if (autoHiddenNoLyrics) ...[
              if (hasCurrentTrack && onSearchLyrics != null) ...[
                _buildSearchLyricsButton(useIcon: useIconLyrics),
                const SizedBox(width: 6),
              ],
              _buildNoLyricsIndicator(pal, useIcon: useIconLyrics),
            ] else ...[
              if (!showLyrics && hasCurrentTrack && onSearchLyrics != null) ...[
                _buildSearchLyricsButton(useIcon: useIconLyrics),
                const SizedBox(width: 6),
              ],
              _buildToggleLyricsButton(useIcon: useIconLyrics),
            ],
            const SizedBox(width: 8),
            _buildPresetSegmentedControl(
              pal,
              useIconPresets: useIconPresets,
              btnTextStyle: btnTextStyle,
            ),
          ],
        );
      },
    );
  }

  Widget _buildPresetSegmentedControl(
    JukeboxPalette pal, {
    required bool useIconPresets,
    required TextStyle btnTextStyle,
  }) {
    const presets = VisualizerPreset.values;
    return Container(
      height: 30,
      decoration: BoxDecoration(
        color: pal.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: pal.border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < presets.length; i++) ...[
              if (i > 0) Container(width: 1, height: 30, color: pal.border),
              _buildPresetSegment(
                pal,
                preset: presets[i],
                selected: presets[i] == activePreset,
                useIcon: useIconPresets,
                textStyle: btnTextStyle,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPresetSegment(
    JukeboxPalette pal, {
    required VisualizerPreset preset,
    required bool selected,
    required bool useIcon,
    required TextStyle textStyle,
  }) {
    final fg = selected ? pal.accent : pal.textSecondary;
    final bg = selected ? pal.accent.withValues(alpha: 0.16) : Colors.transparent;
    return Tooltip(
      message: preset.label,
      child: InkWell(
        onTap: () => onSelectPreset(preset),
        child: Container(
          height: 30,
          width: useIcon ? 32 : null,
          padding: useIcon
              ? EdgeInsets.zero
              : const EdgeInsets.symmetric(horizontal: 10),
          alignment: Alignment.center,
          color: bg,
          child: useIcon
              ? Icon(iconForPreset(preset), size: 16, color: fg)
              : Text(
                  preset.label,
                  maxLines: 1,
                  softWrap: false,
                  style: textStyle.copyWith(
                    color: fg,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
        ),
      ),
    );
  }

  Widget _buildSearchLyricsButton({required bool useIcon}) {
    if (useIcon) {
      return Tooltip(
        message: 'Search Lyrics',
        child: SizedBox(
          width: 30,
          height: 30,
          child: OutlinedButton(
            onPressed: onSearchLyrics,
            style: OutlinedButton.styleFrom(
              padding: EdgeInsets.zero,
              minimumSize: const Size(30, 30),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Icon(Icons.lyrics_outlined, size: 14),
          ),
        ),
      );
    }
    return OutlinedButton.icon(
      onPressed: onSearchLyrics,
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        minimumSize: const Size(0, 30),
        visualDensity: VisualDensity.compact,
      ),
      icon: const Icon(Icons.lyrics_outlined, size: 14),
      label: const Text(
        'Search Lyrics',
        style: TextStyle(fontSize: 11),
      ),
    );
  }

  Widget _buildToggleLyricsButton({required bool useIcon}) {
    final tooltip = showLyrics ? 'Hide Lyrics' : 'Show Lyrics';
    final icon = showLyrics
        ? Icons.subtitles_off_outlined
        : Icons.subtitles_outlined;

    if (useIcon) {
      return Tooltip(
        message: tooltip,
        child: SizedBox(
          width: 30,
          height: 30,
          child: OutlinedButton(
            onPressed: onToggleLyrics,
            style: OutlinedButton.styleFrom(
              padding: EdgeInsets.zero,
              minimumSize: const Size(30, 30),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Icon(icon, size: 14),
          ),
        ),
      );
    }
    return OutlinedButton.icon(
      onPressed: onToggleLyrics,
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        minimumSize: const Size(0, 30),
        visualDensity: VisualDensity.compact,
      ),
      icon: Icon(icon, size: 14),
      label: Text(
        tooltip,
        style: const TextStyle(fontSize: 11),
      ),
    );
  }

  Widget _buildNoLyricsIndicator(JukeboxPalette pal, {required bool useIcon}) {
    if (useIcon) {
      return Tooltip(
        message: 'No Lyrics',
        child: Container(
          width: 30,
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: pal.raised,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: pal.border),
          ),
          child: Icon(
            Icons.subtitles_off_outlined,
            size: 14,
            color: pal.textSecondary,
          ),
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: pal.raised,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: pal.border),
      ),
      child: Text(
        'No Lyrics',
        style: TextStyle(
          fontSize: 10.5,
          fontFamily: 'monospace',
          fontWeight: FontWeight.w700,
          color: pal.textSecondary,
        ),
      ),
    );
  }
}
