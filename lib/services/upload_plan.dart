import 'package:flutter/foundation.dart';

import '../models/contact.dart';
import 'card_parser.dart';
import 'contact_merger.dart';

/// The contacts to fill in from one scanned card, one per person on it.
List<Contact> contactsFromCard(ExtractedCard card) {
  final people = card.people.isNotEmpty
      ? card.people
      : [
          ExtractedPerson(
            name: card.name ?? '',
            phones: card.phones,
            emails: card.emails,
          ),
        ];
  return [
    for (final person in people)
      Contact(
        id: newContactId(),
        name: person.name,
        phones: person.phones,
        emails: person.emails,
        titles: [if (person.title.isNotEmpty) person.title],
        companies: [if (card.company.isNotEmpty) card.company],
        websites: card.websites,
        addresses: card.addresses,
        socials: person.socials,
        createdAt: DateTime.now(),
      ),
  ];
}

/// What saving several cards at once will do.
class UploadPlan {
  const UploadPlan({
    required this.records,
    required this.mergeInto,
    required this.unnamed,
    required this.unreachable,
    required this.duplicates,
    required this.known,
  });

  /// Records to save, in the order [ContactStore.saveAll] must take them.
  final List<Contact> records;

  /// Record id to the id of the contact it is added to.
  final Map<String, String> mergeInto;

  /// Records left out because they have no name and match nobody.
  final List<Contact> unnamed;

  /// Records left out because there is no number, email or handle to reach
  /// them by.
  final List<Contact> unreachable;

  /// Rejected records that add nothing to a contact already there: record id
  /// to that contact's id.
  final Map<String, String> duplicates;

  /// Saved contacts and the new ones, as they will be after saving.
  final List<Contact> known;

  /// How many contacts are created or added to.
  int get contactCount => {for (final r in records) mergeInto[r.id] ?? r.id}.length;
}

bool _same(Contact a, Contact b) =>
    a.name == b.name &&
    listEquals(a.phones, b.phones) &&
    listEquals(a.emails, b.emails) &&
    listEquals(a.titles, b.titles) &&
    listEquals(a.companies, b.companies) &&
    listEquals(a.websites, b.websites) &&
    listEquals(a.addresses, b.addresses) &&
    listEquals(a.socials, b.socials);

/// Matches each record against the saved contacts and the other records of the
/// same upload, so two photos of one person become one contact. Ids in
/// [keepSeparate] are never joined to anyone.
UploadPlan planUpload(
  List<Contact> saved,
  List<Contact> incoming, {
  Set<String> keepSeparate = const {},
}) {
  final known = List<Contact>.of(saved);
  final records = <Contact>[];
  final mergeInto = <String, String>{};
  final unnamed = <Contact>[];
  final unreachable = <Contact>[];
  final duplicates = <String, String>{};
  // Named records go first, so a number without a name can join its owner
  // whichever order the photos were picked in.
  for (final record in [
    ...incoming.where((c) => c.name.isNotEmpty),
    ...incoming.where((c) => c.name.isEmpty),
  ]) {
    // Nothing to contact them by: rejected, even if the name is known.
    if (!record.reachable) {
      unreachable.add(record);
      continue;
    }
    final match = keepSeparate.contains(record.id)
        ? null
        : findSamePerson(known, record);
    if (match != null) {
      final merged = mergeContacts(match, record);
      if (_same(match, merged)) {
        duplicates[record.id] = match.id;
        continue;
      }
      mergeInto[record.id] = match.id;
      known[known.indexWhere((c) => c.id == match.id)] = merged;
    } else if (record.name.isNotEmpty) {
      known.add(record);
    } else {
      unnamed.add(record);
      continue;
    }
    records.add(record);
  }
  return UploadPlan(
    records: records,
    mergeInto: mergeInto,
    unnamed: unnamed,
    unreachable: unreachable,
    duplicates: duplicates,
    known: known,
  );
}
