import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pulldown/models.dart';

Map<String, dynamic> job(Map<String, dynamic> over) => {
      'id': '1', 'url': 'https://example.com/v', 'kind': 'video', 'height': 720,
      'status': 'running', 'title': '', 'site': '', 'thumb': '', 'progress': 0.426,
      'speed': 2500000, 'eta': 75, 'item': 1, 'items': 1, 'error': '', 'files': [], ...over,
    };

void main() {
  test('reads a native snapshot', () {
    final s = Snapshot.parse(jsonEncode({
      'jobs': [job({})],
      'shortcuts': [{'id': 'a', 'name': 'MP3', 'kind': 'audio', 'height': 0}],
      'logins': ['x.com'], 'defaultKind': 'ask', 'defaultHeight': 0, 'maxItems': 10,
      'engineVersion': '2026.12.12', 'engineBusy': false,
    }));
    expect(s.jobs.single.displayTitle, 'example.com');
    expect(s.jobs.single.detail, '42% · 2.5 MB/s · 1m 15s left');
    expect(s.shortcuts.single.spec, const Spec.audio());
    expect(s.defaultSpec, const Spec.ask());
  });

  test('a finished job lists its files and size', () {
    final f = {'name': 'a.mp4', 'mime': 'video/mp4', 'size': 12000000};
    expect(Job.fromJson(job({'status': 'done', 'files': [f, f]})).detail, '2 files · 720p · 24 MB');
  });

  test('sizes roll over to the next unit', () {
    expect([formatBytes(999), formatBytes(1500), formatBytes(999900)], ['999 B', '1.5 KB', '1.0 MB']);
  });
}
