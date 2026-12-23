part of 'card_parser.dart';

/// Everything beyond the first name, number and email: who owns which number,
/// company, job title, website and address.

const _freeDomains = {
  'gmail.com',
  'googlemail.com',
  'yahoo.com',
  'yahoo.co.in',
  'ymail.com',
  'outlook.com',
  'hotmail.com',
  'live.com',
  'icloud.com',
  'rediffmail.com',
  'protonmail.com',
  'proton.me',
  'aol.com',
};

final _websitePattern = RegExp(
  r'(?:https?://)?(?:www\.)?[a-z0-9][a-z0-9\-]*'
  r'(?:\.[a-z0-9\-]+)*\.(?:com|in|net|org|co|io|info|biz|ai|app|store|online)'
  r'(?![a-z0-9])(?:/[^\s]*)?',
  caseSensitive: false,
);

/// Social links: the site's address pattern and the name shown for it.
final _socialLinks = <(String, RegExp)>[
  for (final (network, pattern) in const [
    ('LinkedIn', r'linkedin\.com/(?:in/|company/)?'),
    ('Instagram', r'(?:instagram\.com|instagr\.am)/'),
    ('Twitter', r'(?:twitter\.com|(?<![a-z0-9])x\.com)/'),
    ('Facebook', r'(?:facebook\.com|fb\.com|fb\.me)/'),
    ('YouTube', r'(?:youtube\.com/(?:c/|channel/|user/)?|youtu\.be/)'),
    ('Telegram', r'(?<![a-z0-9])t\.me/'),
    ('WhatsApp', r'(?<![a-z0-9])wa\.me/'),
    ('GitHub', r'github\.com/'),
    ('Snapchat', r'snapchat\.com/add/'),
    ('Threads', r'threads\.(?:net|com)/'),
    ('Pinterest', r'pinterest\.com/'),
  ])
    (
      network,
      RegExp(
        '(?:https?://)?(?:www\\.)?$pattern[A-Za-z0-9._@+\\-/]+',
        caseSensitive: false,
      ),
    ),
];

/// "Instagram: handle", "IG - @handle", "LinkedIn | Asha Rao".
final _socialLabel = RegExp(
  r'(?<![a-z])(linked\s?in|instagram|insta|ig|twitter|facebook|fb|youtube|'
  r'telegram|snapchat|threads|github|skype)(?![a-z.])'
  r'\s*(?:id|handle)?\s*(?:[:\-|=]\s*|(?=@))([^,;|]{2,40})',
  caseSensitive: false,
);
const _socialNames = {
  'linkedin': 'LinkedIn',
  'instagram': 'Instagram',
  'insta': 'Instagram',
  'ig': 'Instagram',
  'twitter': 'Twitter',
  'facebook': 'Facebook',
  'fb': 'Facebook',
  'youtube': 'YouTube',
  'telegram': 'Telegram',
  'snapchat': 'Snapchat',
  'threads': 'Threads',
  'github': 'GitHub',
  'skype': 'Skype',
};

/// A lone "@handle". An "@" after letters is an email or a UPI id.
final _bareHandle = RegExp(r'(?<![^\s(|:])@[A-Za-z0-9_][A-Za-z0-9_.]{2,29}');

