/// 应用版本信息（独立于 Flutter 与原生通道）。
class AppVersionInfo {
  const AppVersionInfo({
    required this.version,
    required this.buildNumber,
    this.supportedAbis = const [],
  });

  final String version;
  final int buildNumber;
  final List<String> supportedAbis;

  String get display => 'v$version ($buildNumber)';

  bool get prefersArm64 =>
      supportedAbis.any((abi) => abi.toLowerCase().contains('arm64'));
}

/// 单个平台的可下载安装包描述。
class ReleaseAsset {
  const ReleaseAsset({required this.url, this.sha256 = '', this.size = 0});

  final String url;
  final String sha256;
  final int size;

  static ReleaseAsset? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final url = (raw['url']?.toString() ?? '').trim();
    if (url.isEmpty) return null;
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https') return null;
    return ReleaseAsset(
      url: url,
      sha256: (raw['sha256']?.toString() ?? '').trim().toLowerCase(),
      size: (raw['size'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 远端 `latest.json` 更新清单模型。
class AppUpdateInfo {
  const AppUpdateInfo({
    required this.version,
    required this.buildNumber,
    required this.changelog,
    required this.releaseUrl,
    this.publishedAt = '',
    this.force = false,
    this.platforms = const {},
  });

  final String version;
  final int buildNumber;
  final String changelog;
  final String releaseUrl;
  final String publishedAt;
  final bool force;
  final Map<String, ReleaseAsset> platforms;

  static AppUpdateInfo? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final version = (raw['version']?.toString() ?? '').trim();
    final buildNumber = (raw['buildNumber'] as num?)?.toInt() ?? 0;
    if (version.isEmpty) return null;
    final platforms = <String, ReleaseAsset>{};
    final rawPlatforms = raw['platforms'];
    if (rawPlatforms is Map) {
      for (final entry in rawPlatforms.entries) {
        final key = entry.key?.toString().trim() ?? '';
        final asset = ReleaseAsset.fromJson(entry.value);
        if (key.isNotEmpty && asset != null) {
          platforms[key] = asset;
        }
      }
    }
    final releaseUrl = (raw['releaseUrl']?.toString() ?? '').trim();
    return AppUpdateInfo(
      version: version,
      buildNumber: buildNumber,
      changelog: (raw['changelog']?.toString() ?? '').trim(),
      releaseUrl: releaseUrl,
      publishedAt: (raw['publishedAt']?.toString() ?? '').trim(),
      force: raw['force'] == true,
      platforms: platforms,
    );
  }
}

/// 语义化版本号比较：返回 >0 表示 a > b，0 表示相等，<0 表示 a < b。
int compareSemver(String a, String b) {
  List<int> parse(String raw) {
    final cleaned = raw
        .trim()
        .replaceFirst(RegExp(r'^[vV]'), '')
        .split('+')
        .first;
    return cleaned
        .split('.')
        .map(
          (part) => int.tryParse(part.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0,
        )
        .toList();
  }

  final pa = parse(a);
  final pb = parse(b);
  final len = pa.length > pb.length ? pa.length : pb.length;
  for (var i = 0; i < len; i++) {
    final va = i < pa.length ? pa[i] : 0;
    final vb = i < pb.length ? pb[i] : 0;
    if (va != vb) return va.compareTo(vb);
  }
  return 0;
}

/// 判断远端清单是否比当前已安装版本更新。
bool isNewerUpdate(AppVersionInfo current, AppUpdateInfo remote) {
  final cmp = compareSemver(remote.version, current.version);
  if (cmp != 0) return cmp > 0;
  return remote.buildNumber > current.buildNumber;
}
