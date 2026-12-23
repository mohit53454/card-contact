import '../models/contact.dart';
import 'contact_merger.dart';

/// One photo of a bulk upload: the people read from it and all its text.
class Side {
  const Side(this.people, this.text);

  final List<Contact> people;
  final String text;
}

/// The photos after business sides were joined to their owners.
class LinkedSides {
  const LinkedSides(this.people, this.joinedTo);

  /// People to save for each photo. Empty for a joined business side.
  final List<List<Contact>> people;

  /// Business side index to the index of the owner's photo.
  final Map<int, int> joinedTo;
}

const _freeDomains = {
  'gmail.com', 'yahoo.com', 'yahoo.in', 'yahoo.co.in', 'hotmail.com',
  'outlook.com', 'live.com', 'icloud.com', 'rediffmail.com', 'aol.com',
  'proton.me', 'protonmail.com',
};

/// Letters and digits only, so "Buzz Your Hub" matches "buzzyourhub.com".
String _squash(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\u0080-\uffff]'), '');

/// Names taken from a company's own email or website address.
Iterable<String> _domains(Contact c) sync* {
  for (final email in c.emails) {
    final host = email.toLowerCase().split('@').last;
    if (!_freeDomains.contains(host)) yield host.split('.').first;
  }
  for (final site in c.websites) {
    final host = site
        .toLowerCase()
        .replaceFirst(RegExp(r'^(https?://)?(www\.)?'), '');
    yield host.split('.').first;
  }
}

/// What a photo may call its business. Short words match too easily.
Set<String> _businessKeys(Side side) => {
  for (final c in side.people)
    for (final value in [c.name, ...c.companies, ..._domains(c)])
      if (_squash(value).length >= 6) _squash(value),
};

/// True when [c] has a name that is a person's, not the business's: it is not
/// the company or web address, and the other photo does not print it.
bool _isPerson(Contact c, Side other) {
  final name = _squash(c.name);
  if (name.isEmpty) return false;
  if (_domains(c).map(_squash).contains(name)) return false;
  if (c.companies.any((company) => _squash(company).contains(name))) {
    return false;
  }
  return !_squash(other.text).contains(name);
}

bool _related(Side a, Side b) {
  final textA = _squash(a.text);
  final textB = _squash(b.text);
  if (_businessKeys(a).any(textB.contains)) return true;
  if (_businessKeys(b).any(textA.contains)) return true;
  final phones = {for (final c in a.people) ...c.phones.map(phoneKey)};
  final emails = {
    for (final c in a.people) ...c.emails.map((e) => e.toLowerCase()),
  };
  return b.people.any(
    (c) =>
        c.phones.any((p) => phones.contains(phoneKey(p))) ||
        c.emails.any((e) => emails.contains(e.toLowerCase())),
  );
}

/// Joins a photo that names only a business (often the front of a card) to
/// the photo naming its owner. Two photos that each name their own person are
/// never joined, so colleagues stay separate.
LinkedSides linkSides(List<Side> sides) {
  final people = [for (final side in sides) List<Contact>.of(side.people)];
  final joinedTo = <int, int>{};
  bool isBusinessOf(int b, int o) =>
      b != o &&
      sides[b].people.isNotEmpty &&
      !sides[b].people.any((c) => _isPerson(c, sides[o])) &&
      sides[o].people.any((c) => _isPerson(c, sides[b])) &&
      _related(sides[b], sides[o]);

  final owners = [
    for (var b = 0; b < sides.length; b++)
      [
        for (var o = 0; o < sides.length; o++)
          if (isBusinessOf(b, o)) o,
      ],
  ];

  // Whose number each one is, going by the photos that name people.
  final claimed = <String, Set<String>>{};
  for (var i = 0; i < sides.length; i++) {
    if (owners[i].isNotEmpty) continue;
    for (final c in sides[i].people) {
      for (final phone in c.phones) {
        claimed.putIfAbsent(phoneKey(phone), () => {}).add(_squash(c.name));
      }
    }
  }

  for (var b = 0; b < sides.length; b++) {
    if (owners[b].isEmpty) continue;
    final names = {
      for (final o in owners[b])
        for (final c in sides[o].people) _squash(c.name),
    };
    for (final extra in sides[b].people) {
      final free = [
        for (final phone in extra.phones)
          if (!claimed.containsKey(phoneKey(phone))) phone,
      ];
      for (final o in owners[b]) {
        people[o] = [
          for (final person in people[o])
            mergeContacts(
              person,
              Contact(
                id: extra.id,
                name: '',
                // A number is personal. With several people, only a single
                // unclaimed one is shared, with those who have none.
                phones: names.length == 1
                    ? [
                        for (final phone in extra.phones)
                          if (claimed[phoneKey(phone)]?.every(names.contains) ??
                              true)
                            phone,
                      ]
                    : [if (free.length == 1 && person.phones.isEmpty) ...free],
                emails: extra.emails,
                companies: [
                  ...extra.companies,
                  // The business name may have been read as a name.
                  if (extra.companies.isEmpty && person.companies.isEmpty)
                    extra.name,
                ],
                websites: extra.websites,
                addresses: extra.addresses,
                socials: extra.socials,
                createdAt: extra.createdAt,
              ),
            ),
        ];
      }
    }
    joinedTo[b] = owners[b].first;
  }
  for (final b in joinedTo.keys) {
    people[b] = [];
  }
  return LinkedSides(people, joinedTo);
}