/// Social handles printed on the card or stored in its QR codes.
List<String> _socials(List<OcrPage> pages, List<String> extraLinks) {
  final found = <String, String>{};
  void add(String network, String value) {
    final clean = value.trim().replaceAll(RegExp(r'[\s./]+$'), '');
    if (clean.length < 2) return;
    // "@asha" and "instagram.com/asha" are the same account.
    final id = clean.toLowerCase().split('/').last.replaceFirst('@', '');
    found.putIfAbsent('$network $id', () => '$network: $clean');
  }

  // Returns the text with the links removed, so they are not read twice.
  String addLinks(String text) {
    for (final (network, pattern) in _socialLinks) {
      for (final match in pattern.allMatches(text)) {
        add(
          network,
          match[0]!.replaceFirst(
            RegExp(r'^(https?://)?(www\.)?', caseSensitive: false),
            '',
          ),
        );
      }
      text = text.replaceAll(pattern, ' ');
    }
    return text;
  }

  extraLinks.forEach(addLinks);
  for (final page in pages) {
    for (final code in page.barcodes) {
      final upi = RegExp(r'^upi://pay\?(?:.*&)?pa=([^&\s]+)').firstMatch(code);
      if (upi != null) add('UPI', Uri.decodeComponent(upi[1]!));
      addLinks(code);
    }
    for (final line in CardParser._pageTexts(page)) {
      var text = addLinks(line);
      for (final match in _socialLabel.allMatches(text)) {
        add(
          _socialNames[match[1]!.toLowerCase().replaceAll(' ', '')]!,
          match[2]!,
        );
      }
      text = text.replaceAll(_socialLabel, ' ');
      for (final match in _bareHandle.allMatches(text)) {
        // "@gmail.com" or a globe icon read as "@" before a website.
        if (!_websitePattern.hasMatch(match[0]!)) add('Social', match[0]!);
      }
    }
  }
  // A named network beats a bare "@handle" for the same account.
  final named = {
    for (final key in found.keys)
      if (!key.startsWith('Social ')) key.split(' ').last,
  };
  found.removeWhere(
    (key, _) =>
        key.startsWith('Social ') && named.contains(key.split(' ').last),
  );
  return found.values.toList();
}

final _jobWords = RegExp(
  r'\b(founder|co-founder|cofounder|director|manager|ceo|cto|cfo|coo|cmo|'
  r'proprietor|owner|partner|president|executive|officer|consultant|engineer|'
  r'designer|developer|advocate|architect)\b',
  caseSensitive: false,
);
final _addressWords = RegExp(
  r'\b(road|rd|nagar|street|plot|floor|shop|tower|complex|colony|sector|'
  r'society|mandir|near|opp|chowk|marg|lane|plaza|arcade|estate|gidc|'
  r'surat|ahmedabad|vadodara|rajkot|mumbai|pune|delhi|bengaluru|bangalore|'
  r'chennai|hyderabad|kolkata|jaipur|gujarat)\b|\b[1-9]\d{2}\s?\d{3}\b',
  caseSensitive: false,
);
final _companyWords = RegExp(
  r'\b(pvt|ltd|limited|llp|inc|agency|studios?|enterprises?|technologies|'
  r'solutions|industries|associates|consultancy|traders|infotech|'
  r'hospital|clinic|academy)\b',
  caseSensitive: false,
);

String _letters(String value) => value
    .toLowerCase()
    .replaceAll(RegExp('[àáâäãå]'), 'a')
    .replaceAll(RegExp('[èéêë]'), 'e')
    .replaceAll(RegExp('[ìíîï]'), 'i')
    .replaceAll(RegExp('[òóôöõ]'), 'o')
    .replaceAll(RegExp('[ùúûü]'), 'u')
    .replaceAll(RegExp(r'[^a-z0-9]'), '');

/// "dholiya@gmail.com" is a cut-off reading of "mohitdholiya@gmail.com".
List<String> _dropPartialEmails(List<String> emails) => [
  for (final email in emails)
    if (!emails.any((other) => other != email && other.endsWith(email))) email,
];

