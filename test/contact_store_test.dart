import 'dart:io';

import 'package:card_contacts/data/contact_store.dart';
import 'package:card_contacts/models/contact.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('saves, loads, updates and deletes contacts in a local file', () async {
    final dir = await Directory.systemTemp.createTemp('card_contacts_store');
    addTearDown(() => dir.delete(recursive: true));

    final store = ContactStore(directory: dir);
    await store.load();
    expect(store.loaded, isTrue);
    expect(store.contacts, isEmpty);

    final contact = Contact(
      id: 'c1',
      name: 'Ananya Sharma',
      phones: ['+91 98765 43210'],
      emails: ['ananya@example.com'],
      createdAt: DateTime(2026, 12, 21),
    );
    await store.add(contact);

    final reloaded = ContactStore(directory: dir);
    await reloaded.load();
    expect(reloaded.contacts, hasLength(1));
    expect(reloaded.contacts.first.name, 'Ananya Sharma');
    expect(reloaded.contacts.first.emails, ['ananya@example.com']);

    await reloaded.update(
      Contact(
        id: 'c1',
        name: 'Ananya S.',
        phones: ['+91 98765 43210'],
        emails: ['ananya@example.com'],
        createdAt: contact.createdAt,
      ),
    );
    final afterUpdate = ContactStore(directory: dir);
    await afterUpdate.load();
    expect(afterUpdate.contacts.first.name, 'Ananya S.');

    await afterUpdate.remove('c1');
    final afterDelete = ContactStore(directory: dir);
    await afterDelete.load();
    expect(afterDelete.contacts, isEmpty);
  });

  test('keeps every saved scan as a separate contact in the list', () async {
    final dir = await Directory.systemTemp.createTemp('card_contacts_multi');
    addTearDown(() => dir.deleteSync(recursive: true));

    final firstId = newContactId();
    final secondId = newContactId();
    expect(firstId, isNot(secondId));

    final store = ContactStore(directory: dir);
    await store.load();
    await store.add(
      Contact(
        id: firstId,
        name: 'User 1',
        phones: ['+91 98765 43210'],
        emails: ['one@example.com'],
        createdAt: DateTime(2026, 12, 21),
      ),
    );
    await store.add(
      Contact(
        id: secondId,
        name: 'User 2',
        phones: ['+91 98765 43211'],
        emails: ['two@example.com'],
        createdAt: DateTime(2026, 12, 21),
      ),
    );

    final reloaded = ContactStore(directory: dir);
    await reloaded.load();
    expect(reloaded.contacts, hasLength(2));
    expect(
      reloaded.contacts.map((contact) => contact.name),
      containsAll(['User 1', 'User 2']),
    );
  });
}
