import 'package:mygo_music_mobile/core/models/charts.dart';
import 'package:mygo_music_mobile/core/models/music.dart';

import 'search_test_support.dart';

final sampleCharts = [
  for (var i = 0; i < 9; i++)
    MusicChart(
      Playlist(
        id: '${100 + i}',
        name: [
          '飙升榜',
          '新歌榜',
          '热歌榜',
          '原创榜',
          '华语音乐榜',
          '独立音乐榜',
          '流行音乐榜',
          '电子音乐榜',
          '民谣音乐榜',
        ][i],
        updateFrequency: '每周更新',
        count: 2,
      ),
      preview: i < 4
          ? const [
              ChartTrack('春日来信', '北山乐队'),
              ChartTrack('山间小路', '南风'),
              ChartTrack('星夜', '北山乐队 / 南风'),
            ]
          : const [],
    ),
];

class ChartsFake extends SearchFake implements ChartsRepository {
  int chartReads = 0;
  Future<List<MusicChart>> Function()? onCharts;
  @override
  Future<List<MusicChart>> charts() async {
    chartReads++;
    return onCharts == null ? sampleCharts : onCharts!();
  }
}
