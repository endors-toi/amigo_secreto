import 'dart:math';

import 'package:uuid/uuid.dart';
import 'participante.dart';

class Game {
  String id;
  String titulo;
  String descripcion;
  List<Participante> participantes;
  Map<String, String>? asignaciones;
  DateTime targetDate;
  DateTime startedAt;
  DateTime? endedAt;
  bool activo;

  Game({
    String? id,
    required this.titulo,
    required this.descripcion,
    required this.participantes,
    required this.targetDate,
    this.asignaciones,
    this.endedAt,
    DateTime? startedAt,
    bool? activo,
  })  : id = id ?? const Uuid().v4(),
        startedAt = startedAt ?? DateTime.now(),
        activo = false;

  factory Game.fromJson(Map<String, dynamic> json) {
    return Game(
      id: json['id'],
      titulo: json['titulo'],
      descripcion: json['descripcion'],
      participantes: (json['participantes'] as List)
          .map((p) => Participante.fromJson(p))
          .toList(),
      asignaciones: json['asignaciones'] == null
          ? {}
          : Map<String, String>.from(json['asignaciones']),
      targetDate: DateTime.parse(json['targetDate']),
      startedAt: json['startedAt'] != null
          ? DateTime.parse(json['startedAt'])
          : DateTime.now(),
      endedAt: json['endedAt'] == null ? null : DateTime.parse(json['endedAt']),
      activo: json['activo'],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'titulo': titulo,
      'descripcion': descripcion,
      'participantes': participantes.map((p) => p.toJson()).toList(),
      'asignaciones': asignaciones,
      'targetDate': targetDate.toIso8601String(),
      'startedAt': startedAt.toIso8601String(),
      'endedAt': endedAt?.toIso8601String(),
      'activo': activo,
    };
  }

  void _asignarAmigosSecretos() {
    if (participantes.length < 2) {
      throw Exception('Se necesitan al menos dos participantes.');
    }

    final random = Random();
    final shuffled = List<Participante>.from(participantes)..shuffle(random);

    for (int i = 0; i < shuffled.length; i++) {
      if (participantes[i].id == shuffled[i].id) {
        int swapIndex = random.nextInt(shuffled.length);
        if (swapIndex == i) {
          swapIndex = (swapIndex + 1) % shuffled.length;
        }

        final temp = shuffled[i];
        shuffled[i] = shuffled[swapIndex];
        shuffled[swapIndex] = temp;

        if (participantes[i].id == shuffled[i].id) {
          i--;
        }
      }
    }

    asignaciones?.clear();
    for (int i = 0; i < participantes.length; i++) {
      asignaciones?[participantes[i].id] = shuffled[i].id;
    }
  }

  void start() {
    if (activo) {
      throw Exception('El juego ya ha comenzado.');
    }

    _asignarAmigosSecretos();
    startedAt = DateTime.now();
    activo = true;
  }
}
