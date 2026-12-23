import 'dart:convert';

/// File types a download can be saved as. '' in a [Spec] means "the default from Settings".
const videoFormats = ['mp4', 'mov', 'mkv', 'webm', 'avi', 'original'];
const audioFormats = ['mp3', 'm4a', 'opus', 'wav', 'flac', 'ogg', 'original'];

String formatLabel(String format) => switch (format) {
      '' => 'Default',
      'original' => 'Original (no conversion)',
      _ => format.toUpperCase(),
    };

/// Audio track to keep when a video has several (dubbed versions). '' = the original language.
const audioLanguages = {
  '': 'Original language',
  'device': "Phone's language",
  'en': 'English',
  'es': 'Spanish',
  'fr': 'French',
  'pt': 'Portuguese',
  'de': 'German',
  'it': 'Italian',
  'ru': 'Russian',
  'uk': 'Ukrainian',
  'pl': 'Polish',
  'tr': 'Turkish',
  'ar': 'Arabic',
  'hi': 'Hindi',
  'bn': 'Bengali',
  'ur': 'Urdu',
  'id': 'Indonesian',
  'vi': 'Vietnamese',
  'th': 'Thai',
  'ja': 'Japanese',
  'ko': 'Korean',
  'zh': 'Chinese',
  'sw': 'Swahili',
};

/// What to download: a video capped at [height] (0 = best available), or audio, saved as [format].
class Spec {
  const Spec.video(this.height, [this.format = '']) : kind = 'video';
  const Spec.audio([this.format = ''])
      : kind = 'audio',
        height = 0;
  const Spec.ask()
      : kind = 'ask',
        height = 0,
        format = '';

  factory Spec.parse(String kind, int height, [String? format]) => switch (kind) {
        'audio' => Spec.audio(format ?? ''),
        'ask' => const Spec.ask(),
        _ => Spec.video(height, format ?? ''),
      };

  final String kind;
  final int height;
  final String format;

  static const choices = [
    Spec.video(0),
    Spec.video(1080),
    Spec.video(720),
    Spec.video(480),
    Spec.video(360),
    Spec.audio(),
  ];

  bool get isAudio => kind == 'audio';

  Spec withFormat(String value) =>
      isAudio ? Spec.audio(value) : (kind == 'ask' ? this : Spec.video(height, value));

  String get _type => format.isEmpty ? '' : ' ${format == 'original' ? 'original' : format.toUpperCase()}';

  String get label => switch (kind) {
        'ask' => 'Ask me each time',
        'audio' => format.isEmpty ? 'Audio only' : 'Audio (${formatLabel(format)})',
        _ => (height == 0 ? 'Best quality' : '${height}p') + (format.isEmpty ? (height == 0 ? '' : ' video') : _type),
      };

  String get shortLabel => switch (kind) {
        'ask' => 'Ask',
        'audio' => format.isEmpty ? 'Audio' : formatLabel(format).split(' ').first,
        _ => (height == 0 ? 'Best' : '${height}p') + _type,
      };

  Map<String, Object> toMap() => {'kind': kind, 'height': height, 'format': format};

  @override
  bool operator ==(Object other) =>
      other is Spec && other.kind == kind && other.height == height && other.format == format;

  @override
  int get hashCode => Object.hash(kind, height, format);
}

class SavedFile {
  SavedFile.fromJson(Map<String, dynamic> j)
      : name = j['name'] as String,
        mime = j['mime'] as String,
        size = (j['size'] as num).toInt();

  final String name;
  final String mime;
  final int size;
}

enum JobStatus { queued, running, processing, done, failed, canceled }

class Job {
  Job.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        url = j['url'] as String,
        spec = Spec.parse(j['kind'] as String, (j['height'] as num).toInt(), j['format'] as String?),
        status = JobStatus.values.byName(j['status'] as String),
        title = j['title'] as String,
        site = j['site'] as String,
        thumb = j['thumb'] as String,
        progress = (j['progress'] as num).toDouble().clamp(0.0, 1.0),
        speed = (j['speed'] as num).toInt(),
        eta = (j['eta'] as num).toInt(),
        item = (j['item'] as num).toInt(),
        items = (j['items'] as num).toInt(),
        error = j['error'] as String,
        files = [
          for (final f in j['files'] as List)
            SavedFile.fromJson(f as Map<String, dynamic>)
        ];