extension _CardDetails on CardParser {
  ExtractedCard _withDetails(
    List<OcrPage> pages, {
    required List<String> names,
    required List<String> phones,
    required List<String> emails,
  }) {
    final vcards = [
      for (final page in pages)
        for (final code in page.barcodes)
          if (_parseVCard(code) case final card?) card,
    ];

    final websites = <String, String>{};
    void addWebsite(String raw) {
      final site = raw
          .trim()
          .replaceFirst(RegExp(r'^https?://', caseSensitive: false), '')
          .replaceFirst(RegExp(r'/+$'), '')
          .toLowerCase();
      final host = site.split('/').first.replaceFirst('www.', '');
      if (host.isEmpty || _freeDomains.contains(host)) return;
      // Social profiles are listed as handles, not as the company website.
      if (_socialLinks.any((link) => link.$2.hasMatch(site))) return;
      websites.putIfAbsent(site.replaceFirst('www.', ''), () => site);
    }

    for (final card in vcards) {
      card.urls.forEach(addWebsite);
    }
    for (final page in pages) {
      // A QR code that is just a link is the company's page.
      for (final code in page.barcodes) {
        if (code.trim().toLowerCase().startsWith('http')) addWebsite(code);
      }
      for (final text in CardParser._pageTexts(page)) {
        final noEmails = text.replaceAll(
          RegExp(r'[A-Za-z0-9._%+\-]+\s*@\s*[A-Za-z0-9.\-]+'),
          ' ',
        );
        for (final match in _websitePattern.allMatches(noEmails)) {
          addWebsite(match[0]!);
        }
      }
    }

    final addresses = <String>[
      for (final card in vcards) ...card.addresses,
      for (final page in pages) ..._addresses(page),
    ];

    // The logo text that matches the website or email is not a person.
    final stems = _brandStems(websites.values, emails);
    names = names.where((n) => !stems.contains(_letters(n))).toList();

    final socials = _socials(pages, [for (final c in vcards) ...c.urls]);
    var people = _splitPeople(pages);
    if (people.length < 2) {
      // Best name: the QR contact, then the one printed right above the
      // number, then a full name rather than a single word.
      final exact = vcards.map((c) => c.name).nonNulls.firstOrNull;
      final above = people.firstOrNull?.name;
      final full = names.where((n) => n.contains(' ')).firstOrNull;
      final name = exact ?? above ?? full ?? names.firstOrNull ?? '';
      names = [if (name.isNotEmpty) name, ...names.where((n) => n != name)];
      people = [
        ExtractedPerson(
          name: name,
          phones: phones,
          emails: emails,
          socials: socials,
          title:
              vcards.map((c) => c.title).nonNulls.firstOrNull ??
              _anyTitle(pages),
        ),
      ];
    } else {
      // An email with a person's name in it is theirs. Others are shared.
      bool owns(ExtractedPerson person, String value) {
        // The mailbox of an email, or the handle of a social entry.
        final local = _letters(
          value.contains(': ')
              ? value.split(': ').last
              : value.split('@').first,
        );
        return person.name
            .split(RegExp(r'\s+'))
            .map(_letters)
            .any((word) => word.length >= 4 && local.contains(word));
      }

      final owned = people;
      people = [
        for (final person in owned)
          ExtractedPerson(
            name: person.name,
            phones: person.phones,
            title: person.title,
            emails: [
              for (final email in emails)
                if (owns(person, email) || !owned.any((p) => owns(p, email)))
                  email,
            ],
            socials: [
              for (final social in socials)
                if (owns(person, social) || !owned.any((p) => owns(p, social)))
                  social,
            ],
          ),
      ];
    }

    final company =
        vcards.map((c) => c.organisation).nonNulls.firstOrNull ??
        _company(
          pages,
          websites: websites.values.toList(),
          emails: emails,
          personNames: [for (final p in people) p.name],
        );

    return ExtractedCard(
      names: names,
      phones: phones,
      emails: emails,
      rawText: CardParser._rawText(pages),
      people: people,
      company: company,
      websites: websites.values.toList(),
      addresses: addresses.toSet().toList(),
    );
  }

