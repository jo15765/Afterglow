import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/app_preferences.dart';
import '../utils/tv_theme.dart';
import '../widgets/mode_button.dart';
import '../l10n/l10n.dart';

enum WelcomeChoice {
  skip,
  addPlaylist,

  fromAnotherDevice,
}

class WelcomeAddPlaylistScreen extends StatelessWidget {
  const WelcomeAddPlaylistScreen({super.key, required this.onRespond});

  final void Function(WelcomeChoice choice) onRespond;

  @override
  Widget build(BuildContext context) {
    final palette = context.watch<AppPreferences>().palette;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: buildPaletteColorScheme(palette, Brightness.dark),
        useMaterial3: true,
      ),
      home: Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(

          child: LayoutBuilder(
            builder: (context, constraints) {
              final stacked = constraints.maxWidth < 640 ||
                  MediaQuery.textScalerOf(context).scale(16) > 20;
              final skip = ModeButton(
                label: tr('Skip for now'),
                selected: false,
                onTap: () => onRespond(WelcomeChoice.skip),
              );

              final add = ModeButton(
                label: tr('Add Playlist'),
                selected: false,
                autofocus: true,
                onTap: () => onRespond(WelcomeChoice.addPlaylist),
              );

              final other = ModeButton(
                label: tr('From another device'),
                selected: false,
                onTap: () => onRespond(WelcomeChoice.fromAnotherDevice),
              );
              return SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: Center(
                    child: Padding(
                      padding: EdgeInsets.all(stacked ? 20 : 32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(24),
                            child: Image.asset(
                              'assets/icon/icon_flat.png',
                              width: 96,
                              height: 96,
                              excludeFromSemantics: true,
                            ),
                          ),
                          const SizedBox(height: 20),
                          Text(
                            tr('Hey beautiful Human,'),
                            style: const TextStyle(
                                color: Colors.white70, fontSize: 16),
                            textAlign: TextAlign.center,
                          ),
                          Semantics(
                            header: true,
                            child: Text(
                              tr('Welcome to Afterglow TV'),
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 22,
                                  fontWeight: FontWeight.bold),
                              textAlign: TextAlign.center,
                            ),
                          ),
                          const SizedBox(height: 24),
                          Semantics(
                            header: true,
                            child: Text(
                              tr('Add your first playlist?'),
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold),
                              textAlign: TextAlign.center,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            tr('Add a playlist to kick things off, or skip for now if you just want to browse and discover the app without content.'),
                            style: const TextStyle(color: Colors.white70),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            tr('Already use Afterglow TV on another device? Bring your playlists, favourites and settings here.'),
                            style: const TextStyle(color: Colors.white70),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 28),

                          if (stacked)
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                add,
                                const SizedBox(height: 12),
                                other,
                                const SizedBox(height: 12),
                                skip,
                              ],
                            )
                          else

                            SizedBox(
                              width: 560,
                              child: IntrinsicHeight(
                                child: Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Expanded(child: skip),
                                    const SizedBox(width: 16),
                                    Expanded(child: other),
                                    const SizedBox(width: 16),
                                    Expanded(child: add),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
