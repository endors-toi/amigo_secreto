import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
// import 'package:http/http.dart' as http;

import '../models/game.dart';

class AmigoSecretoService {
  newGame(Game game) async {
    final prefs = await SharedPreferences.getInstance();
    final String jsonString = json.encode(game.toJson());
    await prefs.setString(game.id, jsonString);
  }

  Future<Game?> getGame(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final String? gameString = prefs.getString(id);
    if (gameString != null) {
      return Game.fromJson(json.decode(gameString));
    }
    return null;
  }

  Future<List<Game>> getGames() async {
    final prefs = await SharedPreferences.getInstance();
    final List<String> keys = prefs.getKeys().toList();
    final List<Game> games = [];
    for (final key in keys) {
      final String? gameString = prefs.getString(key);
      if (gameString != null) {
        games.add(Game.fromJson(json.decode(gameString)));
      }
    }
    return games;
  }

  Future<void> updateGame(Game game) async {
    final prefs = await SharedPreferences.getInstance();
    final String jsonString = json.encode(game.toJson());
    await prefs.setString(game.id, jsonString);
  }

  Future<void> deleteGame(String id) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(id);
  }

  Future<void> clearGames() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();
  }
}
