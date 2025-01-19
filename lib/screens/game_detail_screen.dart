import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/game.dart';
import '../models/participante.dart';

class GameDetailScreen extends StatelessWidget {
  final Game game;

  const GameDetailScreen({
    Key? key,
    required this.game,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    // Create a quick lookup for participants so we can map asignaciones back to names.
    final participantMap = {
      for (Participante p in game.participantes) p.id: p,
    };

    return Scaffold(
      appBar: AppBar(
        title: Text(game.titulo),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Title
            Text(
              'Título',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(game.titulo),
            const SizedBox(height: 16),

            // Descripción
            Text(
              'Descripción',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(game.descripcion),
            const SizedBox(height: 16),

            // Target Date
            Text(
              'Fecha Objetivo',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(DateFormat('yyyy-MM-dd').format(game.targetDate)),
            const SizedBox(height: 16),

            // Started At
            Text(
              'Fecha de Inicio',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(
              DateFormat('yyyy-MM-dd HH:mm').format(game.startedAt),
            ),
            const SizedBox(height: 16),

            // Ended At
            if (game.endedAt != null) ...[
              Text(
                'Fecha de Finalización',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Text(
                DateFormat('yyyy-MM-dd HH:mm').format(game.endedAt!),
              ),
              const SizedBox(height: 16),
            ],

            // Activo
            Text(
              '¿Juego Activo?',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(
              game.activo ? 'Sí' : 'No',
              style: TextStyle(
                color: game.activo
                    ? Colors.green
                    : Theme.of(context).colorScheme.error.withOpacity(0.6),
              ),
            ),
            const SizedBox(height: 16),

            // Participants
            Text(
              'Participantes',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (game.participantes.isEmpty)
              const Text('No hay participantes.')
            else
              ListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: game.participantes.length,
                itemBuilder: (context, index) {
                  final participante = game.participantes[index];
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(participante.nombre),
                    subtitle: Text(participante.email),
                  );
                },
              ),
            const SizedBox(height: 16),

            // Asignaciones
            // Show only if you want to reveal secret friend mappings (and if any exist).
            if (game.asignaciones != null && game.asignaciones!.isNotEmpty) ...[
              Text(
                'Asignaciones',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              ListView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: game.asignaciones!.length,
                itemBuilder: (context, index) {
                  final fromId = game.asignaciones!.keys.elementAt(index);
                  final toId = game.asignaciones![fromId];
                  final fromParticipant = participantMap[fromId];
                  final toParticipant = participantMap[toId];

                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      '${fromParticipant?.nombre ?? 'Desconocido'} → ${toParticipant?.nombre ?? 'Desconocido'}',
                    ),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}
