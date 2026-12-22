import 'package:material_ui/material_ui.dart';

import 'screens/contacts_screen.dart';
import 'theme.dart';

void main() {
  runApp(const CardContactsApp());
}

class CardContactsApp extends StatelessWidget {
  const CardContactsApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Card Contacts',
      debugShowCheckedModeBanner: false,
      theme: appTheme(Brightness.light),
      darkTheme: appTheme(Brightness.dark),
      home: const ContactsScreen(),
    );
  }
}
