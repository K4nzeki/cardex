// ignore_for_file: avoid_print
import 'dart:io';

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln(
      'usage: dart run tools/replay_scan.dart <rectified.png> [card_art.db]',
    );
    exitCode = 64;
    return;
  }
  final result = await Process.run(
    'flutter',
    [
      'test',
      'test/scan_replay_test.dart',
      '--plain-name',
      'replay saved rectified scan',
      '--reporter',
      'expanded',
    ],
    environment: {
      ...Platform.environment,
      'REPLAY_RECTIFIED': args.first,
      'REPLAY_ART_DB': args.length > 1 ? args[1] : 'assets/database/card_art.db',
    },
  );
  stdout.write(result.stdout);
  stderr.write(result.stderr);
  exitCode = result.exitCode;
}
