import 'audio_quality.dart';

// Domain values deliberately have no Flutter or platform dependencies.
class ArtistRef {
  const ArtistRef(this.id, this.name);
  final String id;
  final String name;
}

class Song {
  const Song({
    required this.id,
    required this.name,
    required this.artist,
    this.album = '',
    this.albumId = '',
    this.artists = const [],
    this.artwork,
    this.duration,
  });
  final String id;
  final String name;
  final String artist;
  final String album;
  final String albumId;
  final List<ArtistRef> artists;
  final Uri? artwork;
  final Duration? duration;
}

class Playlist {
  const Playlist({
    required this.id,
    required this.name,
    this.artwork,
    this.creator = '',
    this.creatorId = '',
    this.subscribed = false,
    this.specialType = 0,
    this.count = 0,
    this.description = '',
    this.playCount = 0,
    this.updateFrequency = '',
  });
  final String id;
  final String name;
  final Uri? artwork;
  final String creator;
  final String creatorId;
  final bool subscribed;
  final int specialType;
  bool get isLikedSongs => specialType == 5;
  final int count;
  final String description;
  final int playCount;
  final String updateFrequency;

  Playlist copyWith({String? name, String? creatorId, bool? subscribed}) =>
      Playlist(
        id: id,
        name: name ?? this.name,
        artwork: artwork,
        creator: creator,
        creatorId: creatorId ?? this.creatorId,
        subscribed: subscribed ?? this.subscribed,
        specialType: specialType,
        count: count,
        description: description,
        playCount: playCount,
        updateFrequency: updateFrequency,
      );
}

enum DiscoverSection { daily, recommended, charts, featured }

class DiscoverFeed {
  const DiscoverFeed({
    this.dailySongs = const [],
    this.recommendedPlaylists = const [],
    this.charts = const [],
    this.featuredPlaylists = const [],
    this.errors = const {},
    this.personalized = false,
  });
  final List<Song> dailySongs;
  final List<Playlist> recommendedPlaylists;
  final List<Playlist> charts;
  final List<Playlist> featuredPlaylists;
  final Map<DiscoverSection, String> errors;
  final bool personalized;
}

class PlaylistPage {
  const PlaylistPage(this.playlist, this.songs, {required this.total});
  final Playlist playlist;
  final List<Song> songs;
  final int total;
}

class SongPage {
  const SongPage(this.songs, this.total);
  final List<Song> songs;
  final int total;
}

enum SearchCategory {
  songs(1, '单曲', '首单曲'),
  artists(100, '歌手', '位歌手'),
  albums(10, '专辑', '张专辑'),
  playlists(1000, '歌单', '个歌单'),
  users(1002, '用户', '位用户');

  const SearchCategory(this.apiType, this.label, this.unit);
  final int apiType;
  final String label;
  final String unit;
}

class SearchArtist {
  const SearchArtist({required this.id, required this.name, this.artwork});
  final String id;
  final String name;
  final Uri? artwork;
}

class SearchAlbum {
  const SearchAlbum({
    required this.id,
    required this.name,
    this.artwork,
    this.artist = '',
  });
  final String id;
  final String name;
  final Uri? artwork;
  final String artist;
}

class SearchPage {
  const SearchPage({
    this.songs = const [],
    this.artists = const [],
    this.albums = const [],
    this.playlists = const [],
    this.users = const [],
    this.total = 0,
    this.rawCount,
  });
  final List<Song> songs;
  final List<SearchArtist> artists;
  final List<SearchAlbum> albums;
  final List<Playlist> playlists;
  final List<Profile> users;
  final int total;
  final int? rawCount;
  int get consumedCount => rawCount ?? length;

  int get length =>
      songs.length +
      artists.length +
      albums.length +
      playlists.length +
      users.length;
}

class StreamSource {
  const StreamSource(
    this.uri,
    this.quality, {
    this.format,
    this.sourceId,
    this.headers = const {},
    this.isPreview = false,
  });
  final Uri uri;
  final String quality;
  final String? format;
  // 仅用于播放来源标识，不写入持久化队列元数据。
  final String? sourceId;
  // 可选自定义请求头（仅 HTTP/HTTPS 流加载时透传）。
  final Map<String, String> headers;
  // 标识是否为试听片段（如汽水音乐未签名/无权益时的 30~60 秒试听流）。
  final bool isPreview;
}

class Profile {
  const Profile(this.id, this.name, this.artwork);
  final String id;
  final String name;
  final Uri? artwork;
}

class CommentUser {
  const CommentUser({required this.name, this.avatar});
  final String name;
  final Uri? avatar;
}

class SongComment {
  const SongComment({
    required this.id,
    required this.user,
    required this.content,
    required this.createdAt,
    this.likedCount = 0,
    this.liked = false,
    this.replyCount = 0,
    this.repliedUser,
    this.repliedContent,
    this.location = '',
  });
  final String id;
  final CommentUser user;
  final String content;
  final DateTime createdAt;
  final int likedCount;
  final bool liked;
  final int replyCount;
  final String? repliedUser;
  final String? repliedContent;
  final String location;

  SongComment copyWith({bool? liked, int? likedCount}) => SongComment(
    id: id,
    user: user,
    content: content,
    createdAt: createdAt,
    likedCount: likedCount ?? this.likedCount,
    liked: liked ?? this.liked,
    replyCount: replyCount,
    repliedUser: repliedUser,
    repliedContent: repliedContent,
    location: location,
  );
}

class CommentPage {
  const CommentPage({
    this.hot = const [],
    this.comments = const [],
    this.total = 0,
    this.more = false,
  });
  final List<SongComment> hot;
  final List<SongComment> comments;
  final int total;
  final bool more;
}

