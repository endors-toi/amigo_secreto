import 'package:amigo_secreto/screens/participantes_screen.dart';
import 'package:amigo_secreto/utils/utils.dart';
import 'package:flutter/material.dart';

const screens = [
  ParticipantesScreen(),
];

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              height: 100,
            ),
            Expanded(
              flex: 2,
              child: Column(
                children: [
                  Text(
                    "Dev Screen",
                    style: TextStyle(
                      fontSize: 30,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              flex: 6,
              child: Column(
                children: _generateButtons(context),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _generateButtons(BuildContext context) {
    List<Widget> buttons = [];

    for (var screen in screens) {
      buttons.add(
        Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: ElevatedButton(
            style: ElevatedButton.styleFrom(
              elevation: 8,
              fixedSize: Size(250, 50),
            ),
            onPressed: () => navigate(context, screen),
            child: Text(screen.toString().split('Screen')[0],
                style: TextStyle(
                  fontSize: 20,
                )),
          ),
        ),
      );
    }

    return buttons;
  }
}
