import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/game.dart';
import '../models/participante.dart';
import '../services/amigo_secreto_service.dart';

class NewGameScreen extends StatefulWidget {
  const NewGameScreen({Key? key}) : super(key: key);

  @override
  State<NewGameScreen> createState() => _NewGameScreenState();
}

class _NewGameScreenState extends State<NewGameScreen> {
  final _formKey = GlobalKey<FormState>();

  /// Text controllers for required fields
  final TextEditingController _tituloController = TextEditingController();
  final TextEditingController _descripcionController = TextEditingController();

  /// Optional fields controlled by date pickers & switch
  DateTime? _targetDate;
  DateTime? _startedAt;
  DateTime? _endedAt;
  bool _activo = false;

  /// Participants to be added to the Game
  final List<Participante> _participantes = [];

  /// Service to save the new Game
  final AmigoSecretoService _amigoSecretoService = AmigoSecretoService();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Nuevo Juego'),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16.0),
          children: [
            // Titulo (required)
            TextFormField(
              controller: _tituloController,
              decoration: const InputDecoration(
                labelText: 'Título *',
                hintText: 'Ingrese el título del juego',
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'El título es requerido.';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),

            // Descripción (required)
            TextFormField(
              controller: _descripcionController,
              decoration: const InputDecoration(
                labelText: 'Descripción *',
                hintText: 'Ingrese la descripción del juego',
              ),
              maxLines: 3,
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'La descripción es requerida.';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),

            // TargetDate (required)
            _buildDateField(
              label: 'Fecha objetivo *',
              selectedDate: _targetDate,
              onDatePicked: (picked) {
                setState(() {
                  _targetDate = picked;
                });
              },
              validator: () {
                if (_targetDate == null) {
                  return 'La fecha objetivo es requerida.';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),

            // Participants (required at least one)
            _buildParticipantsSection(),

            // Optional fields
            const Divider(height: 32),
            Text(
              'Campos Opcionales',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 16),

            // startedAt (optional)
            _buildDateField(
              label: 'Fecha de inicio (opcional)',
              selectedDate: _startedAt,
              onDatePicked: (picked) {
                setState(() {
                  _startedAt = picked;
                });
              },
            ),
            const SizedBox(height: 16),

            // endedAt (optional)
            _buildDateField(
              label: 'Fecha de finalización (opcional)',
              selectedDate: _endedAt,
              onDatePicked: (picked) {
                setState(() {
                  _endedAt = picked;
                });
              },
            ),
            const SizedBox(height: 16),

            // activo (optional)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text('Juego Activo (opcional)'),
                Switch(
                  value: _activo,
                  onChanged: (value) {
                    setState(() {
                      _activo = value;
                    });
                  },
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Save button
            ElevatedButton.icon(
              icon: const Icon(Icons.save),
              label: const Text('Guardar'),
              onPressed: _saveGame,
            ),
          ],
        ),
      ),
    );
  }

  /// Reusable builder for date fields
  Widget _buildDateField({
    required String label,
    required DateTime? selectedDate,
    required Function(DateTime) onDatePicked,
    String? Function()? validator,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label),
        InkWell(
          onTap: () => _pickDate(onDatePicked),
          child: Container(
            margin: const EdgeInsets.only(top: 8.0),
            padding:
                const EdgeInsets.symmetric(vertical: 12.0, horizontal: 8.0),
            decoration: BoxDecoration(
              border: Border.all(color: Colors.white54),
              borderRadius: BorderRadius.circular(8.0),
            ),
            child: Text(
              selectedDate == null
                  ? 'Seleccione una fecha'
                  : DateFormat('yyyy-MM-dd').format(selectedDate),
            ),
          ),
        ),
        if (validator != null)
          Builder(
            builder: (context) {
              final String? error = validator();
              if (error != null) {
                return Padding(
                  padding: const EdgeInsets.only(top: 4.0),
                  child: Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                      fontSize: 12,
                    ),
                  ),
                );
              }
              return const SizedBox.shrink();
            },
          ),
      ],
    );
  }

  /// Builds the participants section with a button to add new participants
  Widget _buildParticipantsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Participantes *'),
        const SizedBox(height: 8),
        // Show a list of participants
        if (_participantes.isEmpty)
          const Text(
            'No hay participantes agregados.',
            style: TextStyle(fontStyle: FontStyle.italic),
          )
        else
          ListView.builder(
            shrinkWrap: true,
            itemCount: _participantes.length,
            itemBuilder: (context, index) {
              final participant = _participantes[index];
              return ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(participant.nombre),
                subtitle: Text(participant.email),
                trailing: IconButton(
                  icon: const Icon(Icons.delete),
                  onPressed: () {
                    setState(() {
                      _participantes.removeAt(index);
                    });
                  },
                ),
              );
            },
          ),
        const SizedBox(height: 8),
        // Button to add participants
        OutlinedButton.icon(
          icon: const Icon(Icons.person_add),
          label: const Text('Agregar Participante'),
          onPressed: () => _showAddParticipantDialog(),
        ),
      ],
    );
  }

  /// Shows a dialog to add a single participant
  void _showAddParticipantDialog() {
    final _nameController = TextEditingController();
    final _emailController = TextEditingController();

    showDialog(
      context: context,
      builder: (_) {
        return AlertDialog(
          title: const Text('Nuevo Participante'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: _nameController,
                decoration: const InputDecoration(labelText: 'Nombre'),
              ),
              TextField(
                controller: _emailController,
                decoration: const InputDecoration(labelText: 'Email'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancelar'),
            ),
            ElevatedButton(
              onPressed: () {
                final name = _nameController.text.trim();
                final email = _emailController.text.trim();
                if (name.isNotEmpty && email.isNotEmpty) {
                  setState(() {
                    _participantes.add(
                      Participante(
                        id: UniqueKey().toString(),
                        nombre: name,
                        email: email,
                      ),
                    );
                  });
                }
                Navigator.of(context).pop();
              },
              child: const Text('Agregar'),
            ),
          ],
        );
      },
    );
  }

  /// Opens the date picker and invokes onDatePicked callback with the chosen date
  Future<void> _pickDate(Function(DateTime) onDatePicked) async {
    final DateTime now = DateTime.now();
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year + 5),
    );
    if (picked != null) {
      onDatePicked(picked);
    }
  }

  /// Validates required fields and saves the new game
  void _saveGame() async {
    // Validate the form fields
    if (_tituloController.text.trim().isEmpty) {
      setState(() {}); // Refresh UI to display possible validation errors
      return;
    }
    if (_descripcionController.text.trim().isEmpty) {
      setState(() {});
      return;
    }
    if (_targetDate == null) {
      setState(() {});
      return;
    }
    if (_participantes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Debe agregar al menos un participante.')),
      );
      return;
    }

    try {
      // Construct the new Game
      final game = Game(
        titulo: _tituloController.text.trim(),
        descripcion: _descripcionController.text.trim(),
        participantes: _participantes,
        targetDate: _targetDate!,
        startedAt: _startedAt,
        endedAt: _endedAt,
        activo: _activo,
      );

      // Save the game
      await _amigoSecretoService.newGame(game);

      // Go back or show a success message
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Juego creado exitosamente!')),
      );
      Navigator.of(context).pop();
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error al crear el juego: $e'),
        ),
      );
    }
  }

  @override
  void dispose() {
    _tituloController.dispose();
    _descripcionController.dispose();
    super.dispose();
  }
}
