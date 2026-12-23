// Run once, from the project folder:  dart tool/setup.dart
//
// Asks your own Flutter to generate the Gradle files (their versions must match your Flutter),
// then adds Pulldown's native dependencies. Safe to run again, e.g. after a Flutter upgrade.
import 'dart:io';

const applyKts = 'apply(from = "pulldown.gradle")';
const applyGroovy = 'apply from: "pulldown.gradle"';

Future<void> main() async {
  if (!File('tool/setup.dart').existsSync()) fail('Run this from the pulldown folder.');

  // Existing files (our manifest, Kotlin, Dart) are kept; only missing ones are created.
  await flutter([
    'create', '--platforms=android', '--org=com.pulldown', '--project-name=pulldown', //
    '--android-language=kotlin', '.',
  ]);

  final kts = File('android/app/build.gradle.kts');
  final groovy = File('android/app/build.gradle');
  final isKts = kts.existsSync();
  final build = isKts ? kts : groovy;
  if (!build.existsSync()) fail('Flutter did not create android/app/build.gradle.');
  final line = isKts ? applyKts : applyGroovy;
  final text = build.readAsStringSync();
  if (!text.contains(line)) build.writeAsStringSync('${text.trimRight()}\n\n$line\n');

  await flutter(['pub', 'get']);
  stdout.writeln('\nReady. Connect an Android phone and run:\n'
      '  flutter run --release\n'
      'Or build an installable file:\n'
      '  flutter build apk --release --split-per-abi');
}

Future<void> flutter(List<String> args) async {
  stdout.writeln('> flutter ${args.join(' ')}');
  final p = await Process.start('flutter', args,
      runInShell: true, mode: ProcessStartMode.inheritStdio);
  final code = await p.exitCode;
  if (code != 0) fail('"flutter ${args.first}" failed. Is Flutter installed and on your PATH?');
}

Never fail(String message) {
  stderr.writeln(message);
  exit(1);
}
