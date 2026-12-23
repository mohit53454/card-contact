int _idCounter = 0;

/// Unique id for a new contact. Safe for quick back-to-back scans.
String newContactId() =>
    '${DateTime.now().microsecondsSinceEpoch}-${_idCounter++}';

/// One saved person. A person can have many numbers, emails and so on.
class Contact {
  const Contact({
    required this.id,
    required this.name,
    this.phones = const [],
    this.emails = const [],
    this.titles = const [],
    this.companies = const [],
    this.websites = const [],
    this.addresses = const [],
    this.socials = const [],
    required this.createdAt,
  });

  final String id;
  final String name;
  final List<String> phones;
  final List<String> emails;
  final List<String> titles;
  final List<String> companies;
  final List<String> websites;
  final List<String> addresses;
  final List<String> socials;
  final DateTime createdAt;

  factory Contact.fromJson(Map<String, dynamic> json) {
    // Older saves have a single "phone" / "email" string.
    List<String> list(String key, [String? oldKey]) {
      final value = json[key] ?? (oldKey == null ? null : json[oldKey]);
      return [
        for (final item in value is List ? value : [value])
          if (item != null && item.toString().trim().isNotEmpty)
            item.toString().trim(),
      ];
    }

    return Contact(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      phones: list('phones', 'phone'),
      emails: list('emails', 'email'),
      titles: list('titles'),
      companies: list('companies'),
      websites: list('websites'),
      addresses: list('addresses'),
      socials: list('socials'),
      createdAt:
          DateTime.tryParse(json['createdAt']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'phones': phones,
    'emails': emails,
    'titles': titles,
    'companies': companies,
    'websites': websites,
    'addresses': addresses,
    'socials': socials,
    'createdAt': createdAt.toIso8601String(),
  };

  /// True when there is a way to get in touch: a number, email or handle.
  bool get reachable =>
      phones.isNotEmpty || emails.isNotEmpty || socials.isNotEmpty;

  /// Up to two letters for the list avatar.
  String get initials {
    final letters = [
      for (final part in name.split(RegExp(r'\s+')))
        if (part.replaceAll(RegExp(r'[^A-Za-z0-9]'), '') case final clean
            when clean.isNotEmpty)
          clean[0].toUpperCase(),
    ];
    if (letters.isEmpty) return '?';
    return letters.length == 1 ? letters.first : letters.first + letters.last;
  }
}
