import 'music.dart';

/// 汽水音乐听歌模式（常用场景模式，参考 sodam-main）。
class SodaSceneMode {
  const SodaSceneMode({
    required this.id,
    required this.name,
    this.sceneModeId = -1,
    this.preferenceMode = '',
    this.subQueueType = '',
    this.artwork,
  });

  final String id;
  final String name;
  final int sceneModeId;
  final String preferenceMode;
  final String subQueueType;
  final Uri? artwork;

  bool get isLocal => sceneModeId < 0 && preferenceMode.isNotEmpty;
}

/// 汽水音乐探索卡片（歌单卡或电台卡，参考 sodam-main 探索更多新模式）。
class SodaDiscoverCard {
  const SodaDiscoverCard({
    required this.id,
    required this.title,
    this.subtitle = '',
    this.artwork,
    this.isRadio = false,
    this.trackCount = 0,
    this.rawRadioId = '',
  });

  final String id;
  final String title;
  final String subtitle;
  final Uri? artwork;
  final bool isRadio;
  final int trackCount;
  final String rawRadioId;
}

/// 汽水探索卡片分页数据。
class SodaDiscoverCardPage {
  const SodaDiscoverCardPage({
    required this.cards,
    required this.hasMore,
    this.exposedRadioIds = const [],
  });

  final List<SodaDiscoverCard> cards;
  final bool hasMore;
  final List<String> exposedRadioIds;
}

/// 汽水音乐首页扩展能力接口（独立于 Flutter 与网络实现）。
abstract interface class SodaDiscoverRepository {
  Future<List<SodaSceneMode>> fetchSodaScenes();
  Future<SodaDiscoverCardPage> fetchSodaDiscoverCards();
  Future<SodaDiscoverCardPage> fetchSodaDiscoverCardsMore(
    List<String> exposedRadioIds,
  );
  Future<List<Song>> fetchSodaSceneTracks(SodaSceneMode mode);
  Future<List<Song>> fetchSodaRadioTracks(String radioId);
}