class MusicFailure implements Exception {
  const MusicFailure(this.message, {this.code});
  final String message;
  final int? code;
  @override
  String toString() => message;
}

abstract interface class MusicRepository {
  Future<DiscoverFeed> discover({bool personalized = false});
  Future<SearchPage> search(
    String query, {
    SearchCategory category = SearchCategory.songs,
    int offset = 0,
  });
  Future<PlaylistPage> playlist(String id, {int offset = 0});
  Future<StreamSource> stream(
    String songId, {
    AudioQuality quality = AudioQuality.exhigh,
  });
  Future<SongLyrics> lyrics(String songId);
}

abstract interface class CommentRepository {
  Future<CommentPage> comments(String songId, {int offset = 0, int limit = 20});
  Future<List<SongComment>> commentReplies(
    String songId,
    String commentId, {
    int limit = 20,
  });
  Future<void> likeComment(String songId, String commentId, bool liked);
  Future<void> publishComment(String songId, String content);
  Future<void> replyComment(String songId, String commentId, String content);
}

abstract interface class LibraryRepository {
  Future<List<Playlist>> userPlaylists(String userId);
  Future<Set<String>> likedSongIds(String userId);
  Future<List<Song>> songDetails(List<String> ids);
  Future<void> setSongLiked(String songId, bool liked);
}

abstract interface class PlaylistEditingRepository {
  Future<Playlist> createPlaylist(String name);
  Future<void> renamePlaylist(String id, String name);
  Future<void> deletePlaylist(String id);
  Future<void> changePlaylistSongs(
    String id,
    List<String> songIds, {
    required bool add,
  });
  Future<void> setPlaylistSubscribed(String id, bool subscribed);
}

bool canEditPlaylist(Playlist playlist, Profile? profile) =>
    profile != null &&
    playlist.creatorId == profile.id &&
    !playlist.subscribed &&
    !playlist.isLikedSongs;

class SongLyrics {
  const SongLyrics({this.lrc = '', this.yrc = ''});
  final String lrc;
  final String yrc;
}

class LyricWord {
  const LyricWord(this.text, this.start, this.end);
  final String text;
  final Duration start;
  final Duration end;

  double progress(Duration position) {
    if (position < start) return 0;
    if (position >= end || end <= start) return 1;
    return (position - start).inMicroseconds / (end - start).inMicroseconds;
  }
}

class LyricLine {
  const LyricLine(this.time, this.text, {this.words = const [], this.end});
  final Duration time;
  final String text;
  final List<LyricWord> words;
  final Duration? end;
}

List<LyricLine> parseLyrics(String source, {String yrc = ''}) {
  final timed = _parseYrc(yrc);
  if (timed.isNotEmpty) return timed;
  final result = <LyricLine>[];
  final tag = RegExp(r'\[(\d+):(\d{2})(?:[.:](\d{1,3}))?\]');
  var offset = 0;
  final offsetMatch = RegExp(r'\[offset:([+-]?\d+)\]').firstMatch(source);
  if (offsetMatch != null) offset = int.parse(offsetMatch[1]!);
  for (final row in source.split('\n')) {
    final matches = tag.allMatches(row).toList();
    if (matches.isEmpty) continue;
    final words = row.substring(matches.last.end).trim();
    if (words.isEmpty) continue;
    for (final match in matches) {
      final fraction = (match[3] ?? '').padRight(3, '0');
      final ms =
          int.parse(match[1]!) * 60000 +
          int.parse(match[2]!) * 1000 +
          int.parse(fraction) +
          offset;
      result.add(LyricLine(Duration(milliseconds: ms < 0 ? 0 : ms), words));
    }
  }
  result.sort((a, b) => a.time.compareTo(b.time));
  return List.unmodifiable(result);
}

List<LyricLine> _parseYrc(String source) {
  final result = <LyricLine>[];
  final header = RegExp(r'^\[(\d+),(\d+)\]');
  final marker = RegExp(r'\((\d+),(\d+),\d+\)');
  for (final raw in source.split('\n')) {
    final row = raw.trim();
    final line = header.firstMatch(row);
    if (line == null) continue; // JSON credits are not timed lyrics.
    final lineStart = int.tryParse(line[1]!);
    final lineLength = int.tryParse(line[2]!);
    if (lineStart == null || lineLength == null) continue;
    final content = row.substring(line.end);
    final matches = marker.allMatches(content).toList();
    if (matches.isEmpty ||
        content.substring(0, matches.first.start).trim().isNotEmpty) {
      continue;
    }
    final words = <LyricWord>[];
    var valid = true;
    for (var i = 0; i < matches.length; i++) {
      final match = matches[i];
      final text = content.substring(
        match.end,
        i + 1 < matches.length ? matches[i + 1].start : content.length,
      );
      if (text.isEmpty) continue;
      final wordStart = int.tryParse(match[1]!);
      final wordLength = int.tryParse(match[2]!);
      if (wordStart == null || wordLength == null) {
        valid = false;
        break;
      }
      final start = Duration(milliseconds: wordStart);
      words.add(
        LyricWord(text, start, start + Duration(milliseconds: wordLength)),
      );
    }
    final text = words.map((word) => word.text).join();
    if (!valid || text.trim().isEmpty) continue;
    final start = Duration(milliseconds: lineStart);
    result.add(
      LyricLine(
        start,
        text,
        words: List.unmodifiable(words),
        end: start + Duration(milliseconds: lineLength),
      ),
    );
  }
  result.sort((a, b) => a.time.compareTo(b.time));
  return List.unmodifiable(result);
}

String formatTime(Duration value) {
  final seconds = value.inSeconds < 0 ? 0 : value.inSeconds;
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}
