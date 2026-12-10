import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

import '../models/music_source.dart';

const bundledSourceDirectory = 'assets/music_sources/';

/// An empty checkout still supports official playback and user-imported sources.
Future<List<MusicSourceEntry>> loadBundledSources(AssetBundle bundle) async {
  final manifest = await AssetManifest.loadFromAssetBundle(bundle);
  final paths =
      manifest
          .listAssets()
          .where(
            (path) =>
                path.startsWith(bundledSourceDirectory) &&
                !path.substring(bundledSourceDirectory.length).contains('/') &&
                path.toLowerCase().endsWith('.js'),
          )
          .toList()
        ..sort();
  final entries = <MusicSourceEntry>[];
  for (final path in paths) {
    // Keep identities from earlier releases so upgrades preserve edits/deletions.
    final id = switch (path.substring(bundledSourceDirectory.length)) {
      'lx-music-source-paid-1794297286273.js' => 'builtin',
      'xinghai-music-sourcev2.3.18.js' => 'builtin-xinghai',
      _ =>
        'bundled-${sha256.convert(utf8.encode(path)).toString().substring(0, 24)}',
    };
    final script = SourceScript(await bundle.loadString(path));
    entries.add(MusicSourceEntry(id: id, name: script.name, script: script));
  }
  return entries;
}
