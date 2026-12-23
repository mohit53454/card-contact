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

  /// Saved contacts and the new ones, as they will be after saving.
  final List<Contact> known;

  /// How many contacts are created or added to.
  int get contactCount => {for (final r in records) mergeInto[r.id] ?? r.id}.length;
}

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
  // Complete records go first, so a photo with only a name or only a number
  // (often one side of a card) can join its owner in any picking order.
  for (final record in [
    ...incoming.where((c) => c.name.isNotEmpty && c.reachable),
    ...incoming.where((c) => c.name.isNotEmpty && !c.reachable),
    ...incoming.where((c) => c.name.isEmpty),
  ]) {
    final match = keepSeparate.contains(record.id)
        ? null
        : findSamePerson(known, record);
    if (!record.reachable && !(match?.reachable ?? false)) {
      unreachable.add(record);
      continue;
    }
    if (match != null) {
      mergeInto[record.id] = match.id;
      known[known.indexWhere((c) => c.id == match.id)] = mergeContacts(
        match,
        record,
      );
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
    known: known,
  );
}
