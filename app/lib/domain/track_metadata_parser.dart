/// Shared heuristics for cleaning track metadata and recovering real
/// `(artist, title)` pairs when compilation/sampler tracks store
/// `"Artist - Title"` inside the `title` field while `artist`/`album`
/// belong to the sampler itself.
class TrackMetadataParser {
  TrackMetadataParser._();

  static const List<String> compilationMarkers = [
    'top 100',
    'hits',
    'best of',
    'various',
    'compilation',
    'chart',
    'party',
    'bravo',
    'now that',
    'club',
    'unknown',
    'single',
    'sampler',
    'fetenhits',
    'kuschelrock',
    'soundtrack',
    'ost',
  ];

  static const List<String> _samplerArtistMarkers = [
    'unknown artist',
    'various artists',
    'various',
    'sampler',
    'compilation',
    'soundtrack',
    'ost',
    'bravo',
    'top 100',
    'hits',
    'best of',
    'chart',
    'party',
    'club',
    'dj mix',
    'fetenhits',
    'kuschelrock',
    'now that',
  ];

  static final RegExp _leadingDiscTrackPrefix = RegExp(
    r'^\s*(?:(?:cd|disc|disk)\s*\d+\s*[-–—._)]+\s*)?\d{1,3}\s*(?:[\.\-_–—\)]+\s*)+',
    caseSensitive: false,
  );

  static final RegExp _spacedDashSplitter = RegExp(r'\s+[-–—]\s+');

  static final RegExp _alphaChar = RegExp(r'[A-Za-zÀ-ÿ]');

  static final RegExp _versionSuffixPattern = RegExp(
    r'^(?:'
    r'part\b|pt\.?\b|'
    r'remaster(?:ed)?\b|'
    r'radio\s*edit\b|'
    r'live\b|'
    r'remix\b|'
    r'club\s*mix\b|'
    r'extended\b|'
    r'acoustic\b|'
    r'instrumental\b|'
    r'demo\b|'
    r'single\s*version\b|'
    r'album\s*version\b|'
    r'edit\b|'
    r'mix\b|'
    r'version\b|'
    r'mono\b|'
    r'stereo\b|'
    r'bonus\b|'
    r'feat\.?\b|'
    r'ft\.?\b|'
    r'(?:19|20)\d{2}$'
    r')',
    caseSensitive: false,
  );

  /// Strips leading disc/track prefixes such as `"04. "`, `"04 - "`,
  /// `"CD1 - 04. "`, or `"04) "`.
  static String stripTrackPrefix(String input) {
    return input.replaceFirst(_leadingDiscTrackPrefix, '').trim();
  }

  /// Strips parenthetical/bracketed tags and collapses whitespace.
  static String stripBracketedTags(String input) {
    return input
        .replaceAll(RegExp(r'\([^)]*\)'), ' ')
        .replaceAll(RegExp(r'\[[^\]]*\]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// Returns `true` when [artist] looks like a generic sampler, compilation,
  /// or placeholder artist rather than a real performing artist.
  static bool isGenericSamplerArtist(String artist) {
    final a = artist.toLowerCase().trim();
    if (a.isEmpty) return true;
    if (a == 'va' || a == 'v.a.' || a == 'v.a') return true;
    if (RegExp(r'^(?:cd|disc|disk|track)\s*\d+$').hasMatch(a)) return true;
    for (final marker in _samplerArtistMarkers) {
      if (marker == 'ost') {
        if (RegExp(r'\bost\b').hasMatch(a)) return true;
        continue;
      }
      if (a.contains(marker)) return true;
    }
    return false;
  }

  /// Returns `true` when [album] is empty or matches common compilation/sampler names.
  static bool isGenericCompilationAlbum(String album) {
    final a = album.toLowerCase().trim();
    if (a.isEmpty) return true;
    for (final marker in compilationMarkers) {
      if (marker == 'ost') {
        if (RegExp(r'\bost\b').hasMatch(a)) return true;
        continue;
      }
      if (a.contains(marker)) return true;
    }
    return false;
  }

  /// Returns `true` when a trailing dash-separated segment is a version,
  /// edition, or part descriptor rather than a song title.
  static bool isVersionOrPartSuffix(String segment) {
    final clean = stripBracketedTags(segment).trim();
    if (clean.isEmpty) return true;
    return _versionSuffixPattern.hasMatch(clean);
  }

  /// Attempts to split `"Artist - Title"` out of [rawTitle].
  ///
  /// Preserves unspaced hyphens (e.g. `"A-ha"`, `"Blink-182"`) and avoids
  /// mis-splitting genuine title suffixes (e.g. `"Another Brick in the Wall - Part 2"`
  /// or `"Take On Me - Live"`).
  static ({String artist, String title})? splitArtistAndTitleFromTitle(
    String rawTitle,
  ) {
    final core = stripBracketedTags(stripTrackPrefix(rawTitle));
    if (core.isEmpty) return null;

    final parts = core
        .split(_spacedDashSplitter)
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (parts.length < 2) return null;

    // For 3+ parts like "Artist - Song - Radio Edit", drop trailing version suffix.
    if (parts.length >= 3 && isVersionOrPartSuffix(parts.last)) {
      parts.removeLast();
    }
    if (parts.length < 2) return null;

    final left = parts.first.trim();
    final right = parts.sublist(1).join(' - ').trim();
    if (left.length < 2 || right.length < 2) return null;
    if (!_alphaChar.hasMatch(left) || !_alphaChar.hasMatch(right)) return null;
    if (isVersionOrPartSuffix(right)) return null;

    return (artist: left, title: right);
  }
}
