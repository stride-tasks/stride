import 'dart:io';

import 'package:hooks/hooks.dart';
import 'package:logging/logging.dart';
import 'package:native_toolchain_rust/native_toolchain_rust.dart';

void main(List<String> args) async {
  await build(args, (input, output) async {
    final cargoTarget = input.packageRoot
        .resolve('../target/')
        .toFilePath(windows: Platform.isWindows);
    final logger = Logger.detached('RustBuildHook')
      ..level = Level.ALL
      ..onRecord.listen((record) {
        void writeLog(Object? message) {
          if (record.level >= Level.WARNING) {
            stderr.writeln(message);
          } else {
            stdout.writeln(message);
          }
        }

        final message = record.level == Level.CONFIG
            ? '[RustBuildHook] Build configuration captured (environment omitted).'
            : '[RustBuildHook] ${record.message}';
        writeLog(message);
        if (record.error != null) {
          writeLog(record.error);
        }
        if (record.stackTrace != null) {
          writeLog(record.stackTrace);
        }
      });

    try {
      final cargoEnvironment = <String, String>{
        'CARGO_TARGET_DIR': cargoTarget,
      };
      final passthroughVariables =
          Platform.environment['STRIDE_FLUTTER_PASSTHROUGH']
              ?.split(':')
              .map((variable) => variable.trim())
              .where((variable) => variable.isNotEmpty)
              .toList() ??
          const <String>[];
      for (final variable in [
        'OPENSSL_SRC_PERL',
        'PERL',
        ...passthroughVariables,
      ]) {
        final value = Platform.environment[variable];
        if (value != null && value.isNotEmpty) {
          cargoEnvironment[variable] = value;
        }
      }
      await RustBuilder(
        assetName: 'src/stride_flutter_bridge.g.dart',
        cratePath: '../crates/flutter_bridge',
        // @note ensures that Cargo uses the locked versions of dependencies.
        extraCargoBuildArgs: ['--locked'],
        extraCargoEnvironmentVariables: cargoEnvironment,
      ).run(input: input, output: output, logger: logger);

      // Cargo refreshes generated files under target during no-op builds.
      // Tracking them as inputs makes Flutter incorrectly request a rebuild.
      final dependencies = output.json['dependencies'];
      if (dependencies is List<Object?>) {
        dependencies.removeWhere(
          (dependency) =>
              dependency is String && dependency.startsWith(cargoTarget),
        );
      }
    } catch (error, stackTrace) {
      throw BuildError(
        message: 'Rust native asset build failed.',
        wrappedException: error,
        wrappedTrace: stackTrace,
      );
    }
  });
}