  /// Finds who owns which number from where things are printed. Numbers are
  /// first grouped into columns, then each column takes the name above it.
  /// A second column with its own heading is a second person even when that
  /// heading could not be read properly.
  List<ExtractedPerson> _splitPeople(List<OcrPage> pages) {
    final people = <ExtractedPerson>[];
    for (final page in pages) {
      final lines = CardParser._orderedLines(page);
      List<String> phonesIn(OcrLine line) =>
          _extractPhones(OcrPage(isFront: page.isFront, lines: [line]));

      bool sameColumn(OcrLine a, OcrLine b) =>
          math.min(a.right, b.right) - math.max(a.left, b.left) >
          0.3 * math.min(a.width, b.width);

      // The text printed right above a line, if any.
      OcrLine? lineAbove(OcrLine line) {
        OcrLine? best;
        for (final other in lines) {
          if (identical(other, line) || other.top >= line.top) continue;
          if (!sameColumn(other, line) ||
              line.top - other.bottom > line.height * 1.8) {
            continue;
          }
          if (best == null || other.top > best.top) best = other;
        }
        return best;
      }

      // Each column: the heading above its first number, and all its numbers.
      final columns = <OcrLine, Set<String>>{};
      final headless = <String>{};
      // "Rahul: 98765 43210": the name is on the number's own line.
      final inline = <OcrLine, String>{
        for (final line in lines)
          if (phonesIn(line).isNotEmpty)
            if (_nameBesideNumber(line.text) case final name?) line: name,
      };
      // One such line may be a stray word, so two people are needed.
      final useInline = inline.values.toSet().length > 1;

      for (final line in lines) {
        final found = phonesIn(line);
        if (found.isEmpty) continue;
        if (useInline && inline.containsKey(line)) {
          columns.putIfAbsent(line, () => <String>{}).addAll(found);
          continue;
        }
        var above = lineAbove(line);
        // Step over other numbers and a job title to reach the name.
        while (above != null &&
            (phonesIn(above).isNotEmpty || _jobWords.hasMatch(above.text))) {
          above = lineAbove(above);
        }
        if (above == null) {
          headless.addAll(found);
        } else {
          columns.putIfAbsent(above, () => <String>{}).addAll(found);
        }
      }

      final named = <OcrLine, String>{
        for (final heading in columns.keys)
          if ((useInline ? inline[heading] : null) ?? _personName(heading.text)
              case final name?)
            heading: name,
      };
      if (named.isEmpty) continue;
      final spare = <String>{...headless};
      final found = <ExtractedPerson>[];
      for (final MapEntry(key: heading, value: phones) in columns.entries) {
        // A heading level with a real name, beside it, is a name too.
        final beside = named.keys.any(
          (other) =>
              !identical(other, heading) &&
              (other.top - heading.top).abs() < other.height &&
              !sameColumn(other, heading),
        );
        final name = named[heading];
        if (name != null || (beside && _looksLikeHeading(heading.text))) {
          found.add(
            ExtractedPerson(
              name: name ?? _lettersOnly(heading.text),
              title: _titleBelow(lines, heading),
              phones: phones.toList(),
            ),
          );
        } else {
          spare.addAll(phones);
        }
      }
      // A shared number, such as an office line, goes to the first person.
      if (spare.isNotEmpty) {
        final first = found.first;
        found[0] = ExtractedPerson(
          name: first.name,
          title: first.title,
          phones: {...first.phones, ...spare}.toList(),
        );
      }
      people.addAll(found);
    }

    // The same person printed on both sides.
    final merged = <String, ExtractedPerson>{};
    for (final (i, p) in people.indexed) {
      final key = p.name.isEmpty ? '#$i' : p.name.toLowerCase();
      final old = merged[key];
      merged[key] = old == null
          ? p
          : ExtractedPerson(
              name: old.name,
              title: old.title.isEmpty ? p.title : old.title,
              phones: {...old.phones, ...p.phones}.toList(),
            );
    }
    return merged.values.toList();
  }

