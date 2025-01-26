import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/participante.dart';

class ParticipanteService {
  ParticipanteService._internal();
  static final ParticipanteService _instance = ParticipanteService._internal();
  factory ParticipanteService() => _instance;

  static const String _key = 'participantes';

  Future<void> _saveParticipantes(List<Participante> participantes) async {
    final prefs = await SharedPreferences.getInstance();
    final String jsonString = jsonEncode(
      participantes.map((p) => p.toJson()).toList(),
    );
    await prefs.setString(_key, jsonString);
  }

  Future<List<Participante>> getParticipantes() async {
    final prefs = await SharedPreferences.getInstance();
    final String? participantesString = prefs.getString(_key);
    if (participantesString == null) return [];
    final List<dynamic> decodedList = jsonDecode(participantesString);
    return decodedList
        .map<Participante>((json) => Participante.fromJson(json))
        .toList();
  }

  Future<Participante?> getParticipante(String id) async {
    final participantes = await getParticipantes();
    try {
      return participantes.firstWhere((p) => p.id == id);
    } catch (e) {
      return null;
    }
  }

  Future<void> addParticipante(Participante participante) async {
    final participantes = await getParticipantes();
    participantes.add(participante);
    await _saveParticipantes(participantes);
  }

  Future<void> updateParticipante(Participante participante) async {
    final participantes = await getParticipantes();
    final index = participantes.indexWhere((p) => p.id == participante.id);
    if (index != -1) {
      participantes[index] = participante;
      await _saveParticipantes(participantes);
    }
  }

  Future<void> deleteParticipante(String id) async {
    final participantes = await getParticipantes();
    participantes.removeWhere((p) => p.id == id);
    await _saveParticipantes(participantes);
  }
}
