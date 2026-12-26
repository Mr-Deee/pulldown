import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../bridge.dart';
import '../models.dart';
import '../widgets/common.dart';

class ShortcutsScreen extends StatelessWidget {
  const ShortcutsScreen({super.key, required this.data});

  final Snapshot data;

  /// Android shows at most four per app in the share sheet and icon menu.
  static const _max = 4;

  static bool get _ios => defaultTargetPlatform == TargetPlatform.iOS;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final full = data.shortcuts.length >= _max;
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        const PageTitle('Shortcuts'),
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
          title: const Text('When I share to Pulldown'),
          subtitle: Text(data.defaultSpec.label),
          trailing: const Icon(Icons.chevron_right),
          onTap: () async {
            final spec = await pickSpec(
              context,
              title: 'When I share to Pulldown',
              current: data.defaultSpec,
              choices: [...Spec.choices, const Spec.ask()],
            );
            if (spec != null && context.mounted) {
              await attempt(context, () => Bridge.setDefault(spec));
            }
          },
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 4),
          child: Text('Your shortcuts', style: theme.textTheme.titleMedium),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text(
            _ios
                ? 'These appear when you share a link to Pulldown. In the Shortcuts app, the '
                    '"Download with Pulldown" action can use them too: add it to a shortcut and '
                    'turn on "Show in Share Sheet".'
                : 'Android can show these at the top of the share menu. They also appear when you '
                    'hold the Pulldown icon, where they download the link you last copied.',
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
        for (final s in data.shortcuts)
          ListTile(
            key: ValueKey(s.id),
            contentPadding: const EdgeInsets.only(left: 20, right: 8),
            leading: Icon(s.spec.isAudio ? Icons.music_note : Icons.movie_outlined),
            title: Text(s.name),
            subtitle: s.name == s.spec.label ? null : Text(s.spec.label),
            onTap: () => _edit(context, s),
            trailing: PopupMenuButton<VoidCallback>(
              tooltip: 'More',
              onSelected: (run) => run(),
              itemBuilder: (_) => [
                if (!_ios)
                  PopupMenuItem(
                    value: () => _pin(context, s),
                    child: const Text('Add to home screen'),
                  ),
                PopupMenuItem(value: () => _edit(context, s), child: const Text('Edit')),
                PopupMenuItem(
                  value: () => attempt(context, () => Bridge.deleteShortcut(s.id)),
                  child: const Text('Delete'),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
          child: OutlinedButton.icon(
            onPressed: full ? null : () => _edit(context, null),
            icon: const Icon(Icons.add),
            label: Text(full ? 'All $_max shortcuts used' : 'Add shortcut'),
          ),
        ),
        if (_ios) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 28, 20, 4),
            child: Text('Shortcuts app', style: theme.textTheme.titleMedium),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              'Like R Downloader: add the "Download with Pulldown" shortcut to the Shortcuts app, '
              'then tap Share in TikTok, Instagram, Facebook, X, YouTube or any other app and pick '
              'it. The video downloads without leaving the app you are in and goes to Photos. '
              'Run from Siri or the Action Button, it downloads the link you copied. It uses '
              '"When I share to Pulldown" above; set to "Ask me each time", it asks.',
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
            child: FilledButton.tonalIcon(
              onPressed: () => attempt(context, Bridge.installShortcut),
              icon: const Icon(Icons.bolt),
              label: const Text('Add to Shortcuts app'),
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _pin(BuildContext context, Shortcut s) async {
    final ok = await attempt(context, () => Bridge.pinShortcut(s.id));
    if (ok == false && context.mounted) {
      say(context, "Your home screen app doesn't allow adding shortcuts this way.");
    }
  }

  Future<void> _edit(BuildContext context, Shortcut? s) async {
    final result = await showDialog<(String, Spec)>(
      context: context,
      builder: (_) => _ShortcutDialog(existing: s),
    );
    if (result != null && context.mounted) {
      await attempt(context, () => Bridge.saveShortcut(s?.id, result.$1, result.$2));
    }
  }
}

class _ShortcutDialog extends StatefulWidget {
  const _ShortcutDialog({this.existing});

  final Shortcut? existing;

  @override
  State<_ShortcutDialog> createState() => _ShortcutDialogState();
}

class _ShortcutDialogState extends State<_ShortcutDialog> {
  late final _name = TextEditingController(text: widget.existing?.name);
  late Spec _spec = widget.existing?.spec ?? const Spec.video(720);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.existing == null ? 'Add shortcut' : 'Edit shortcut'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _name,
                maxLength: 20,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(labelText: 'Name', hintText: _spec.label),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final s in Spec.choices)
                    ChoiceChip(
                      label: Text(s.shortLabel),
                      selected: s.kind == _spec.kind && s.height == _spec.height,
                      // Keep the file type when it suits the new choice (video stays video).
                      onSelected: (_) => setState(() => _spec =
                          s.withFormat(s.isAudio == _spec.isAudio ? _spec.format : '')),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text('Save as', style: Theme.of(context).textTheme.labelLarge),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final f in ['', ...(_spec.isAudio ? audioFormats : videoFormats)])
                    ChoiceChip(
                      label: Text(f == 'original' ? 'Original' : formatLabel(f)),
                      selected: f == _spec.format,
                      onSelected: (_) => setState(() => _spec = _spec.withFormat(f)),
                    ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              final name = _name.text.trim();
              Navigator.pop(context, (name.isEmpty ? _spec.label : name, _spec));
            },
            child: const Text('Save'),
          ),
        ],
      );
}
