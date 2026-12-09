import 'dart:convert';
import 'dart:io';

import 'package:coordinator/src/db/migrations.dart';

void main() {
  stdout.writeln(
    jsonEncode([
      for (final migration in schemaMigrations)
        {'version': migration.version, 'name': migration.name},
    ]),
  );
}
