import '../models/contact.dart';

/// Decides when two records are the same person and joins them.

/// Last 10 digits, so "+91 98765 43210" and "098765 43210" are equal.
String phoneKey(String value) {
  final digits = value.replaceAll(RegExp(r'\D'), '');
  return digits.length > 10 ? digits.substring(digits.length - 10) : digits;
}

String _textKey(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\u0080-\uffff]'), '');

/// Name words without titles and initials: "Mr. Asha K. Rao" gives
/// {asha, rao}.
Set<String> _nameWords(String name) {
  const skip = {'mr', 'mrs', 'ms', 'miss', 'dr', 'prof', 'shri', 'smt', 'sri'};
  return {
    for (final word in name.toLowerCase().split(
      RegExp(r'[^a-z\u0080-\uffff]+'),
    ))
      if (word.length > 1 && !skip.contains(word)) word,
  };
}

/// False when the names clearly belong to two different people.
bool _namesCompatible(String a, String b) {
  final x = _nameWords(a);
  final y = _nameWords(b);
  return x.isEmpty || y.isEmpty || x.containsAll(y) || y.containsAll(x);
}

/// True when two words differ by at most one letter.
bool _nearlySame(String a, String b) {
  if (a == b) return true;
  if (a.length < 4 || b.length < 4 || (a.length - b.length).abs() > 1) {
    return false;
  }
  var start = 0;
  while (start < a.length && start < b.length && a[start] == b[start]) {
    start++;
  }
  var end = 0;
  while (end < a.length - start &&
      end < b.length - start &&
      a[a.length - 1 - end] == b[b.length - 1 - end]) {
    end++;
  }
  return a.length - start - end <= 1 && b.length - start - end <= 1;
}

/// Allows one misread letter per word, for use when the number also matches.
bool _namesAlmostEqual(String a, String b) {
  final x = _nameWords(a);
  final y = _nameWords(b);
  return x.length == y.length &&
      x.every((w) => y.any((o) => _nearlySame(w, o)));
}

/// The saved contact that is the same person as [incoming], or null.
///
/// A shared number or email is not enough on its own: two partners often
/// print one company email or office number, so the names must also agree.
/// Without a shared number or email the full name must be identical.
Contact? findSamePerson(List<Contact> saved, Contact incoming) {
  final phones = incoming.phones.map(phoneKey).toSet();
  final emails = incoming.emails.map((e) => e.toLowerCase()).toSet();
  for (final contact in saved) {
    final samePhone = contact.phones.any((p) => phones.contains(phoneKey(p)));
    final sameEmail = contact.emails.any(
      (e) => emails.contains(e.toLowerCase()),
    );
    if ((samePhone || sameEmail) &&
        _namesCompatible(contact.name, incoming.name)) {
      return contact;
    }
    if (samePhone && _namesAlmostEqual(contact.name, incoming.name)) {
      return contact;
    }
  }
  final words = _nameWords(incoming.name);
  if (words.length < 2) return null;
  for (final contact in saved) {
    final other = _nameWords(contact.name);
    if (other.length == words.length && other.containsAll(words)) {
      return contact;
    }
  }
  return null;
}

List<String> _union(
  List<String> a,
  List<String> b, [
  String Function(String) key = _textKey,
]) {
  final seen = <String>{};
  return [
    for (final value in [...a, ...b])
      if (value.trim().isNotEmpty && seen.add(key(value))) value.trim(),
  ];
}

/// Adds everything new in [extra] to [base]. Nothing in [base] is lost.
Contact mergeContacts(Contact base, Contact extra) {
  final fuller = _nameWords(extra.name).length > _nameWords(base.name).length;
  return Contact(
    id: base.id,
    name: base.name.isEmpty || fuller ? extra.name : base.name,
    phones: _union(base.phones, extra.phones, phoneKey),
    emails: _union(base.emails, extra.emails, (e) => e.toLowerCase()),
    titles: _union(base.titles, extra.titles),
    companies: _union(base.companies, extra.companies),
    websites: _union(base.websites, extra.websites),
    addresses: _union(base.addresses, extra.addresses),
    socials: _union(base.socials, extra.socials),
    createdAt: base.createdAt,
  );
}
