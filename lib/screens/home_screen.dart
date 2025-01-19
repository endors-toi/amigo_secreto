import 'package:flutter/material.dart';

// Adjust these imports to match your folder structure
import '../models/game.dart';
import '../services/amigo_secreto_service.dart';
import 'new_game_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({Key? key}) : super(key: key);

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final AmigoSecretoService _amigoSecretoService = AmigoSecretoService();
  late Future<List<Game>> _gamesFuture;

  @override
  void initState() {
    super.initState();
    _loadGames();
  }

  /// Loads the list of games from the service
  void _loadGames() {
    _gamesFuture = _amigoSecretoService.getGames();
  }

  /// Refreshes the games list (e.g., after creating a new one)
  Future<void> _refreshGames() async {
    setState(() {
      _loadGames();
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(), // or your preferred dark theme
      home: Scaffold(
        appBar: AppBar(
          title: const Text('Amigo Secreto'),
          actions: [
            IconButton(
              icon: const Icon(Icons.add),
              onPressed: () async {
                // Push to create a new game, then refresh upon return
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const NewGameScreen(),
                  ),
                );
                _refreshGames();
              },
            ),
          ],
        ),
        body: FutureBuilder<List<Game>>(
          future: _gamesFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              // Still loading
              return const Center(child: CircularProgressIndicator());
            } else if (snapshot.hasError) {
              // Error state
              return Center(
                child: Text(
                  'Ocurrió un error al cargar los juegos: ${snapshot.error}',
                ),
              );
            } else if (!snapshot.hasData || snapshot.data!.isEmpty) {
              // No games available
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('No hay juegos creados.'),
                    const SizedBox(height: 16),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.add),
                      label: const Text('Crear nuevo juego'),
                      onPressed: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const NewGameScreen(),
                          ),
                        );
                        _refreshGames();
                      },
                    ),
                  ],
                ),
              );
            } else {
              // We have games!
              final games = snapshot.data!;

              // Wrap in a RefreshIndicator for pull-to-refresh
              return RefreshIndicator(
                onRefresh: _refreshGames,
                child: ListView.builder(
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: games.length,
                  itemBuilder: (context, index) {
                    final game = games[index];
                    return ListTile(
                      title: Text(game.titulo),
                      subtitle: Text(game.descripcion),
                      onTap: () {
                        // TODO: Navigate to a details screen, e.g.:
                        // Navigator.push(
                        //   context,
                        //   MaterialPageRoute(
                        //       builder: (_) => GameDetailScreen(game: game)),
                        // );
                      },
                    );
                  },
                ),
              );
            }
          },
        ),
      ),
    );
  }
}
