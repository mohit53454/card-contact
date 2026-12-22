import 'dart:io';

import 'package:card_contacts/data/contact_store.dart';
import 'package:card_contacts/models/contact.dart';
import 'package:card_contacts/screens/contacts_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('shows the plus button, the empty state and a saved contact',
      (tester) async {
    late Directory dir;
    late ContactStore store;
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('card_contacts_widget');
      store = ContactStore(directory: dir);
      await store.load();
    });
    addTearDown(() => dir.deleteSync(recursive: true));

    await tester.pumpWidget(MaterialApp(home: ContactsScreen(store: store)));
    await tester.pump();

    expect(find.byIcon(Icons.add), findsOneWidget);
    expect(find.text('No contacts yet'), findsOneWidget);

    await tester.runAsync(() async {
      await store.add(
        Contact(
          id: 'c1',
          name: 'Asha Rao',
          phones: ['+91 98765 43210'],
          emails: ['asha@example.com'],
          createdAt: DateTime(2026, 12, 21),
        ),
      );
    });
    await tester.pump();

    expect(find.text('Asha Rao'), findsOneWidget);
    expect(find.text('No contacts yet'), findsNothing);

    await tester.runAsync(() async {
      await store.add(
        Contact(
          id: newContactId(),
          name: 'User 2',
          phones: ['+91 98765 43211'],
          emails: ['two@example.com'],
          createdAt: DateTime(2026, 12, 21),
        ),
      );
    });
    await tester.pump();

    expect(find.text('Asha Rao'), findsOneWidget);
    expect(find.text('User 2'), findsOneWidget);
    expect(find.byIcon(Icons.delete_outline), findsNWidgets(2));
  });
}
