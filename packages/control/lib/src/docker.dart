import 'dart:convert';

import 'package:control/src/errors.dart';

/// Работающий контейнер Docker, в котором может быть координатор.
final class DockerContainer {
  const new({
    required this.id,
    required this.name,
    required this.image,
    required this.status,
  });

  // ignore: unnecessary_type_name_in_constructor — языковая версия 3.13.
  factory DockerContainer.fromJson(Map<String, Object?> json) {
    String field(String key) {
      final value = json[key];
      return value is String ? value : '';
    }

    final id = field('ID');
    // `Names` может быть списком имён через запятую; для `docker exec`
    // берём основное.
    final name = field('Names').split(',').first.trim();
    if (id.isEmpty || name.isEmpty) {
      throw const AdminProtocolException(
        'docker ps: в ответе нет ID или имени контейнера',
      );
    }
    return DockerContainer(
      id: id,
      name: name,
      image: field('Image'),
      status: field('Status'),
    );
  }

  final String id;
  final String name;
  final String image;
  final String status;

  String get shortId => id.length > 12 ? id.substring(0, 12) : id;
}

/// Разбирает вывод `docker ps --format '{{json .}}'`: по одному JSON-объекту
/// в строке. Пустой вывод — работающих контейнеров нет.
List<DockerContainer> parseDockerContainers(String stdout) {
  final containers = <DockerContainer>[];
  var lineNumber = 0;
  for (final raw in stdout.split('\n')) {
    lineNumber++;
    final line = raw.trim();
    if (line.isEmpty) continue;
    final Object? doc;
    try {
      doc = jsonDecode(line);
    } on FormatException catch (e) {
      throw AdminProtocolException(
        'docker ps, строка $lineNumber: не JSON (${e.message})',
      );
    }
    if (doc is! Map) {
      throw AdminProtocolException(
        'docker ps, строка $lineNumber: ожидался объект',
      );
    }
    containers.add(DockerContainer.fromJson(doc.cast<String, Object?>()));
  }
  return containers;
}
