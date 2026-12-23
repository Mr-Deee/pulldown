import 'package:flutter/material.dart';

import '../bridge.dart';
import '../models.dart';
import '../widgets/common.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.data});

  final Snapshot data;

  // Google blocks sign-in from inside other apps, so YouTube can't be offered here.
  static const _sites = {
    'instagram.com': 'Instagram',
    'facebook.com': 'Facebook',
    'tiktok.com': 'TikTok',
    'x.com': 'X',
  };
  static const _limits = {1: 'First video only', 10: 'Up to 10', 50: 'Up to 50', 0: 'All of them'};
  static const _edge = EdgeInsets.symmetric(horizontal: 20);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget heading(String title, String text) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                text,
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        );

    final others = data.logins.where((d) => !_sites.containsKey(d));
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        const PageTitle('Settings'),
        ListTile(
          contentPadding: _edge,
          title: const Text('Links with several videos'),
          subtitle: Text(_limits[data.maxItems] ?? 'Up to ${data.maxItems}'),
          trailing: PopupMenuButton<int>(
            tooltip: 'Change',
            icon: const Icon(Icons.expand_more),
            initialValue: data.maxItems,
            onSelected: (v) => attempt(context, () => Bridge.setMaxItems(v)),
            itemBuilder: (_) => [
              for (final e in _limits.entries)
                PopupMenuItem(value: e.key, child: Text(e.value)),
            ],
          ),
        ),
        _option(
          context,
          title: 'Video file type',
          key: 'videoFormat',
          current: data.videoFormat,
          options: {for (final f in videoFormats) f: formatLabel(f)},
          note: 'MP4 plays everywhere. MOV, MKV, WEBM and AVI are converted on your phone when the '
              'site uses another type, which takes longer. Original keeps whatever the site sends.',
        ),
        _option(
          context,
          title: 'Audio file type',
          key: 'audioFormat',
          current: data.audioFormat,
          options: {for (final f in audioFormats) f: formatLabel(f)},
          note: 'Used for audio-only downloads. MP3 and M4A play everywhere; WAV and FLAC are '
              'lossless and large.',
        ),
        _option(
          context,
          title: 'Audio language',
          key: 'audioLanguage',
          current: data.audioLanguage,
          options: audioLanguages,
          note: 'For videos with dubbed soundtracks in several languages. If the language you pick '
              "isn't offered, you get the original.",
        ),
        ListTile(
          contentPadding: _edge,
          title: const Text('Download engine'),
          subtitle: Text(data.engineBusy ? 'Updating' : 'yt-dlp ${data.engineVersion}'),
          trailing: TextButton(
            onPressed: data.engineBusy ? null : () => _update(context),
            child: const Text('Update'),
          ),
        ),
        heading(
          'Site logins',
          'Only needed for posts that require an account. Your login stays on this phone. '
              'Sites can restrict accounts that download a lot, so go easy.',
        ),
        for (final MapEntry(key: domain, value: name) in _sites.entries)
          _SiteTile(name: name, domain: domain, signedIn: data.logins.contains(domain)),
        for (final d in others) _SiteTile(name: d, domain: d, signedIn: true),
        ListTile(
          contentPadding: _edge,
          title: const Text('Another site'),
          trailing: const Icon(Icons.add),
          onTap: () => _otherSite(context),
        ),
        heading(
          'Please download fairly',
          'Save your own videos, or ones you have permission to keep. '
              "Copy-protected streams such as Netflix can't be downloaded.",
        ),
      ],
    );
  }

  Widget _option(
    BuildContext context, {
    required String title,
    required String key,
    required String current,
    required Map<String, String> options,
    String? note,
  }) =>
      ListTile(
        contentPadding: _edge,
        title: Text(title),
        subtitle: Text(options[current] ?? current),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          final value = await pickOption(
            context,
            title: title,
            options: options,
            current: current,
            note: note,
          );
          if (value != null && context.mounted) {
            await attempt(context, () => Bridge.setOption(key, value));
          }
        },
      );

  Future<void> _update(BuildContext context) async {
    final newer = await attempt(context, Bridge.updateEngine);
    if (newer != null && context.mounted) {
      say(context, newer ? 'Engine updated' : 'You already have the latest engine');
    }
  }

  Future<void> _otherSite(BuildContext context) async {
    final text = await showDialog<String>(context: context, builder: (_) => const _SiteDialog());
    if (text == null || !context.mounted) return;
    final domain = siteDomain(text);
    if (domain == null) return say(context, 'Enter a web address, such as vimeo.com.');
    await attempt(context, () => Bridge.login(domain));
  }
}

/// "https://www.Vimeo.com/log_in" → "vimeo.com". Null when it isn't a web address.
String? siteDomain(String text) {
  final t = text.trim().toLowerCase();
  final host = Uri.tryParse(t.contains('://') ? t : 'https://$t')?.host ?? '';
  final domain = host.startsWith('www.') ? host.substring(4) : host;
  return RegExp(r'^[a-z0-9-]+(\.[a-z0-9-]+)+$').hasMatch(domain) ? domain : null;
}

class _SiteTile extends StatelessWidget {
  const _SiteTile({required this.name, required this.domain, required this.signedIn});

  final String name, domain;
  final bool signedIn;

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: const EdgeInsets.only(left: 20, right: 12),
        title: Text(name),
        subtitle: signedIn ? const Text('Login saved') : null,
        trailing: TextButton(
          onPressed: () => attempt(
            context,
            () => signedIn ? Bridge.logout(domain) : Bridge.login(domain),
          ),
          child: Text(signedIn ? 'Remove' : 'Sign in'),
        ),
      );
}

class _SiteDialog extends StatefulWidget {
  const _SiteDialog();

  @override
  State<_SiteDialog> createState() => _SiteDialogState();
}

class _SiteDialogState extends State<_SiteDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Sign in to another site'),
        content: TextField(
          controller: _text,
          autofocus: true,
          autocorrect: false,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(labelText: 'Web address', hintText: 'vimeo.com'),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(context, _text.text),
            child: const Text('Continue'),
          ),
        ],
      );
}
