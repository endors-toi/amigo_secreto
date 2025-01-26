import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/game.dart';

class GameService {
  GameService._internal();
  static final GameService _instance = GameService._internal();
  factory GameService() => _instance;

  static const _gamesKey = 'games';

  Future<void> _saveGames(List<Game> games) async {
    final prefs = await SharedPreferences.getInstance();
    final String jsonList = json.encode(games.map((g) => g.toJson()).toList());
    await prefs.setString(_gamesKey, jsonList);
  }

  Future<List<Game>> getGames() async {
    final prefs = await SharedPreferences.getInstance();
    final jsonString = prefs.getString(_gamesKey);
    if (jsonString == null) return [];

    final List<dynamic> decodedList = json.decode(jsonString);
    return decodedList
        .map<Game>((gameJson) => Game.fromJson(gameJson))
        .toList();
  }

  Future<void> newGame(Game game) async {
    final games = await getGames();
    games.add(game);
    await _saveGames(games);
  }

  Future<Game?> getGame(String id) async {
    final games = await getGames();
    try {
      return games.firstWhere((game) => game.id == id);
    } catch (e) {
      return null;
    }
  }

  Future<void> updateGame(Game game) async {
    final games = await getGames();
    final index = games.indexWhere((g) => g.id == game.id);
    if (index != -1) {
      games[index] = game;
      await _saveGames(games);
    }
  }

  Future<void> deleteGame(String id) async {
    final games = await getGames();
    games.removeWhere((g) => g.id == id);
    await _saveGames(games);
  }

  Future<void> clearGames() async {
    await _saveGames([]);
  }
}
