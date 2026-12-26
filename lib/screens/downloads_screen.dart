import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../bridge.dart';
import '../models.dart';
import '../widgets/common.dart';
import '../widgets/job_tile.dart';

class DownloadsScreen extends StatefulWidget {
  const DownloadsScreen({super.key, required this.data});

  final Snapshot data;

  @override
  State<DownloadsScreen> createState() => _DownloadsScreenState();
}

class _DownloadsScreenState extends State<DownloadsScreen> {
  final _link = TextEditingController();
  Spec? _picked;

  Spec get _spec {
    final preset = _picked ?? widget.data.defaultSpec;
    return preset.kind == 'ask' ? const Spec.video(1080) : preset;
  }

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  Future<void> _download() async {
    FocusScope.of(context).unfocus();
    var text = _link.text.trim();
    if (text.isEmpty) {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim() ?? '';
      if (!mounted) return;
      if (text.isEmpty) return say(context, 'Copy a video link first, then tap this again.');
    }
    final added = await attempt(context, () => Bridge.add(text, _spec));
    if (!mounted || added == null) return;
    _link.clear();
    if (!added) say(context, 'That link is already downloading.');
  }

  @override
  Widget build(BuildContext context) {
    final jobs = widget.data.jobs;
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: jobs.isEmpty ? 2 : jobs.length + 1,
      itemBuilder: (context, i) {
        if (i == 0) return _composer(context);
        if (jobs.isEmpty) return const _Empty();
        return JobTile(jobs[i - 1], key: ValueKey(jobs[i - 1].id));
      },
    );
  }

  Widget _composer(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(9),
                child: Image.asset('assets/logo.png', width: 40, height: 40, semanticLabel: 'Pulldown logo'),
              ),
              const SizedBox(width: 12),
              Semantics(
                header: true,
                child: Text('Pulldown', style: Theme.of(context).textTheme.headlineMedium),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: TextField(
            controller: _link,
            keyboardType: TextInputType.url,
            autocorrect: false,
            textInputAction: TextInputAction.go,
            onSubmitted: (_) => _download(),
            decoration: InputDecoration(
              hintText: 'Video link',
              filled: true,
              fillColor: scheme.surfaceContainer,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: scheme.outlineVariant),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: scheme.outlineVariant),
              ),
              suffixIcon: ListenableBuilder(
                listenable: _link,
                builder: (_, __) => _link.text.isEmpty
                    ? const SizedBox.shrink()
                    : IconButton(
                        tooltip: 'Clear',
                        icon: const Icon(Icons.close),
                        onPressed: _link.clear,
                      ),
              ),
            ),
          ),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          child: Row(
            children: [
              for (final s in Spec.choices)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(s.shortLabel),
                    selected: s == _spec,
                    onSelected: (_) => setState(() => _picked = s),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: SizedBox(
            width: double.infinity,
            child: ListenableBuilder(
              listenable: _link,
              builder: (_, __) => FilledButton(
                onPressed: _download,
                child: Text(_link.text.trim().isEmpty ? 'Paste and download' : 'Download'),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Faster: use the share menu', style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            'In TikTok, Instagram, Facebook, X or any browser, tap Share and pick Pulldown. '
            'The download starts and you stay where you are.\n\n'
            "If you don't see Pulldown, tap More or scroll to the end of the row of apps.",
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
