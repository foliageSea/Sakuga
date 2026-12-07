import 'dart:async';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:stack_trace/stack_trace.dart';

const _prefix = 'sakuga.backend.';
const backendApiLoggerName = '${_prefix}Api';
const _levels = {
  'FINE': Level.FINE,
  'INFO': Level.INFO,
  'WARNING': Level.WARNING,
  'SEVERE': Level.SEVERE,
};

/// Installs the process console sink. Backend loggers must use the
/// sakuga.backend namespace and build their messages from safe fields only.
StreamSubscription<LogRecord> initializeBackendLogging({
  String? level,
  void Function(String)? writeOut,
  void Function(String)? writeError,
}) {
  final threshold = _levels[level?.trim().toUpperCase()];
  Logger.root.level = threshold ?? Level.INFO;
  final out = writeOut ?? stdout.writeln;
  final err = writeError ?? stderr.writeln;
  final subscription = Logger.root.onRecord.listen((record) {
    if (!record.loggerName.startsWith(_prefix)) return;
    // Never append record.error or record.stackTrace. Exceptions may contain
    // credential filenames, URLs, headers, or other operator/request data.
    // API access records already carry the timestamp supplied by Shelf.
    final message = record.loggerName == backendApiLoggerName
        ? record.message
        : '${record.level.name}: ${record.time}: '
              '[${record.loggerName.substring(_prefix.length)}] '
              '[${_logCallSite()}] ${record.message}';
    if (record.level >= Level.WARNING) {
      err(message);
    } else {
      out(message);
    }
  });
  if (level != null && threshold == null) {
    Logger('${_prefix}Logging')
        .warning('Invalid SAKUGA_LOG_LEVEL; using INFO.');
  }
  return subscription;
}

String _logCallSite() {
  // onRecord is synchronous: this trace includes the logger's caller, not
  // frames from a caught exception. Only emit a basename and line number.
  final frames = Trace.current().frames;
  if (frames.isEmpty) return 'unknown';
  final loggingUri = frames.first.uri;
  for (final frame in frames) {
    if (frame.isCore ||
        frame.package == 'logging' ||
        frame.package == 'stack_trace' ||
        frame.uri == loggingUri) {
      continue;
    }
    final file = frame.uri.pathSegments.lastOrNull;
    if (file != null && file.isNotEmpty) return '$file:${frame.line ?? '?'}';
  }
  return 'unknown';
}