  /// Letters, dots and spaces only, with glued words pulled apart
  /// ("AshaK.Rao7" -> "Asha K. Rao").
  String _lettersOnly(String raw) {
    final text = raw
        .replaceAll(RegExp(r"[^A-Za-z.' ]"), ' ')
        .replaceAll('.', '. ')
        .replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]}')
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(RegExp(r"^[ .']+|[ .']+$"), '');
    return CardParser._normalizeName(text);
  }

  /// The name printed on the same line as a number, or null.
  String? _nameBesideNumber(String raw) {
    if (raw.contains('@')) return null;
    final text = _lettersOnly(
      raw.replaceAll(
        RegExp(
          r'\b(tel|telephone|phone|ph|mo|mob|mobile|cell|contact|call|'
          r'whatsapp|office|off|fax|landline|helpline|no|number|gst|gstin|'
          r'pin|pincode|india|sales|support)\b',
          caseSensitive: false,
        ),
        ' ',
      ),
    );
    final words = text.split(' ').length;
    if (text.length < 3 || words > 3 || !CardParser._isNameLine(text)) {
      return null;
    }
    return _companyWords.hasMatch(text) || _jobWords.hasMatch(text)
        ? null
        : text;
  }

  /// The person's name on a heading line, or null if it is not one.
  String? _personName(String raw) {
    // Digits inside a word mean it was misread or is not a name. Digits at
    // the edges are usually decoration.
    if (RegExp(r'[A-Za-z][0-9@][A-Za-z]|[@/:]\S').hasMatch(raw)) return null;
    final name = _lettersOnly(raw);
    final words = name.split(' ').length;
    if (words < 2 || words > 4 || !CardParser._isNameLine(name)) return null;
    return _companyWords.hasMatch(name) ? null : name;
  }

  /// Text that could be a name even though it did not read cleanly.
  bool _looksLikeHeading(String text) =>
      RegExp(r'[A-Za-z]').allMatches(text).length >= 4 &&
      !text.contains('@') &&
      !_websitePattern.hasMatch(text) &&
      !_addressWords.hasMatch(text) &&
      !_companyWords.hasMatch(text) &&
      !RegExp(
        r'^\W*(tel|phone|ph|mob|mobile|cell|contact|whatsapp|office|fax)\b',
        caseSensitive: false,
      ).hasMatch(text);

  String _titleBelow(List<OcrLine> lines, OcrLine name) {
    for (final line in lines) {
      final gap = line.top - name.bottom;
      if (gap > -name.height * 0.5 &&
          gap < name.height * 1.5 &&
          line.left < name.right &&
          line.right > name.left &&
          _jobWords.hasMatch(line.text)) {
        return CardParser._cleanLine(line.text);
      }
    }
    return '';
  }

  String _anyTitle(List<OcrPage> pages) {
    for (final page in pages) {
      for (final text in CardParser._pageTexts(page)) {
        if (_jobWords.hasMatch(text) &&
            text.split(' ').length <= 5 &&
            !text.contains('@')) {
          return text;
        }
      }
    }
    return '';
  }

  /// Puts back together a printed line that was read as two pieces
  /// ("SiliconSh" + "opper, Udhna").
  List<OcrLine> _joinRows(OcrPage page) {
    final out = <OcrLine>[];
    for (final line in CardParser._orderedLines(page)) {
      final i = out.indexWhere(
        (other) =>
            (line.top - other.top).abs() < other.height * 0.4 &&
            (line.left - other.right).abs() < other.height,
      );
      if (i < 0) {
        out.add(line);
        continue;
      }
      final first = out[i];
      final space = RegExp(r'^[a-z]').hasMatch(line.text) ? '' : ' ';
      out[i] = OcrLine(
        text: '${first.text}$space${line.text}',
        left: first.left,
        top: first.top,
        right: line.right,
        bottom: math.max(first.bottom, line.bottom),
      );
    }
    return out;
  }

  List<String> _addresses(OcrPage page) {
    final out = <String>[];
    OcrLine? previous;
    for (final line in _joinRows(page)) {
      final text = CardParser._cleanLine(line.text);
      final marked = RegExp(r'^(add|address|addr)\b', caseSensitive: false);
      if (!(_addressWords.hasMatch(text) || marked.hasMatch(text)) ||
          text.contains('@') ||
          _websitePattern.hasMatch(text)) {
        continue;
      }
      final continues =
          previous != null &&
          !marked.hasMatch(text) &&
          line.top - previous.bottom < previous.height * 0.8 &&
          (line.left - previous.left).abs() < 0.08;
      final value = text.replaceFirst(
        RegExp(r'^(add|address|addr)\s*[:\-.]+\s*', caseSensitive: false),
        '',
      );
      if (continues) {
        out.last = '${out.last.replaceFirst(RegExp(r',$'), '')}, $value';
      } else {
        out.add(value);
      }
      previous = line;
    }
    return out;
  }

  /// The printed name that matches the website or email address, else a line
  /// with a company word such as "Studios" or "Pvt Ltd".
  String _company(
    List<OcrPage> pages, {
    required List<String> websites,
    required List<String> emails,
    required List<String> personNames,
  }) {
    final stems = _brandStems(websites, emails);
    final people = personNames.map(_letters).toSet();

    bool usable(String text) =>
        !text.contains('@') &&
        !_websitePattern.hasMatch(text) &&
        !_addressWords.hasMatch(text) &&
        !people.contains(_letters(text));

    for (final page in pages) {
      final lines = CardParser._orderedLines(page);
      // A logo can be read as two pieces, so also try each line together
      // with the one printed right under it or right after it.
      final texts = <String>[
        for (final line in lines) CardParser._cleanLine(line.text),
        for (final top in lines)
          for (final under in lines)
            if (under.top > top.top &&
                under.top - top.bottom < top.height &&
                under.left < top.right &&
                under.right > top.left)
              '${CardParser._cleanLine(top.text)} '
                  '${CardParser._cleanLine(under.text)}',
        for (final first in lines)
          for (final next in lines)
            if (next.left > first.left &&
                next.left - first.right < first.height * 2 &&
                (next.top - first.top).abs() < first.height * 0.5)
              '${CardParser._cleanLine(first.text)} '
                  '${CardParser._cleanLine(next.text)}',
      ];
      for (var text in texts) {
        if (!usable(text)) continue;
        for (final stem in stems) {
          final key = _letters(text);
          if (!key.startsWith(stem) || key.length > stem.length + 2) continue;
          // Drop a misread logo mark such as the "e" in "MyOffere".
          final extra = key.length - stem.length;
          text = text.substring(0, text.length - extra).trim();
          return CardParser._normalizeName(text.replaceAll('ä', 'a'));
        }
      }
    }
    for (final page in pages) {
      final texts = CardParser._pageTexts(page);
      for (var i = 0; i < texts.length; i++) {
        final text = texts[i];
        if (!usable(text) || !_companyWords.hasMatch(text)) continue;
        if (text.split(' ').length > 6) continue;
        // "BOLLYWOOD" / "STUDIOS" on two lines.
        final joined = !text.contains(' ') && i > 0 && usable(texts[i - 1])
            ? '${texts[i - 1]} $text'
            : text;
        return CardParser._normalizeName(joined);
      }
    }
    return '';
  }
}

/// Words a company is likely known by: its website name, its own email
/// domain, or the first part of a free email address.
Set<String> _brandStems(Iterable<String> websites, List<String> emails) {
  final stems = <String>{
    for (final site in websites)
      _letters(site.replaceFirst('www.', '').split('.').first),
    for (final email in emails)
      if (!_freeDomains.contains(email.split('@').last))
        _letters(email.split('@').last.split('.').first),
  };
  for (final email in emails) {
    if (!_freeDomains.contains(email.split('@').last)) continue;
    final parts = email.split('@').first.split('.');
    // "bookmyoffer.official" is a business; "mohit.dholiya" is a person.
    if (parts.length == 2 &&
        const {'official', 'info', 'sales', 'contact'}.contains(parts[1])) {
      stems.add(_letters(parts[0]));
    } else if (parts.length == 1 && !RegExp(r'\d').hasMatch(parts[0])) {
      stems.add(_letters(parts[0]));
    }
  }
  return stems..removeWhere((stem) => stem.length < 4);
}
