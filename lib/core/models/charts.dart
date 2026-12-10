import 'music.dart';

// Chart previews have titles and artists, but no playable song identity.
class ChartTrack {
  const ChartTrack(this.name, this.artist);
  final String name;
  final String artist;
}

class MusicChart {
  const MusicChart(this.playlist, {this.preview = const []});
  final Playlist playlist;
  final List<ChartTrack> preview;
}

abstract interface class ChartsRepository {
  Future<List<MusicChart>> charts();
}
