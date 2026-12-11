import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/app_preferences.dart';
import '../services/epg_service.dart';
import '../services/playlist_manager.dart';
import '../utils/tv_theme.dart';
import '../widgets/mode_button.dart';
import '../l10n/l10n.dart';

Widget _laneProgress(PlaylistManager playlist, EpgService? guide) {
  Widget row(String label, int count, int percent) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          SizedBox(
            width: 22,
            height: 22,
            child: percent >= 100
                ? const Icon(Icons.check_circle, color: Colors.white70, size: 22)
                : const CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              '${_grouped(count)}  $label',
              style: const TextStyle(
                  color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600),
            ),
          ),
          Text(
            '$percent%',
            style: const TextStyle(color: Colors.white70, fontSize: 16),
          ),
        ],
      ),
    );
  }

  final percent = playlist.catalogPercent;
  return Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      const Icon(Icons.cloud_done_outlined, color: Colors.white70, size: 48),
      const SizedBox(height: 16),
      Text(
        tr('Account validated'),
        style: const TextStyle(
            color: Colors.white, fontSize: 22, fontWeight: FontWeight.bold),
      ),
      const SizedBox(height: 8),
      Text(
        '$percent%',
        style: const TextStyle(
            color: Colors.white, fontSize: 40, fontWeight: FontWeight.bold),
      ),
      const SizedBox(height: 8),
      Text(
        playlist.loadingPhase ?? tr('Pulling your channels'),
        style: const TextStyle(color: Colors.white70),
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: 20),
      SizedBox(
        width: 420,
        child: Column(
          children: [
            row(tr('Live Channels'), playlist.liveCount, playlist.livePercent),
            row(tr('VOD Movies'), playlist.movieCount, playlist.moviePercent),
            row(tr('VOD TV Shows'), playlist.showCount, playlist.showPercent),
            if (guide != null)
              row(
                tr('Guide'),
                guide.channelsWithGuide,
                guide.channelsWithGuide > 0 ? 100 : 0,
              ),
          ],
        ),
      ),
      const SizedBox(height: 20),
      SizedBox(
        width: 420,
        child: LinearProgressIndicator(value: percent / 100),
      ),
    ],
  );
}

String _grouped(int n) {
  final s = '$n';
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

class CatalogSyncBody extends StatelessWidget {
  const CatalogSyncBody({super.key, required this.playlist, this.footer});

  final PlaylistManager playlist;

  final String? footer;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: ListenableBuilder(
            listenable: Listenable.merge([
              playlist,
              playlist.laneClock,
              guideServiceOf(context),
            ].whereType<Listenable>()),
            builder: (context, _) {
              if (playlist.catalogLanes) {
                return _laneProgress(playlist, guideServiceOf(context));
              }
              final total = playlist.warmCatalogTotal;
              final done = playlist.warmCatalogDone;
              final hasProgress = total > 0;
              final fileCount = playlist.downloadCount;
              final countingFile = fileCount > 0 && !hasProgress;
              final percent = countingFile
                  ? playlist.downloadPercent
                  : (hasProgress
                      ? (done * 100 / total).round()
                      : playlist.downloadPercent);
              final count = countingFile
                  ? fileCount
                  : (hasProgress ? done : fileCount);
              final of = countingFile ? null : (hasProgress ? total : null);
              final fraction = percent == null
                  ? (hasProgress ? (done / total).clamp(0.0, 1.0) : null)
                  : (percent / 100).clamp(0.0, 1.0);
              final phase = playlist.loadingPhase ??
                  (hasProgress
                      ? tr('Loading movies & TV shows...')
                      : tr('Connecting to server...'));
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.cloud_sync_outlined,
                      color: Colors.white70, size: 48),
                  const SizedBox(height: 24),
                  if (percent != null) ...[
                    Text(
                      '$percent%',
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 40,
                          fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                  ],
                  if (count > 0)
                    Text(
                      of == null
                          ? _grouped(count)
                          : '${_grouped(count)} / ${_grouped(of)}',
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w600),
                    ),
                  const SizedBox(height: 12),
                  Text(
                    tr('Updating Content'),
                    style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 16,
                        fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    phase,
                    style: const TextStyle(color: Colors.white70),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: 260,
                    child: LinearProgressIndicator(value: fraction),
                  ),
                  if (footer != null) ...[
                    const SizedBox(height: 32),
                    Text(
                      footer!,
                      style:
                          const TextStyle(color: Colors.white38, fontSize: 12),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class CatalogSyncScreen extends StatelessWidget {
  const CatalogSyncScreen({super.key, required this.playlist, this.onBack});

  final PlaylistManager playlist;

  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {

    final palette = context.watch<AppPreferences>().palette;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: buildPaletteColorScheme(palette, Brightness.dark),
        useMaterial3: true,
      ),

      home: PopScope(
        canPop: onBack == null,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) onBack?.call();
        },
        child: Scaffold(
          backgroundColor: Colors.black,
          body: CatalogSyncBody(
            playlist: playlist,
            footer: [
              tr('This happens every few days to keep your catalog current — everyday launches open straight in.'),
              if (onBack != null)
                tr('Press Back to use the app now. Movies and TV Shows keep updating behind it.'),
            ].join('\n'),
          ),
        ),
      ),
    );
  }
}

EpgService? guideServiceOf(BuildContext context) {
  try {
    return context.read<EpgService>();
  } on ProviderNotFoundException {
    return null;
  }
}

void refreshGuideAfterContentUpdate(EpgService? epg) {
  if (epg == null) return;
  debugPrint('ContentUpdate: guide refresh after Update Content');
  unawaited(epg.refreshAll());
}

Future<bool> confirmAndRunFullCatalogSync(
    BuildContext context, PlaylistManager playlist,
    {Future<void> Function()? beforeRun}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(tr('Update content now?')),
      content: Text(
        tr('Re-checks every visible category for new content. This can take a few minutes on a large catalog.'),
      ),

      actions: [
        ModeButton(
            label: tr('Cancel'),
            selected: false,
            onTap: () => Navigator.of(context).pop(false)),
        ModeButton(
            label: tr('Update'),
            selected: false,
            onTap: () => Navigator.of(context).pop(true)),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return false;
  final epg = guideServiceOf(context);
  if (beforeRun != null) await beforeRun();
  if (!context.mounted) return false;

  final syncFuture = playlist.runFullCatalogSync();
  if (!context.mounted) return false;
  await runBehindProgressPage(
    Navigator.of(context),
    syncFuture,
    (_) => Scaffold(
        backgroundColor: Colors.black,
        body: CatalogSyncBody(playlist: playlist)),
  );
  refreshGuideAfterContentUpdate(epg);
  return true;
}

Future<T> runBehindProgressPage<T>(
    NavigatorState navigator, Future<T> work, WidgetBuilder page) async {
  final progress = MaterialPageRoute<void>(builder: page);
  unawaited(navigator.push(progress));
  try {
    return await work;
  } finally {
    if (navigator.mounted && progress.isActive) {
      if (progress.isCurrent) {
        navigator.pop();
      } else {
        navigator.removeRoute(progress);
      }
    }
  }
}
