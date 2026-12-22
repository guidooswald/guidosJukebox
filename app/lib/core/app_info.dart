/// Single source of truth for display version, build number, and repository URL.
class AppInfo {
  static const String version = '0.1.0';
  static const String buildNumber = '26';
  static const String displayVersion = 'v$version+$buildNumber';
  static const String githubRepoUrl =
      'https://github.com/guidooswald/guidosJukebox';
}
