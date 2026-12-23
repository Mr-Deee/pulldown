import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'bridge.dart';
import 'models.dart';
import 'screens/downloads_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/shortcuts_screen.dart';
import 'theme.dart';

void main() => runApp(const PulldownApp());

class PulldownApp extends StatelessWidget {
  const PulldownApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Pulldown',
        debugShowCheckedModeBanner: false,
        theme: pulldownTheme(Brightness.light),
        darkTheme: pulldownTheme(Brightness.dark),
        home: const Shell(),
      );
}

class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  final _snapshots = Bridge.snapshots();
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    // Only Android and iOS have the native side. Elsewhere the channel never answers (Flutter
    // logs the missing handler instead of failing the stream), so the spinner would never go away.
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return const Scaffold(
        body: Center(child: Text('Pulldown runs on Android phones and iPhones.')),
      );
    }
    return _buildShell(context);
  }

  Widget _buildShell(BuildContext context) => StreamBuilder<Snapshot>(
        stream: _snapshots,
        builder: (context, result) {
          final data = result.data;
          if (data == null) {
            return Scaffold(
              body: Center(
                child: result.hasError
                    ? const Text("Pulldown couldn't start.")
                    : const CircularProgressIndicator(),
              ),
            );
          }
          return Scaffold(
            body: SafeArea(
              bottom: false,
              child: IndexedStack(
                index: _tab,
                children: [
                  DownloadsScreen(data: data),
                  ShortcutsScreen(data: data),
                  SettingsScreen(data: data),
                ],
              ),
            ),
            bottomNavigationBar: NavigationBar(
              selectedIndex: _tab,
              onDestinationSelected: (i) => setState(() => _tab = i),
              destinations: const [
                NavigationDestination(
                  icon: Icon(Icons.download_outlined),
                  selectedIcon: Icon(Icons.download),
                  label: 'Downloads',
                ),
                NavigationDestination(
                  icon: Icon(Icons.ios_share_outlined),
                  selectedIcon: Icon(Icons.ios_share),
                  label: 'Shortcuts',
                ),
                NavigationDestination(
                  icon: Icon(Icons.settings_outlined),
                  selectedIcon: Icon(Icons.settings),
                  label: 'Settings',
                ),
              ],
            ),
          );
        },
      );
}
