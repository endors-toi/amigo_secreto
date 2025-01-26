import 'package:amigo_secreto/services/participante_service.dart';
import 'package:flutter/material.dart';

class ParticipantesScreen extends StatefulWidget {
  const ParticipantesScreen({super.key});

  @override
  State<ParticipantesScreen> createState() => _ParticipantesScreenState();
}

class _ParticipantesScreenState extends State<ParticipantesScreen> {
  final _participanteService = ParticipanteService();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text("Participantes"),
      ),
      body: FutureBuilder(
          future: _participanteService.getParticipantes(),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return Center(child: CircularProgressIndicator());
            } else if (snapshot.hasError) {
              return Center(child: Text("Erro ao carregar os participantes"));
            } else {
              final participantes = snapshot.data;
              return ListView.builder(
                itemCount: participantes?.length,
                itemBuilder: (context, index) {
                  final participante = participantes?[index];
                  return ListTile(
                    title: Text(participante?.nombre ?? ''),
                    subtitle: Text(participante?.email ?? ''),
                    trailing: IconButton(
                      icon: Icon(Icons.delete),
                      onPressed: () async {
                        await _participanteService
                            .deleteParticipante(participante?.id ?? '');
                        setState(() {});
                      },
                    ),
                  );
                },
              );
            }
          }),
    );
  }
}
