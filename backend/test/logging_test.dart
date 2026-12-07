import 'package:logging/logging.dart';
import 'package:sakuga_backend/src/core/logging.dart';
import 'package:test/test.dart';

void main() {
  test('uses the app text format and routes warnings to stderr', () async {
    final out = <String>[];
    final err = <String>[];
    final previous = Logger.root.level;
    final stop = initializeBackendLogging(
      level: ' fine ',
      writeOut: out.add,
      writeError: err.add,
    );
    addTearDown(() async {
      await stop.cancel();
      Logger.root.level = previous;
    });

    final logger = Logger('sakuga.backend.Test');
    logger.fine('debug event');
    logger.info('started');
    logger.warning(
      'safe failure',
      StateError('private URL'),
      StackTrace.current,
    );
    logger.severe('fatal');
    Logger('another.package').warning('not a backend event');
    Logger('sakuga.backendOther').warning('not a backend event');

    expect(out, hasLength(2));
    expect(
      out[0],
      matches(
        RegExp(
          r'^FINE: [0-9]{4}-[^\n]+: \[Test\] \[logging_test\.dart:\d+\] debug event$',
        ),
      ),
    );
    expect(out[1], endsWith('] started'));
    expect(err, hasLength(2));
    expect(
      err[0],
      matches(
        RegExp(
          r'^WARNING: [^\n]+: \[Test\] \[logging_test\.dart:\d+\] safe failure$',
        ),
      ),
    );
    expect(err[1], startsWith('SEVERE: '));
    expect(err.join('\n'), isNot(contains('private URL')));
    expect(err.join('\n'), isNot(contains('/home/')));
  });

  test(
    'writes Shelf lines without adding a second prefix or timestamp',
    () async {
      final out = <String>[];
      final err = <String>[];
      final previous = Logger.root.level;
      final stop = initializeBackendLogging(
        level: 'FINE',
        writeOut: out.add,
        writeError: err.add,
      );
      addTearDown(() async {
        await stop.cancel();
        Logger.root.level = previous;
      });

      final logger = Logger(backendApiLoggerName);
      const success =
          '2026-12-07T03:19:44.158828  0:00:00.000300 GET     [200] /auth';
      const failure =
          '2026-12-07T03:19:44.159828  0:00:00.001300 POST    [502] /servers';
      logger.fine(success);
      logger.warning(failure);

      expect(out, [success]);
      expect(err, [failure]);
    },
  );

  test('invalid level falls back to INFO without logging its value', () async {
    final out = <String>[];
    final err = <String>[];
    final previous = Logger.root.level;
    final stop = initializeBackendLogging(
      level: 'private configuration',
      writeOut: out.add,
      writeError: err.add,
    );
    addTearDown(() async {
      await stop.cancel();
      Logger.root.level = previous;
    });

    final logger = Logger('sakuga.backend.Test');
    logger.fine('hidden');
    logger.info('visible');
    expect(out.single, endsWith('] visible'));
    expect(err.single, endsWith('] Invalid SAKUGA_LOG_LEVEL; using INFO.'));
    expect(err.single, isNot(contains('private configuration')));
  });
}