  final String id, url, title, site, thumb, error;
  final Spec spec;
  final JobStatus status;
  final double progress;
  final int speed, eta, item, items;
  final List<SavedFile> files;

  bool get active =>
      status == JobStatus.queued ||
      status == JobStatus.running ||
      status == JobStatus.processing;

  /// Until the site answers there is no title, so show where the link points.
  String get displayTitle => title.isNotEmpty ? title : (Uri.tryParse(url)?.host ?? url);

  String get detail {
    switch (status) {
      case JobStatus.queued:
        return 'Waiting';
      case JobStatus.processing:
        return 'Finishing up';
      case JobStatus.canceled:
        return 'Canceled';
      case JobStatus.failed:
        return error;
      case JobStatus.done:
        final bytes = files.fold(0, (sum, f) => sum + f.size);
        return [
          if (files.length > 1) '${files.length} files',
          spec.shortLabel,
          formatBytes(bytes),
        ].join(' · ');
      case JobStatus.running:
        if (progress == 0) return 'Getting the video';
        return [
          if (items > 1) '$item of $items',
          '${(progress * 100).floor()}%',
          if (speed > 0) '${formatBytes(speed)}/s',
          if (eta > 0) '${formatEta(eta)} left',
        ].join(' · ');
    }
  }
}

class Shortcut {
  Shortcut.fromJson(Map<String, dynamic> j)
      : id = j['id'] as String,
        name = j['name'] as String,
        spec = Spec.parse(j['kind'] as String, (j['height'] as num).toInt(), j['format'] as String?);

  final String id, name;
  final Spec spec;
}

/// Everything the native side tells us, as one immutable value.
class Snapshot {
  Snapshot.parse(String source) : this._(jsonDecode(source) as Map<String, dynamic>);

  Snapshot._(Map<String, dynamic> j)
      : jobs = [for (final x in j['jobs'] as List) Job.fromJson(x as Map<String, dynamic>)],
        shortcuts = [
          for (final x in j['shortcuts'] as List) Shortcut.fromJson(x as Map<String, dynamic>)
        ],
        logins = (j['logins'] as List).cast<String>(),
        defaultSpec =
            Spec.parse(j['defaultKind'] as String, (j['defaultHeight'] as num).toInt()),
        maxItems = (j['maxItems'] as num).toInt(),
        engineVersion = j['engineVersion'] as String,
        engineBusy = j['engineBusy'] as bool,
        videoFormat = j['videoFormat'] as String? ?? 'mp4',
        audioFormat = j['audioFormat'] as String? ?? 'mp3',
        audioLanguage = j['audioLanguage'] as String? ?? '';

  /// Newest first.
  final List<Job> jobs;
  final List<Shortcut> shortcuts;
  final List<String> logins;
  final Spec defaultSpec;
  final int maxItems;
  final String engineVersion;
  final bool engineBusy;

  /// File types used when a format doesn't name one.
  final String videoFormat, audioFormat;

  /// A language code, '' for the original language, or 'device' for the phone's language.
  final String audioLanguage;
}

String formatBytes(int bytes) {
  if (bytes < 1000) return '$bytes B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var value = bytes / 1000;
  var unit = 0;
  while (value >= 999.5 && unit < units.length - 1) {
    value /= 1000;
    unit++;
  }
  return '${value.toStringAsFixed(value < 10 ? 1 : 0)} ${units[unit]}';
}

String formatEta(int seconds) {
  if (seconds < 60) return '${seconds}s';
  if (seconds < 3600) return '${seconds ~/ 60}m ${seconds % 60}s';
  return '${seconds ~/ 3600}h ${seconds % 3600 ~/ 60}m';
}
