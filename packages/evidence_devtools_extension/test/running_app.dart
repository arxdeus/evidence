import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:vm_service/vm_service.dart';
import 'package:vm_service/vm_service_io.dart';

/// A Dart program with an open VM service.
final class RunningApp {
  RunningApp._(this._process, this.service, this.isolateId);

  final Process _process;
  final VmService service;
  final String isolateId;

  /// Starts [script] and waits until it prints `ready`.
  static Future<RunningApp> start(String script) async {
    final process = await Process.start('dart', [
      'run',
      '--enable-vm-service=0',
      '--disable-service-auth-codes',
      '--no-dds',
      script,
    ]);
    unawaited(process.stderr.pipe(stderr));
    final uri = Completer<Uri>();
    final ready = Completer<void>();
    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          final match = RegExp(r'http://\S+').firstMatch(line);
          if (match != null) uri.complete(Uri.parse(match[0]!));
          if (line == 'ready') ready.complete();
        });
    final authority = (await uri.future).authority;
    final service = await vmServiceConnectUri('ws://$authority/ws');
    await ready.future;
    final vm = await service.getVM();
    return RunningApp._(process, service, vm.isolates!.first.id!);
  }

  Future<void> stop() async {
    await service.dispose();
    _process.kill();
    await _process.exitCode;
  }
}
