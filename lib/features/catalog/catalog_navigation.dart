import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../app/content_scope.dart';
import '../../core/models/music.dart';

Future<void> openSongCatalog(
  BuildContext context,
  WidgetRef ref,
  Song song, {
  required bool artist,
}) async {
  final account = ref.read(accountProvider);
  var artists = song.artists;
  var albumId = song.albumId;
  try {
    if (artist ? artists.isEmpty : albumId.isEmpty) {
      final details = await ref.read(libraryRepositoryProvider).songDetails([
        song.id,
      ]);
      if (!context.mounted) return;
      if (!identical(account, ref.read(accountProvider))) {
        throw const MusicFailure('会话已更改，请重新操作');
      }
      if (details.isNotEmpty) {
        artists = details.first.artists;
        albumId = details.first.albumId;
      }
    }
    if (!context.mounted) return;
    if (!artist) {
      if (albumId.isEmpty) throw const MusicFailure('这首歌暂无可访问的专辑信息');
      context.push('/album/$albumId');
      return;
    }
    if (artists.isEmpty) throw const MusicFailure('这首歌暂无可访问的歌手信息');
    String? id;
    if (artists.length == 1) {
      id = artists.single.id;
    } else {
      id = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        builder: (context) => inheritContentScope(
          context,
          SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .7,
              ),
              child: ListView(
                shrinkWrap: true,
                children: [
                  const Padding(
                    padding: EdgeInsets.all(20),
                    child: Text('选择歌手', style: TextStyle(fontSize: 20)),
                  ),
                  for (final credit in artists)
                    ListTile(
                      key: ValueKey('choose-artist-${credit.id}'),
                      leading: const Icon(Icons.person_outline),
                      title: Text(credit.name),
                      onTap: () => Navigator.pop(context, credit.id),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    if (id != null &&
        context.mounted &&
        identical(account, ref.read(accountProvider))) {
      context.push('/artist/$id');
    }
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error is MusicFailure ? error.message : '暂时无法打开音乐信息，请重试',
          ),
        ),
      );
    }
  }
}
