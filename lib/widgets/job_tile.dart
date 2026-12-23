import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../bridge.dart';
import '../models.dart';
import 'common.dart';
import 'pull_thumb.dart';

class JobTile extends StatelessWidget {
  const JobTile(this.job, {super.key});

  final Job job;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final failed = job.status == JobStatus.failed;
    return InkWell(
      onTap: switch (job.status) {
        JobStatus.done => () => _open(context),
        JobStatus.failed || JobStatus.canceled => () => attempt(context, () => Bridge.retry(job.id)),
        _ => null,
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 8, 10),
        child: Row(
          children: [
            PullThumb(job),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    job.displayTitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge
                        ?.copyWith(fontWeight: FontWeight.w600, height: 1.25),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    job.detail,
                    maxLines: failed ? 5 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: failed ? theme.colorScheme.error : theme.colorScheme.onSurfaceVariant,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            ..._actions(context),
          ],
        ),
      ),
    );
  }

  List<Widget> _actions(BuildContext context) {
    if (job.active) {
      return [
        IconButton(
          tooltip: 'Cancel',
          icon: const Icon(Icons.close),
          onPressed: () => attempt(context, () => Bridge.cancel(job.id)),
        ),
      ];
    }
    final done = job.status == JobStatus.done;
    return [
      if (!done)
        IconButton(
          tooltip: 'Retry',
          icon: const Icon(Icons.refresh),
          onPressed: () => attempt(context, () => Bridge.retry(job.id)),
        ),
      PopupMenuButton<VoidCallback>(
        tooltip: 'More',
        onSelected: (run) => run(),
        itemBuilder: (_) => [
          if (done)
            PopupMenuItem(
              value: () => attempt(context, () => Bridge.share(job.id)),
              child: const Text('Share'),
            ),
          PopupMenuItem(
            value: () async {
              await Clipboard.setData(ClipboardData(text: job.url));
              if (context.mounted) say(context, 'Link copied');
            },
            child: const Text('Copy link'),
          ),
          PopupMenuItem(
            value: () => attempt(context, () => Bridge.remove(job.id, deleteFiles: false)),
            child: const Text('Remove from list'),
          ),
          if (done)
            PopupMenuItem(
              value: () => _confirmDelete(context),
              child: Text(job.files.length > 1 ? 'Delete files' : 'Delete file'),
            ),
        ],
      ),
    ];
  }

  void _open(BuildContext context) {
    if (job.files.length == 1) {
      attempt(context, () => Bridge.open(job.id));
      return;
    }
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final (i, f) in job.files.indexed)
              ListTile(
                leading: Text('${i + 1}', style: Theme.of(sheet).textTheme.titleMedium),
                title: Text(f.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text(formatBytes(f.size)),
                onTap: () {
                  Navigator.pop(sheet);
                  attempt(context, () => Bridge.open(job.id, i));
                },
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(job.files.length > 1 ? 'Delete ${job.files.length} files?' : 'Delete this file?'),
        content: Text(defaultTargetPlatform == TargetPlatform.iOS
            ? 'It will be removed from Pulldown and the Files app. A copy saved to Photos stays there.'
            : 'It will be removed from your phone as well as from this list.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: const Text('Keep')),
          TextButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Delete')),
        ],
      ),
    );
    if (yes == true && context.mounted) {
      await attempt(context, () => Bridge.remove(job.id, deleteFiles: true));
    }
  }
}
