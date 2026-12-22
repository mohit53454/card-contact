import 'dart:math' as math;

import 'package:phone_numbers_parser/phone_numbers_parser.dart';

part 'card_details.dart';

/// One line of text found in a card photo.
///
/// [left], [top], [right] and [bottom] are fractions (0..1) of the photo
/// size, with the origin at the top-left corner.
class OcrLine {
  const OcrLine({
    required this.text,
    this.left = 0,
    this.top = 0,
    this.right = 1,
    this.bottom = 0,
    this.confidence,
  });

  final String text;
  final double left;
  final double top;
  final double right;
  final double bottom;
  final double? confidence;

  double get height => (bottom - top).abs();
  double get width => (right - left).abs();
}

/// The text and QR codes found in one photo of a card.
class OcrPage {
  const OcrPage({
    required this.isFront,
    required this.lines,
    this.barcodes = const [],
  });

  final bool isFront;
  final List<OcrLine> lines;
  final List<String> barcodes;
}

/// One person printed on a card, with the numbers and emails that are theirs.
class ExtractedPerson {
  const ExtractedPerson({
    this.name = '',
    this.phones = const [],
    this.emails = const [],
    this.title = '',
    this.socials = const [],
  });

  /// "Instagram: @handle" style entries.
  final List<String> socials;
  final String name;
  final List<String> phones;
  final List<String> emails;
  final String title;
}

/// Name, phone and email candidates found on a card. Lists are ordered
/// best-first; the first item is the main value for that field.
class ExtractedCard {
  const ExtractedCard({
    this.names = const [],
    this.phones = const [],
    this.emails = const [],
    this.rawText = '',
    this.people = const [],
    this.company = '',
    this.websites = const [],
    this.addresses = const [],
  });

  /// Everyone on the card. Company, website and address are shared by all.
  final List<ExtractedPerson> people;
  final String company;
  final List<String> websites;
  final List<String> addresses;

  final List<String> names;
  final List<String> phones;
  final List<String> emails;
  final String rawText;

  String? get name => names.isEmpty ? null : names.first;
  String? get phone => phones.isEmpty ? null : phones.first;
  String? get email => emails.isEmpty ? null : emails.first;

  bool get isEmpty => names.isEmpty && phones.isEmpty && emails.isEmpty;
}

/// Reads name, phone and email from the text of one or two card photos.
///
/// All work is local. Phones are validated with libphonenumber metadata and
/// names are ranked with layout rules (font size, position, wording).
class CardParser {
  const CardParser({
    this.defaultCountry,
    this.fallbackCountries = const [
      IsoCode.IN,
      IsoCode.US,
      IsoCode.GB,
      IsoCode.AE,
      IsoCode.AU,
      IsoCode.CA,
      IsoCode.SG,
    ],
  });

  /// Country of the user. Used for numbers written in local format.
  final IsoCode? defaultCountry;

  /// Countries tried, in order, when the user country does not match.
  final List<IsoCode> fallbackCountries;

  ExtractedCard parse(List<OcrPage> pages) {
    final names = _RankedList<String>((value) => value.trim().toLowerCase());
    final phones = _RankedList<String>((value) => _phoneKey(value));
    final emails = _RankedList<String>((value) => value.trim().toLowerCase());

    // 1. Contact QR codes (vCard) are exact, so they go first.
    for (final page in pages) {
      for (final raw in page.barcodes) {
        final card = _parseVCard(raw);
        if (card == null) continue;
        final name = card.name;
        if (name != null && name.isNotEmpty) names.add(name);
        for (final phone in card.phones) {
          phones.add(_formatOrRawPhone(phone));
        }
        for (final email in card.emails) {
          final cleaned = _cleanEmail(email);
          if (cleaned != null) emails.add(cleaned);
        }
      }
    }

    // 2. Values written after a label ("Name:", "Email:", "Phone Num:").
    //    This works for handwriting and for any layout: the position of
    //    the text on the photo does not matter.
    for (final page in pages) {
      final labelled = _extractLabelled(page);
      for (final email in labelled.emails) {
        emails.add(email);
      }
      for (final phone in labelled.phones) {
        phones.add(phone);
      }
      for (final name in labelled.names) {
        names.add(name);
      }
    }

    // 3. Emails, phones and names from the recognized text.
    for (final page in pages) {
      for (final email in _extractEmails(page)) {
        emails.add(email);
      }
    }
    for (final page in pages) {
      for (final phone in _extractPhones(page)) {
        phones.add(phone);
      }
    }
    for (final name in _extractNames(pages)) {
      names.add(name);
    }

    // 4. Handwriting OCR sometimes drops one letter from a name ("dhoiya"
    //    for "dholiya"). The same word is often spelled correctly on another
    //    line, for example in the email line, so repair the name from it.
    final ocrWords = _allOcrWords(pages);
    final emailWords = _emailContextWords(pages);
    final fixedNames = _RankedList<String>(
      (value) => value.trim().toLowerCase(),
    );
    for (final name in names.values) {
      fixedNames.add(_repairNameWords(name, ocrWords, emailWords));
    }

    // 5. Handwritten notes often break the email over several text boxes:
    //    "email:- mohit" / "dhoiya438" / "gmail.com". Rebuild it from the
    //    name words and the digits next to the name.
    if (emails.values.isEmpty) {
      final rebuilt = _reconstructEmail(pages, fixedNames.values);
      if (rebuilt != null) emails.add(rebuilt);
    }

    return _withDetails(
      pages,
      names: fixedNames.values.take(4).toList(),
      // No limit: every number and email on the card is kept.
      phones: phones.values,
      emails: _dropPartialEmails(emails.values),
    );
  }

  // ---------------------------------------------------------------------------
  // Shared helpers
  // ---------------------------------------------------------------------------

  static List<OcrLine> _orderedLines(OcrPage page) {
    final indexed = <(int, OcrLine)>[
      for (var i = 0; i < page.lines.length; i++) (i, page.lines[i]),
    ];
    indexed.sort((a, b) {
      final byTop = a.$2.top.compareTo(b.$2.top);
      if (byTop != 0) return byTop;
      final byLeft = a.$2.left.compareTo(b.$2.left);
      if (byLeft != 0) return byLeft;
      return a.$1.compareTo(b.$1);
    });
    return [for (final entry in indexed) entry.$2];
  }

  /// Collapses spaces, normalizes dashes and trims edge punctuation.
  static String _cleanLine(String raw) {
    var text = raw
        .replaceAllMapped(
          RegExp(r'\b([A-Z]{2,})8([A-Z]{2,})\b'),
          (m) => '${m[1]}S${m[2]}',
        )
        // A zero between capitals is the letter O ("BOLLYW00D").
        .replaceAllMapped(
          RegExp(r'(?<=[A-Z]{2})0{1,2}(?=[A-Z])'),
          (m) => 'O' * m[0]!.length,
        )
        // Stray corner marks from the card's decoration.
        .replaceAll(RegExp(r'[\u300C-\u3011]'), '')
        .replaceAll('\u00A0', ' ')
        .replaceAll(RegExp(r'[\u2010-\u2015\u2212]'), '-');
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    text = text.replaceAll(RegExp(r'^[\s\-|\u2022*\u00b7,;:_]+'), '');
    text = text.replaceAll(RegExp(r'[\s\-|\u2022*\u00b7,;:_]+$'), '');
    return text;
  }

  static List<String> _pageTexts(OcrPage page) {
    return _orderedLines(page)
        .map((line) => _cleanLine(line.text))
        .where((text) => text.isNotEmpty)
        .toList();
  }

  static String _rawText(List<OcrPage> pages) {
    final parts = <String>[];
    for (final page in pages) {
      final lines = _pageTexts(page);
      if (lines.isNotEmpty) parts.add(lines.join('\n'));
    }
    return parts.join('\n\n');
  }

  // ---------------------------------------------------------------------------
  // Emails
  // ---------------------------------------------------------------------------

  static final RegExp _emailPattern = RegExp(
    r'[A-Za-z0-9][A-Za-z0-9._%+\-]*@[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)+',
  );

  List<String> _extractEmails(OcrPage page) {
    final texts = _pageTexts(page);
    final found = <String>[];
    for (var i = 0; i < texts.length; i++) {
      final variants = <String>[_normalizeEmailText(texts[i])];
      if (i + 1 < texts.length && _isEmailWrap(texts[i], texts[i + 1])) {
        variants.add(
          _normalizeEmailText('${texts[i].trim()}${texts[i + 1].trim()}'),
        );
      }
      for (final variant in variants) {
        for (final match in _emailPattern.allMatches(variant)) {
          final cleaned = _cleanEmail(match.group(0)!);
          if (cleaned != null) found.add(cleaned);
        }
      }
    }
    return found;
  }

  /// Joins "name @ domain . com" style OCR output into one token.
  static String _normalizeEmailText(String raw) {
    var text = raw.trim();
    if (!text.contains('@')) return text;
    text = text.replaceAll(RegExp(r'\s*@\s*'), '@');
    text = text.replaceAllMapped(
      RegExp(r'([A-Za-z0-9])\s*\.\s*([A-Za-z0-9])'),
      (match) => '${match[1]}.${match[2]}',
    );
    return text;
  }

  /// True when an email is broken over two lines.
  static bool _isEmailWrap(String current, String next) {
    final c = current.trim();
    final n = next.trim();
    if (c.isEmpty || n.isEmpty) return false;
    if (c.endsWith('@')) return true;
    if (RegExp(r'@[A-Za-z0-9\-]+$').hasMatch(c) &&
        RegExp(r'^(\.[A-Za-z0-9\-]+)+$|^[A-Za-z0-9\-]+(\.[A-Za-z0-9\-]+)+$')
            .hasMatch(n)) {
      return true;
    }
    if (RegExp(r'^[A-Za-z0-9._%+\-]+$').hasMatch(c) && n.startsWith('@')) {
      return true;
    }
    return false;
  }

  static String? _cleanEmail(String raw) {
    var email = raw.trim();
    email = email.replaceAll(RegExp(r'^[^A-Za-z0-9]+'), '');
    email = email.replaceAll(RegExp(r'[^A-Za-z0-9]+$'), '');
    final at = email.indexOf('@');
    if (at <= 0 || at != email.lastIndexOf('@')) return null;
    final local = email.substring(0, at);
    final domain = email.substring(at + 1);
    if (local.length > 64 || domain.length < 4) return null;
    if (local.startsWith('.') || local.endsWith('.')) return null;
    if (local.contains('..') || domain.contains('..')) return null;
    final labels = domain.split('.');
    if (labels.length < 2) return null;
    final tld = labels.last;
    if (tld.length < 2 || !RegExp(r'^[A-Za-z]{2,}$').hasMatch(tld)) return null;
    for (final label in labels) {
      if (label.isEmpty || label.startsWith('-') || label.endsWith('-')) {
        return null;
      }
    }
    return email.toLowerCase();
  }

  // ---------------------------------------------------------------------------
  // Phones
  // ---------------------------------------------------------------------------

  static final RegExp _phoneCandidatePattern = RegExp(
    r'(?:\+|00)?\(?\d[\d\s().\-]{4,22}\d',
  );
  static final RegExp _phoneOnly = RegExp(r'^[\d\s().\-]+$');
  static final RegExp _phoneWithLabel = RegExp(
    r'^(tel|tele|phone|ph|mob|mobile|cell|call|contact|whatsapp|fax|office|direct|res)[^\d]{0,4}[\d\s().\-]+$',
    caseSensitive: false,
  );
  static final RegExp _postalStart = RegExp(
    r'^\s*(pin|pincode|pin\s*code|zip|zip\s*code|postal|post\s*box)\b',
    caseSensitive: false,
  );
  static final RegExp _documentStart = RegExp(
    r'^\s*(gst|gstin|pan|account|ac|invoice|licence|license|cin|policy|passport|employee|emp|ref|reference|serial|sr|tax|tan|tin|vat|reg|registration|udyam|msme)\b',
    caseSensitive: false,
  );
  static final RegExp _phoneWordAnywhere = RegExp(
    r'\b(tel|tele|phone|ph|mob|mobile|cell|call|contact|whatsapp)\b',
    caseSensitive: false,
  );
  static final RegExp _faxLabelAtEnd = RegExp(
    r'(?:^|[^a-z])(fax|f)[.\s:\-]*$',
    caseSensitive: false,
  );
  static final RegExp _phoneLabelAtEnd = RegExp(
    r'(?:^|[^a-z])(tel|tele|phone|ph|mob|mobile|cell|call|contact|whatsapp|office|direct|res|m|t)[.\s:\-]*$',
    caseSensitive: false,
  );

  List<String> _extractPhones(OcrPage page) {
    final lines = _phoneLogicalLines(page);
    final candidates = <_PhoneCandidate>[];
    var order = 0;
    for (final line in lines) {
      final lower = line.toLowerCase();
      final hasPhoneWord = _phoneWordAnywhere.hasMatch(lower);
      final postalLine =
          _postalStart.hasMatch(lower) || _documentStart.hasMatch(lower);
      for (final match in _phoneCandidatePattern.allMatches(line)) {
        final raw = match.group(0)!;
        final before = lower.substring(0, match.start);
        if (RegExp(r'(pin|pincode|zip|postal)\s*[:\-]?\s*$').hasMatch(before)) {
          continue;
        }
        if (postalLine && !hasPhoneWord) continue;
        final trimmedBefore = before.trimRight();
        if (trimmedBefore.endsWith('@') || trimmedBefore.endsWith('.')) {
          // Inside a broken e-mail or domain name.
          continue;
        }
        final isFax = _faxLabelAtEnd.hasMatch(trimmedBefore);
        final hasLabel =
            hasPhoneWord ||
            _phoneLabelAtEnd.hasMatch(trimmedBefore) ||
            RegExp(
              r'^\s*(tel|tele|phone|ph|mob|mobile|cell|call|contact|whatsapp|office|direct)\b',
              caseSensitive: false,
            ).hasMatch(lower);
        final candidate = _parsePhone(
          raw,
          isFax: isFax,
          hasLabel: hasLabel,
          isFront: page.isFront,
          order: order,
        );
        if (candidate != null) {
          candidates.add(candidate);
          order++;
        }
      }
    }
    candidates.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      return byScore != 0 ? byScore : a.order.compareTo(b.order);
    });
    final result = <String>[];
    final seen = <String>{};
    for (final candidate in candidates) {
      if (!candidate.isFax && seen.add(candidate.key)) {
        result.add(candidate.display);
      }
    }
    return result;
  }

  /// Joins phone numbers that are broken over two lines.
  List<String> _phoneLogicalLines(OcrPage page) {
    final texts = _pageTexts(page);
    final out = <String>[];
    var i = 0;
    while (i < texts.length) {
      var current = texts[i];
      while (i + 1 < texts.length &&
          _isPhoneContinuation(current, texts[i + 1])) {
        current = '${current.trimRight()} ${texts[i + 1].trim()}';
        i++;
      }
      out.add(current);
      i++;
    }
    return out;
  }

  static bool _isPhoneContinuation(String current, String next) {
    final c = current.trim();
    final n = next.trim();
    if (c.isEmpty || n.isEmpty) return false;
    if (!_phoneOnly.hasMatch(n)) return false;
    final nextDigits = n.replaceAll(RegExp(r'\D'), '');
    if (nextDigits.isEmpty || nextDigits.length > 9) return false;
    final currentDigits = c.replaceAll(RegExp(r'\D'), '');
    if (currentDigits.length < 4) return false;
    if (c.endsWith('-') || c.endsWith('(')) return true;
    if (!RegExp(r'\d$').hasMatch(c)) return false;
    return _phoneOnly.hasMatch(c) || _phoneWithLabel.hasMatch(c);
  }

  List<IsoCode?> _countryAttempts() {
    final out = <IsoCode?>[];
    final local = defaultCountry;
    if (local != null) out.add(local);
    for (final country in fallbackCountries) {
      if (!out.contains(country)) out.add(country);
    }
    return out;
  }

  _PhoneCandidate? _parsePhone(
    String raw, {
    required bool isFax,
    required bool hasLabel,
    required bool isFront,
    required int order,
  }) {
    var cleaned = raw.trim();
    cleaned = cleaned.replaceAll(RegExp(r'^[\s.\-]+|[\s.\-]+$'), '');
    final digits = cleaned.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 7 || digits.length > 15) return null;
    final hasPlus = cleaned.startsWith('+');
    final attempts = hasPlus ? <IsoCode?>[null] : _countryAttempts();
    for (final country in attempts) {
      try {
        final parsed = PhoneNumber.parse(cleaned, callerCountry: country);
        if (parsed.nsn.isEmpty || !parsed.isValid()) continue;
        final intlDigits = parsed.international.replaceAll(RegExp(r'\D'), '');
        if (intlDigits.length < 8 || intlDigits.length > 15) continue;
        if (!intlDigits.endsWith(parsed.nsn)) continue;
        final isMobile = parsed.isValid(type: PhoneNumberType.mobile);
        var score = isMobile ? 3.0 : 1.0;
        if (hasPlus) score += 2.0;
        if (hasLabel) score += 1.5;
        if (isFax) score -= 4.0;
        if (isFront) score += 0.5;
        score -= order * 0.05;
        return _PhoneCandidate(
          display: parsed.format(),
          key: intlDigits,
          score: score,
          order: order,
          isFax: isFax,
        );
      } on PhoneNumberException {
        continue;
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  /// Formats a vCard phone number with the pretty international format.
  String _formatOrRawPhone(String raw) {
    final cleaned = raw.trim().replaceFirst(
      RegExp(r'^tel:', caseSensitive: false),
      '',
    );
    final digits = cleaned.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 7 || digits.length > 15) return cleaned;
    final candidate = _parsePhone(
      cleaned,
      isFax: false,
      hasLabel: true,
      isFront: true,
      order: 0,
    );
    return candidate?.display ?? cleaned;
  }

  static String _phoneKey(String value) {
    final digits = value.replaceAll(RegExp(r'\D'), '');
    return digits.length > 10 ? digits.substring(digits.length - 10) : digits;
  }

  // ---------------------------------------------------------------------------
  // Labels ("Name:-", "email:-", "Phone Num:-")
  // ---------------------------------------------------------------------------

  static const Map<String, _LabelKind> _labelKeywords = {
    'name': _LabelKind.name,
    'naam': _LabelKind.name,
    'nam': _LabelKind.name,
    'fullname': _LabelKind.name,
    'email': _LabelKind.email,
    'emai': _LabelKind.email,
    'emaul': _LabelKind.email,
    'emall': _LabelKind.email,
    'mail': _LabelKind.email,
    'mailid': _LabelKind.email,
    'emailid': _LabelKind.email,
    'phone': _LabelKind.phone,
    'phon': _LabelKind.phone,
    'phne': _LabelKind.phone,
    'phn': _LabelKind.phone,
    'ph': _LabelKind.phone,
    'mob': _LabelKind.phone,
    'moble': _LabelKind.phone,
    'moblie': _LabelKind.phone,
    'mobile': _LabelKind.phone,
    'cell': _LabelKind.phone,
    'tel': _LabelKind.phone,
    'tele': _LabelKind.phone,
    'contact': _LabelKind.phone,
    'whatsapp': _LabelKind.phone,
    'whatsap': _LabelKind.phone,
    'number': _LabelKind.phone,
    'num': _LabelKind.phone,
  };

  /// Longer label words that may have one wrong letter from handwriting OCR.
  static const Map<String, _LabelKind> _fuzzyLabelWords = {
    'email': _LabelKind.email,
    'phone': _LabelKind.phone,
    'mobile': _LabelKind.phone,
    'contact': _LabelKind.phone,
    'whatsapp': _LabelKind.phone,
    'number': _LabelKind.phone,
    'telephone': _LabelKind.phone,
  };

  static const Set<String> _labelSuffixes = {
    'no',
    'nos',
    'num',
    'numb',
    'nun',
    'nurn',
    'number',
    'id',
  };

  /// Words before a label that mean it is not a phone label
  /// ("GST Number", "Invoice No", ...).
  static const Set<String> _labelSkipBefore = {
    'gst',
    'gstin',
    'pan',
    'account',
    'ac',
    'invoice',
    'licence',
    'license',
    'cin',
    'policy',
    'passport',
    'employee',
    'emp',
    'ref',
    'reference',
    'serial',
    'sr',
    'code',
    'pin',
    'zip',
    'postal',
    'fax',
    'registration',
    'regd',
    'reg',
    'udyam',
    'msme',
    'tan',
    'tin',
    'vat',
  };

  static _LabelKind? _labelKind(String token) {
    final direct = _labelKeywords[token];
    if (direct != null) return direct;
    // Glued labels from handwriting OCR: "PhoneNam", "PhoneNun".
    if (token.length >= 5 && token.startsWith('phon')) return _LabelKind.phone;
    if (token.length >= 5 && token.startsWith('phone')) return _LabelKind.phone;
    // Provider names such as "gmail" must not fuzzy-match "email".
    if (token.endsWith('mail')) return null;
    if (token.length < 5) return null;
    if (token.startsWith('e') && _editDistance(token, 'email') <= 2) {
      return _LabelKind.email;
    }
    for (final entry in _fuzzyLabelWords.entries) {
      final key = entry.key;
      if ((token.length - key.length).abs() > 1) continue;
      if (_editDistance(token, key) <= 1) return entry.value;
    }
    return null;
  }

  static bool _isLabelSuffix(String token) {
    if (_labelSuffixes.contains(token)) return true;
    return token.length >= 5 && _editDistance(token, 'number') <= 1;
  }

  static bool _isLabelSeparator(String ch) {
    return ch.trim().isEmpty || RegExp(r"[-:;!|=~.,'\u2019]").hasMatch(ch);
  }

  /// Finds label words in one line and where their value starts.
  static List<_LabelHit> _findLabelHits(String line) {
    final hits = <_LabelHit>[];
    final lower = line.toLowerCase();
    final tokens = RegExp(r'[A-Za-z]+').allMatches(lower).toList();
    var i = 0;
    while (i < tokens.length) {
      final token = tokens[i].group(0)!;
      var keywordIndex = i;
      var kind = _labelKind(token);
      if (kind == null && token.length >= 4) {
        // Handwriting OCR often writes a label with one wrong letter and a
        // mark right after it: "Nqme' mohit", "emal'- ...".
        final after = tokens[i].end < line.length ? line[tokens[i].end] : '';
        if (RegExp(r"[:;!|=~.,'\-]").hasMatch(after)) {
          if (_editDistance(token, 'name') <= 1) {
            kind = _LabelKind.name;
          } else if (_editDistance(token, 'email') <= 1) {
            kind = _LabelKind.email;
          } else if (token.length >= 5 && _editDistance(token, 'phone') <= 1) {
            kind = _LabelKind.phone;
          }
        }
      }
      if (kind == null &&
          token == 'full' &&
          i + 1 < tokens.length &&
          _labelKind(tokens[i + 1].group(0)!) == _LabelKind.name) {
        keywordIndex = i + 1;
        kind = _LabelKind.name;
      }
      if (kind == null) {
        i++;
        continue;
      }
      if (kind == _LabelKind.phone &&
          i > 0 &&
          _labelSkipBefore.contains(tokens[i - 1].group(0)!)) {
        i++;
        continue;
      }
      if (_insideEmailSpan(line, tokens[i].start, tokens[keywordIndex].end)) {
        i++;
        continue;
      }
      var endIndex = tokens[keywordIndex].end;
      var nextTokenIndex = keywordIndex + 1;
      var hasSuffix = false;
      if (nextTokenIndex < tokens.length &&
          _isLabelSuffix(tokens[nextTokenIndex].group(0)!)) {
        hasSuffix = true;
        endIndex = tokens[nextTokenIndex].end;
        nextTokenIndex++;
      }
      var pos = endIndex;
      while (pos < line.length && _isLabelSeparator(line[pos])) {
        // A dot inside a word ("gmail.com") is not a label separator,
        // but ".-" after a label is ("emcul.-mohit").
        if (line[pos] == '.' &&
            pos + 1 < line.length &&
            RegExp(r'[A-Za-z0-9]').hasMatch(line[pos + 1])) {
          break;
        }
        pos++;
      }
      final separatorText = line.substring(endIndex, pos);
      final hasSeparator = separatorText.contains(RegExp(r'[^ \t]'));
      final atLineEnd = pos >= line.length;
      final nextChar = atLineEnd ? '' : line[pos];
      final rest = atLineEnd ? '' : line.substring(pos);
      final accepted =
          hasSeparator ||
          hasSuffix ||
          atLineEnd ||
          (kind == _LabelKind.name &&
              keywordIndex == 0 &&
              RegExp(r'^[A-Za-z]').hasMatch(rest.trim())) ||
          (kind == _LabelKind.phone && RegExp(r'^[\d+(]').hasMatch(nextChar)) ||
          (kind == _LabelKind.email && rest.contains('@'));
      if (!accepted) {
        i++;
        continue;
      }
      hits.add(_LabelHit(kind, tokens[i].start, pos));
      i = nextTokenIndex;
    }
    return hits;
  }

  static bool _insideEmailSpan(String line, int start, int end) {
    for (final match in _emailPattern.allMatches(line)) {
      if (start < match.end && end > match.start) return true;
    }
    return false;
  }

  /// Reads values from labels on one page. Works for any text position:
  /// values may be on the same line, on the next line, or on the line above.
  _LabelledResult _extractLabelled(OcrPage page) {
    final result = _LabelledResult();
    final lines = <String>[];
    final boxes = <OcrLine>[];
    for (final ordered in _orderedLines(page)) {
      final text = _cleanLine(ordered.text);
      if (text.isEmpty) continue;
      lines.add(text);
      boxes.add(ordered);
    }
    final hitsByLine = <List<_LabelHit>>[
      for (final line in lines) _findLabelHits(line),
    ];
    final used = <bool>[for (final hits in hitsByLine) hits.isNotEmpty];
    for (var i = 0; i < lines.length; i++) {
      final hits = hitsByLine[i];
      if (hits.isEmpty) continue;
      final line = lines[i];
      for (var h = 0; h < hits.length; h++) {
        final hit = hits[h];
        final segmentEnd = h + 1 < hits.length
            ? hits[h + 1].start
            : line.length;
        var value = '';
        if (hit.valueStart < segmentEnd) {
          value = _trimLabelValue(line.substring(hit.valueStart, segmentEnd));
        }
        switch (hit.kind) {
          case _LabelKind.email:
            _handleLabelledEmail(value, i, lines, used, result);
          case _LabelKind.phone:
            _handleLabelledPhone(value, i, lines, used, result);
          case _LabelKind.name:
            _handleLabelledName(value, i, lines, used, result, boxes);
        }
      }
    }
    return result;
  }

  void _handleLabelledEmail(
    String value,
    int index,
    List<String> lines,
    List<bool> used,
    _LabelledResult result,
  ) {
    final nextIndex = index + 1;
    final prevIndex = index - 1;
    final nextLine = nextIndex < lines.length && !used[nextIndex]
        ? lines[nextIndex]
        : null;
    final prevLine = prevIndex >= 0 && !used[prevIndex]
        ? lines[prevIndex]
        : null;

    final attempts = <(String, List<int>)>[];
    if (value.isNotEmpty) attempts.add((value, const []));
    if (nextLine != null) {
      attempts.add((
        value.isEmpty ? nextLine : '$value $nextLine',
        [nextIndex],
      ));
    }
    if (prevLine != null && _looksLikeEmailFragment(prevLine)) {
      if (value.isNotEmpty) {
        attempts.add(('$value $prevLine', [prevIndex]));
        if (nextLine != null) {
          attempts.add(('$value $prevLine $nextLine', [prevIndex, nextIndex]));
        }
      } else if (nextLine != null && _looksLikeEmailFragment(nextLine)) {
        attempts.add(('$nextLine $prevLine', [prevIndex, nextIndex]));
      }
    }
    for (final (text, consume) in attempts) {
      final email = _repairEmailValue(text);
      if (email == null) continue;
      result.emails.add(email);
      for (final lineIndex in consume) {
        used[lineIndex] = true;
      }
      return;
    }
  }

  void _handleLabelledPhone(
    String value,
    int index,
    List<String> lines,
    List<bool> used,
    _LabelledResult result,
  ) {
    var text = value;
    final consumed = <int>[];
    int digitCount(String input) => input.replaceAll(RegExp(r'\D'), '').length;

    if (digitCount(text) < 7) {
      final nextIndex = index + 1;
      if (nextIndex < lines.length &&
          !used[nextIndex] &&
          _looksLikePhoneFragment(lines[nextIndex])) {
        text = text.isEmpty ? lines[nextIndex] : '$text ${lines[nextIndex]}';
        consumed.add(nextIndex);
      }
    }
    if (digitCount(text) < 7) {
      final prevIndex = index - 1;
      if (prevIndex >= 0 &&
          !used[prevIndex] &&
          _looksLikePhoneFragment(lines[prevIndex])) {
        text = '$text ${lines[prevIndex]}';
        consumed.add(prevIndex);
      }
    }
    final phones = _phonesFromLabelledValue(text);
    if (phones.isEmpty) return;
    result.phones.addAll(phones);
    for (final lineIndex in consumed) {
      used[lineIndex] = true;
    }
  }

  void _handleLabelledName(
    String value,
    int index,
    List<String> lines,
    List<bool> used,
    _LabelledResult result,
    List<OcrLine> boxes,
  ) {
    var text = value;
    final consumed = <int>[];
    var cursor = index + 1;
    if (text.isEmpty &&
        cursor < lines.length &&
        !used[cursor] &&
        _nameFromLabelledValue(lines[cursor]) != null) {
      text = lines[cursor];
      consumed.add(cursor);
      cursor++;
    }
    // A two-word handwritten name can continue on the next line.
    if (text.isNotEmpty &&
        text.split(RegExp(r'\s+')).length == 1 &&
        cursor < lines.length &&
        !used[cursor] &&
        _isNameLine(lines[cursor])) {
      final combined = '$text ${lines[cursor]}';
      if (_nameFromLabelledValue(combined) != null) {
        text = combined;
        consumed.add(cursor);
      }
    }
    // The rest of the name can also sit in the next text box on the same
    // row ("Name!- mohil" + "dhoiyo"). Text boxes are not always returned
    // in reading order for a tilted handwritten line.
    if (text.isNotEmpty &&
        text.split(RegExp(r'\s+')).length < 4 &&
        index < boxes.length) {
      final base = boxes[index];
      var bestIndex = -1;
      var bestGap = double.infinity;
      for (var j = 0; j < lines.length; j++) {
        if (j == index || consumed.contains(j) || used[j]) continue;
        final other = boxes[j];
        final otherText = _trimLabelValue(lines[j]);
        if (otherText.isEmpty || !_isNameLine(otherText)) continue;
        if (other.left <= base.left) continue;
        final taller = math.max(base.height, other.height);
        final shorter = math.min(base.height, other.height);
        if (taller <= 0 || shorter < taller * 0.65) continue;
        final overlap =
            math.min(base.bottom, other.bottom) - math.max(base.top, other.top);
        if (overlap < shorter * 0.4) continue;
        final gap =
            math.max(base.left, other.left) - math.min(base.right, other.right);
        if (gap < -0.02 || gap > taller * 1.6) continue;
        if (gap < bestGap) {
          bestGap = gap;
          bestIndex = j;
        }
      }
      if (bestIndex >= 0) {
        final combined = '$text ${_trimLabelValue(lines[bestIndex])}';
        if (combined.split(RegExp(r'\s+')).length <= 5 &&
            _nameFromLabelledValue(combined) != null) {
          text = combined;
          consumed.add(bestIndex);
        }
      }
    }
    final name = _nameFromLabelledValue(text);
    if (name == null) return;
    result.names.add(name);
    for (final lineIndex in consumed) {
      used[lineIndex] = true;
    }
  }

  static bool _looksLikeEmailFragment(String line) {
    final text = line.trim();
    if (text.isEmpty) return false;
    if (text.contains('@')) return true;
    return RegExp(r'^\.?[A-Za-z0-9\-]+(\.[A-Za-z0-9\-]+)+$').hasMatch(text);
  }

  static bool _looksLikePhoneFragment(String line) {
    final text = line.trim();
    if (text.isEmpty) return false;
    if (!RegExp(r'^[\d\s().+\-OoIl|]+$').hasMatch(text)) return false;
    return text.replaceAll(RegExp(r'\D'), '').length >= 4;
  }

  static String _trimLabelValue(String value) {
    var text = value.trim();
    text = text.replaceAll(RegExp(r'^[\s:;\-\u2013\u2014!|=~.,]+'), '');
    text = text.replaceAll(RegExp(r'[\s:;\-\u2013\u2014!|=~.,]+$'), '');
    return text.trim();
  }

  String? _nameFromLabelledValue(String raw) {
    final text = _trimLabelValue(raw);
    if (text.isEmpty) return null;
    final words = text.split(RegExp(r'\s+'));
    final maxWords = math.min(words.length, 5);
    for (var count = maxWords; count >= 1; count--) {
      final candidate = words.take(count).join(' ');
      if (_isNameLine(candidate)) return _normalizeName(candidate);
    }
    return null;
  }

  static String _sanitizePhoneOcr(String raw) {
    final buffer = StringBuffer();
    for (var i = 0; i < raw.length; i++) {
      final ch = raw[i];
      if (ch == 'O' || ch == 'o') {
        buffer.write('0');
      } else if (ch == 'I' || ch == 'l' || ch == '|') {
        buffer.write('1');
      } else {
        buffer.write(ch);
      }
    }
    return buffer.toString();
  }

  List<String> _phonesFromLabelledValue(String raw) {
    final out = <String>[];
    final seen = <String>{};
    final sanitized = _sanitizePhoneOcr(raw);
    // Handwriting OCR often reads 0 as O and 1 as l. Try the cleaned text
    // first so a partial digit run is not matched as another country number.
    final variants = <String>[sanitized, if (sanitized != raw) raw];
    for (final variant in variants) {
      for (final match in _phoneCandidatePattern.allMatches(variant)) {
        final candidate = _parsePhone(
          match.group(0)!,
          isFax: false,
          hasLabel: true,
          isFront: true,
          order: 0,
        );
        if (candidate != null && seen.add(candidate.key)) {
          out.add(candidate.display);
        }
      }
      if (out.isNotEmpty) break;
    }
    if (out.isEmpty) {
      final digits = _sanitizePhoneOcr(raw).replaceAll(RegExp(r'\D'), '');
      if (digits.length >= 7 && digits.length <= 15) {
        final candidate = _parsePhone(
          digits,
          isFax: false,
          hasLabel: true,
          isFront: true,
          order: 0,
        );
        if (candidate != null) out.add(candidate.display);
      }
    }
    return out;
  }

  /// Builds an email from a handwritten value: removes spaces, repairs a
  /// lost dot and common OCR mistakes in the domain.
  static String? _repairEmailValue(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return null;
    text = text.replaceAll(RegExp(r'\(\s*at\s*\)', caseSensitive: false), '@');
    text = text.replaceAll('\u00a9', '@');
    final atIndex = text.indexOf('@');
    if (atIndex < 0) return null;
    final before = text.substring(0, atIndex);
    final beforeMatch = RegExp(r'[A-Za-z0-9._%+\-\s]*$').firstMatch(before);
    var local = (beforeMatch?.group(0) ?? before).trim();
    local = local.replaceAll(RegExp(r'\s+'), '');
    local = local.replaceAll(RegExp(r'^[^A-Za-z0-9]+'), '');
    local = local.replaceAll(RegExp(r'[._%+\-]+$'), '');
    final after = text.substring(atIndex + 1).trimLeft();
    final domainMatch = RegExp(r'^[A-Za-z0-9\-]+(?:\s*\.\s*[A-Za-z0-9\-]+)*')
        .firstMatch(after);
    if (local.isEmpty || domainMatch == null) return null;
    var domain = domainMatch.group(0)!.replaceAll(RegExp(r'\s+'), '');
    if (!domain.contains('.')) {
      final rest = after.substring(domainMatch.end).trimLeft();
      final tldMatch = RegExp(r'^[A-Za-z]{2,6}(?![A-Za-z])').firstMatch(rest);
      if (tldMatch != null) {
        domain = '$domain.${tldMatch.group(0)!.toLowerCase()}';
      }
    }
    final repaired = _repairDomain(domain);
    if (repaired == null) return null;
    return _cleanEmail('$local@$repaired');
  }

  static const List<String> _commonDomains = [
    'gmail.com',
    'googlemail.com',
    'yahoo.com',
    'yahoo.co.in',
    'ymail.com',
    'outlook.com',
    'hotmail.com',
    'live.com',
    'msn.com',
    'icloud.com',
    'me.com',
    'rediffmail.com',
    'protonmail.com',
    'proton.me',
    'zoho.com',
    'aol.com',
    'yandex.com',
    'mail.com',
    'gmx.com',
  ];

  static const List<String> _commonTlds = [
    'com',
    'net',
    'org',
    'in',
    'co',
    'info',
    'biz',
    'me',
    'io',
    'us',
    'uk',
    'ai',
    'app',
    'dev',
    'edu',
    'gov',
    'email',
    'site',
    'online',
    'store',
    'tech',
    'cloud',
  ];

  static String? _repairDomain(String rawDomain) {
    var domain = rawDomain.toLowerCase().replaceAll(RegExp(r'^\.+|\.+$'), '');
    if (domain.isEmpty) return null;
    for (final known in _commonDomains) {
      if (domain == known) return known;
      if (_editDistance(domain, known) <= 1) return known;
    }
    // Provider name with the dot lost: "gmailcom", "gmaicom".
    for (final known in _commonDomains) {
      final parts = known.split('.');
      final glued = '${parts.first}${parts.last}';
      if (domain == glued ||
          (domain.length >= 6 && _editDistance(domain, glued) <= 1)) {
        return known;
      }
    }
    final labels = domain.split('.');
    if (labels.length < 2) return null;
    var tld = labels.last;
    if (!_commonTlds.contains(tld)) {
      // "rn" is a very common OCR reading of "m" ("corn" for "com").
      final ocrTld = tld.replaceAll('rn', 'm');
      if (ocrTld != tld && _commonTlds.contains(ocrTld)) {
        labels[labels.length - 1] = ocrTld;
        tld = ocrTld;
      }
    }
    if (!_commonTlds.contains(tld)) {
      final fixed = _nearestWord(tld, _commonTlds, 1);
      if (fixed != null) {
        labels[labels.length - 1] = fixed;
        tld = fixed;
      }
    }
    if (!RegExp(r'^[a-z]{2,8}$').hasMatch(tld)) return null;
    for (final label in labels) {
      if (label.isEmpty || label.startsWith('-') || label.endsWith('-')) {
        return null;
      }
    }
    return labels.join('.');
  }

  static String? _nearestWord(
    String word,
    List<String> options,
    int maxDistance,
  ) {
    String? best;
    var bestDistance = maxDistance + 1;
    for (final option in options) {
      if ((option.length - word.length).abs() > maxDistance) continue;
      final distance = _editDistance(word, option);
      if (distance < bestDistance) {
        bestDistance = distance;
        best = option;
      }
    }
    return bestDistance <= maxDistance ? best : null;
  }

  static int _editDistance(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;
    var previous = List<int>.generate(b.length + 1, (index) => index);
    var current = List<int>.filled(b.length + 1, 0);
    for (var i = 1; i <= a.length; i++) {
      current[0] = i;
      for (var j = 1; j <= b.length; j++) {
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        final deletion = previous[j] + 1;
        final insertion = current[j - 1] + 1;
        final substitution = previous[j - 1] + cost;
        var best = deletion < insertion ? deletion : insertion;
        if (substitution < best) best = substitution;
        current[j] = best;
      }
      final swap = previous;
      previous = current;
      current = swap;
    }
    return previous[b.length];
  }

  // ---------------------------------------------------------------------------
  // Names
  // ---------------------------------------------------------------------------

  static const Set<String> _rejectWords = {
    // Company forms and business words.
    'ltd', 'limited', 'pvt', 'private', 'llp', 'inc', 'incorporated', 'corp',
    'corporation', 'co', 'company', 'enterprises', 'enterprise', 'technologies',
    'technology', 'techno', 'tech', 'solutions', 'solution', 'services',
    'service', 'systems', 'system', 'industries', 'industry', 'group',
    'holdings', 'holding', 'labs', 'laboratories', 'consulting', 'consultancy',
    'consultants', 'agency', 'associates', 'international', 'global', 'exports',
    'imports', 'trading', 'traders', 'ventures', 'foundation', 'trust',
    'society', 'academy', 'institute', 'university', 'college', 'school',
    'hospital', 'clinic', 'hotels', 'hotel', 'restaurant', 'studios', 'studio',
    'designs', 'media', 'infotech', 'software', 'motors', 'bank', 'finance',
    'insurance', 'realty', 'constructions', 'construction', 'builders',
    'engineering', 'electricals', 'electronics', 'marketing', 'communications',
    'telecom', 'logistics', 'pharma', 'foods', 'textiles', 'mills', 'stores',
    'store', 'mart', 'center', 'centre', 'infra', 'developers', 'properties',
    'overseas', 'network', 'networks', 'digital', 'creative', 'productions',
    'pictures', 'the', 'welcome', 'thank', 'thanks', 'hello',
    'follow', 'instagram', 'linkedin', 'twitter', 'facebook', 'youtube',
    'telegram', 'snapchat',
    // Job titles and card labels.
    'manager', 'director', 'ceo', 'cto', 'cfo', 'coo', 'cmo', 'founder',
    'cofounder', 'partner', 'proprietor', 'owner', 'president', 'vice', 'vp',
    'head', 'lead', 'leader', 'engineer', 'developer', 'designer',
    'consultant', 'specialist', 'executive', 'officer', 'sales', 'operations',
    'operation', 'accountant', 'accounts', 'advocate', 'architect', 'doctor',
    'professor', 'incharge', 'supervisor', 'technician', 'analyst', 'advisor',
    'adviser', 'representative', 'coordinator', 'assistant', 'trainee',
    'intern', 'student', 'chairman', 'managing', 'chief', 'general', 'deputy',
    'regional', 'national', 'zonal', 'branch', 'senior', 'junior', 'hr',
    'admin', 'administration', 'support', 'customer', 'care', 'reception',
    'front', 'desk', 'office', 'mobile', 'phone', 'tel', 'tele', 'fax',
    'email', 'mail', 'web', 'website', 'address', 'road', 'street', 'avenue',
    'ave', 'lane', 'nagar', 'colony', 'sector', 'phase', 'floor', 'building',
    'bldg', 'tower', 'plaza', 'complex', 'market', 'dist', 'district', 'state',
    'city', 'india', 'pin', 'zip', 'post', 'box', 'mumbai', 'delhi',
    'bangalore', 'bengaluru', 'chennai', 'kolkata', 'hyderabad', 'pune',
    'usa', 'uk', 'singapore', 'dubai', 'uae', 'www', 'http', 'https', 'com',
    'in', 'org', 'net', 'name', 'naam', 'fullname', 'person',
  };

  static const Set<String> _honorifics = {
    'dr',
    'prof',
    'mr',
    'mrs',
    'ms',
    'miss',
    'capt',
    'captain',
    'major',
    'adv',
    'er',
    'ca',
    'cs',
    'shri',
    'smt',
    'sri',
    'rev',
    'gen',
    'col',
    'lt',
    'mohd',
    'md',
  };

  static bool _isNameLine(String raw) {
    final text = _cleanLine(raw);
    if (text.length < 2 || text.length > 50) return false;
    if (RegExp(r'[0-9@/:|_=#$%^*<>~!?&()]').hasMatch(text)) return false;
    final lower = text.toLowerCase();
    if (lower.contains('http') ||
        lower.contains('www.') ||
        RegExp(r'\.(com|in|org|net|co|io|info|biz)\b').hasMatch(lower)) {
      return false;
    }
    if (text.endsWith(',') || text.endsWith(';') || text.endsWith('.')) {
      // "Dr. Rajesh" keeps the dot inside, not at the end.
      return false;
    }
    final words = text.split(RegExp(r'\s+'));
    if (words.isEmpty || words.length > 5) return false;
    for (var i = 0; i < words.length; i++) {
      final word = words[i];
      final letters = word.replaceAll(RegExp(r'[^A-Za-z]'), '');
      if (letters.isEmpty) return false;
      final key = letters.toLowerCase();
      if (i == 0 && _honorifics.contains(key)) continue;
      if (_rejectWords.contains(key)) return false;
    }
    return true;
  }

  _NameCandidate? _scoreNameLine(
    String raw,
    OcrLine line,
    double maxHeight, {
    required bool isFront,
    double? confidence,
    double penalty = 0,
  }) {
    final text = _cleanLine(raw);
    if (!_isNameLine(text)) return null;
    final words = text.split(RegExp(r'\s+'));
    var score = 0.0;

    final relativeHeight = maxHeight > 0 ? line.height / maxHeight : 0.5;
    score += relativeHeight * 3.0;

    final top = line.top.clamp(0.0, 1.0).toDouble();
    if (top <= 0.35) {
      score += 1.0;
    } else if (top <= 0.55) {
      score += 0.4;
    } else if (top <= 0.75) {
      score -= 0.2;
    } else {
      score -= 0.6;
    }

    if (line.left <= 0.4) score += 0.3;

    final wordCount = words.length;
    if (wordCount == 2 || wordCount == 3) {
      score += 1.0;
    } else if (wordCount == 1) {
      score -= 0.4;
    } else if (wordCount == 4) {
      score += 0.4;
    } else {
      score -= 0.5;
    }

    var upperStarts = 0;
    for (final word in words) {
      final letters = word.replaceAll(RegExp(r'[^A-Za-z]'), '');
      if (letters.isEmpty) continue;
      if (letters[0] == letters[0].toUpperCase()) upperStarts++;
    }
    if (upperStarts == words.length) score += 0.6;
    if (upperStarts < words.length) score -= 0.4;
    final isAllCaps =
        text == text.toUpperCase() && RegExp(r'[A-Z]').hasMatch(text);
    if (isAllCaps) score += 0.2;

    final firstKey = words.first
        .replaceAll(RegExp(r'[^A-Za-z]'), '')
        .toLowerCase();
    if (_honorifics.contains(firstKey)) score += 0.5;

    if (isFront) score += 0.2;
    if (confidence != null) score += (confidence.clamp(0.0, 1.0) - 0.5) * 0.6;

    return _NameCandidate(text: _normalizeName(text), score: score - penalty);
  }

  List<String> _extractNames(List<OcrPage> pages) {
    final candidates = <_NameCandidate>[];
    for (final page in pages) {
      final lines = _orderedLines(page);
      if (lines.isEmpty) continue;
      var maxHeight = 0.0;
      for (final line in lines) {
        if (line.height > maxHeight) maxHeight = line.height;
      }
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        final text = _cleanLine(line.text);
        if (text.isEmpty) continue;
        final single = _scoreNameLine(
          text,
          line,
          maxHeight,
          isFront: page.isFront,
          confidence: line.confidence,
        );
        if (single != null) candidates.add(single);

        // One name written on a single row but returned as separate boxes
        // ("mohil" + "dhoiyo"). Join neighbours from left to right.
        if (_isNameLine(text)) {
          for (var j = i + 1; j < lines.length; j++) {
            final other = lines[j];
            final otherText = _cleanLine(other.text);
            if (otherText.isEmpty || !_isNameLine(otherText)) continue;
            final totalWords =
                text.split(RegExp(r'\s+')).length +
                otherText.split(RegExp(r'\s+')).length;
            if (totalWords < 2 || totalWords > 4) continue;
            final taller = math.max(line.height, other.height);
            final shorter = math.min(line.height, other.height);
            if (taller <= 0 || shorter < taller * 0.65) continue;
            final overlap =
                math.min(line.bottom, other.bottom) -
                math.max(line.top, other.top);
            if (overlap < shorter * 0.4) continue;
            final gap =
                math.max(line.left, other.left) -
                math.min(line.right, other.right);
            if (gap > taller * 1.6) continue;
            final leftFirst = line.left <= other.left;
            final leftText = _cleanLine(leftFirst ? line.text : other.text);
            final rightText = _cleanLine(leftFirst ? other.text : line.text);
            final merged = OcrLine(
              text: '$leftText $rightText',
              left: math.min(line.left, other.left),
              right: math.max(line.right, other.right),
              top: math.min(line.top, other.top),
              bottom: math.max(line.bottom, other.bottom),
              confidence: line.confidence,
            );
            final joined = _scoreNameLine(
              '$leftText $rightText',
              merged,
              maxHeight,
              isFront: page.isFront,
              confidence: line.confidence,
              penalty: 0.05,
            );
            if (joined != null) candidates.add(joined);
          }
        }

        if (i + 1 >= lines.length) continue;
        final next = lines[i + 1];
        final nextText = _cleanLine(next.text);
        if (nextText.isEmpty) continue;
        if (!_isNameLine(text) || !_isNameLine(nextText)) continue;
        final singleWords = text.split(RegExp(r'\s+'));
        final nextWords = nextText.split(RegExp(r'\s+'));
        if (singleWords.length > 2 || nextWords.length > 2) continue;
        if (singleWords.length > 1 && nextWords.length > 1) continue;
        if (!_areAdjacentLines(line, next)) continue;
        final taller = math.max(line.height, next.height);
        final shorter = math.min(line.height, next.height);
        if (taller > 0 && shorter < taller * 0.75) continue;
        final totalWords = singleWords.length + nextWords.length;
        if (totalWords < 2 || totalWords > 4) continue;
        final averageHeight = (line.height + next.height) / 2;
        final mergedBox = OcrLine(
          text: '$text $nextText',
          left: math.min(line.left, next.left),
          right: math.max(line.right, next.right),
          top: line.top,
          bottom: line.top + averageHeight,
          confidence: line.confidence,
        );
        final joined = _scoreNameLine(
          '$text $nextText',
          mergedBox,
          maxHeight,
          isFront: page.isFront,
          confidence: line.confidence,
          penalty: 0.1,
        );
        if (joined != null) candidates.add(joined);
      }
    }
    candidates.sort((a, b) => b.score.compareTo(a.score));
    final result = <String>[];
    final seen = <String>{};
    for (final candidate in candidates) {
      if (candidate.score < 2.0) continue;
      if (seen.add(candidate.text.toLowerCase())) result.add(candidate.text);
      if (result.length >= 4) break;
    }
    return result;
  }

  /// Every word that appears in the recognized text, lower case letters only.
  static Set<String> _allOcrWords(List<OcrPage> pages) {
    final words = <String>{};
    for (final page in pages) {
      for (final text in _pageTexts(page)) {
        for (final match in RegExp(r'[A-Za-z]{2,}').allMatches(text)) {
          words.add(match.group(0)!.toLowerCase());
        }
        // Email local parts have no spaces: "mohitdholiya438".
        final lower = text.toLowerCase();
        if (lower.contains('@') || lower.contains('mail')) {
          for (final match in RegExp(r'[a-z]{4,}').allMatches(lower)) {
            words.add(match.group(0)!);
          }
        }
      }
    }
    return words;
  }

  /// Words that appear on a line with an email label or an "@". They are
  /// trusted as the correct spelling when a name word is one letter off.
  static Set<String> _emailContextWords(List<OcrPage> pages) {
    final words = <String>{};
    for (final page in pages) {
      for (final text in _pageTexts(page)) {
        final isEmailLine =
            text.contains('@') ||
            RegExp(r'[A-Za-z]{3,}\d').hasMatch(text) ||
            _findLabelHits(text).any((hit) => hit.kind == _LabelKind.email);
        if (!isEmailLine) continue;
        for (final match in RegExp(r'[A-Za-z]{2,}').allMatches(text)) {
          words.add(match.group(0)!.toLowerCase());
        }
      }
    }
    return words;
  }

  /// Repairs one OCR word if a safe candidate exists:
  /// 1. one missing letter at any place ("dhoiya" -> "dholiya");
  /// 2. only the last letter differs, and the candidate comes from an email
  ///    line ("mohil" -> "mohit").
  static String? _repairWord(
    String raw,
    Set<String> allWords,
    Set<String> trustedWords,
  ) {
    final lower = raw.toLowerCase();
    if (lower.length < 4) return null;
    String? mismatch;
    for (final word in allWords) {
      if (word == lower) continue;
      if (word.length == lower.length + 1 && _isDeletionOf(word, lower)) {
        return word;
      }
      if (!trustedWords.contains(word)) continue;
      if (word.length == lower.length &&
          word[word.length - 1] != lower[lower.length - 1] &&
          word.substring(0, lower.length - 1) ==
              lower.substring(0, lower.length - 1)) {
        mismatch ??= word;
        continue;
      }
      // Two-letter difference, e.g. "dhoiyo" -> "dholiya", is accepted only
      // for a long trusted word with the same start.
      if (lower.length >= 6 &&
          word.length >= lower.length &&
          word.length - lower.length <= 1 &&
          _commonPrefix(word, lower) >= 3 &&
          _editDistance(word, lower) <= 2) {
        mismatch ??= word;
      }
    }
    return mismatch;
  }

  static int _commonPrefix(String a, String b) {
    final n = math.min(a.length, b.length);
    var i = 0;
    while (i < n && a[i] == b[i]) {
      i++;
    }
    return i;
  }

  /// Replaces a name word that is one letter off when the full word is
  /// present elsewhere in the scanned text.
  static String _repairNameWords(
    String name,
    Set<String> ocrWords,
    Set<String> emailWords,
  ) {
    final trimmed = name.trim();
    if (trimmed.isEmpty || ocrWords.isEmpty) return name;
    final tokens = trimmed.split(RegExp(r'\s+'));
    final out = <String>[];
    for (final token in tokens) {
      final letters = token.replaceAll(RegExp(r'[^A-Za-z]'), '');
      final replacement = _repairWord(letters, ocrWords, emailWords);
      if (replacement != null) {
        out.add(replacement[0].toUpperCase() + replacement.substring(1));
      } else {
        out.add(token);
      }
    }
    final rebuilt = out.join(' ');
    return rebuilt == trimmed ? name : _normalizeName(rebuilt);
  }

  static const List<String> _commonEmailDomains = [
    'gmail.com',
    'yahoo.com',
    'outlook.com',
    'hotmail.com',
    'rediffmail.com',
    'icloud.com',
    'protonmail.com',
    'googlemail.com',
    'live.com',
    'ymail.com',
    'aol.com',
  ];

  /// Maps a badly read domain to a common one ("gmcilcor" -> "gmail.com").
  static String? _repairEmailDomain(String raw) {
    final letters = raw.toLowerCase().replaceAll(RegExp(r'[^a-z]'), '');
    if (letters.length < 5) return null;
    for (final domain in _commonEmailDomains) {
      final target = domain.replaceAll('.', '');
      if (letters == target) return domain;
      final maxDistance = target.length <= 6 ? 2 : 3;
      if ((letters.length - target.length).abs() > 2) continue;
      if (_editDistance(letters, target) <= maxDistance) return domain;
    }
    return null;
  }

  /// Builds the email of a handwritten note when the text boxes are split:
  /// the local part is the name without spaces plus the digits written next
  /// to the name, and the domain is the repaired domain line.
  String? _reconstructEmail(List<OcrPage> pages, List<String> names) {
    if (names.isEmpty) return null;
    // Only rebuild when the note really has an email label or an "@".
    var hasEmailCue = false;
    String? domain;
    for (final page in pages) {
      for (final text in _pageTexts(page)) {
        if (text.contains('@') ||
            _findLabelHits(text).any((hit) => hit.kind == _LabelKind.email)) {
          hasEmailCue = true;
        }
        for (final match in RegExp(r'@?[A-Za-z]{5,}').allMatches(text)) {
          final repaired = _repairEmailDomain(match.group(0)!);
          if (repaired != null) {
            domain ??= repaired;
          }
        }
      }
    }
    if (!hasEmailCue || domain == null) return null;

    final nameWords = <String>[
      for (final match in RegExp(
        r'[A-Za-z]{2,}',
      ).allMatches(names.first.toLowerCase()))
        match.group(0)!,
    ];
    if (nameWords.isEmpty) return null;
    final lastWord = nameWords.last;
    final allWords = <String>{..._allOcrWords(pages), ...nameWords};

    var digits = '';
    for (final page in pages) {
      for (final text in _pageTexts(page)) {
        for (final match in RegExp(
          r'([A-Za-z]{4,})(\d{1,6})',
        ).allMatches(text)) {
          final letters = match.group(1)!.toLowerCase();
          final repaired = _repairWord(letters, allWords, const {}) ?? letters;
          if (repaired == lastWord) {
            digits = match.group(2)!;
            break;
          }
        }
        if (digits.isNotEmpty) break;
      }
      if (digits.isNotEmpty) break;
    }
    final local = '${nameWords.join()}$digits';
    if (local.length < 3) return null;
    return _cleanEmail('$local@$domain');
  }

  /// True when deleting exactly one letter from [longer] gives [shorter].
  static bool _isDeletionOf(String longer, String shorter) {
    if (longer.length != shorter.length + 1) return false;
    var i = 0;
    var j = 0;
    var skipped = false;
    while (i < longer.length && j < shorter.length) {
      if (longer[i] == shorter[j]) {
        i++;
        j++;
      } else if (!skipped) {
        skipped = true;
        i++;
      } else {
        return false;
      }
    }
    return true;
  }

  static bool _areAdjacentLines(OcrLine a, OcrLine b) {
    final gap = b.top - a.bottom;
    if (gap < -0.06 || gap > 0.09) return false;
    final horizontalOverlap =
        math.min(a.right, b.right) - math.max(a.left, b.left);
    return horizontalOverlap > -0.15;
  }

  /// Title-cases names printed in capitals ("RAJESH KUMAR" -> "Rajesh Kumar").
  static String _normalizeName(String raw) {
    // "Asha K.rao" -> "Asha K. Rao".
    final text = _cleanLine(raw).replaceAllMapped(
      RegExp(r'\b([A-Za-z])\.([A-Za-z])(?=[A-Za-z])'),
      (m) => '${m[1]!.toUpperCase()}. ${m[2]!.toUpperCase()}',
    );
    if (text.isEmpty) return text;
    final letters = text.replaceAll(RegExp(r'[^A-Za-z]'), '');
    if (letters.isEmpty) return text;
    final isAllCaps = letters == letters.toUpperCase();
    final isAllLower = letters == letters.toLowerCase();
    // Handwritten names are often all lower case; printed ones often all caps.
    if (!isAllCaps && !isAllLower) {
      // One word missed its capital: "Asha rao".
      return text.replaceAllMapped(
        RegExp(r'(?<= )[a-z](?=[a-z]{2})'),
        (m) => m[0]!.toUpperCase(),
      );
    }
    final words = text.split(RegExp(r'\s+'));
    final converted = words
        .map((word) {
          final lettersOnly = word.replaceAll(RegExp(r'[^A-Za-z]'), '');
          if (lettersOnly.length <= 1) return word.toUpperCase();
          final firstLetter = word.indexOf(RegExp(r'[A-Za-z]'));
          if (firstLetter < 0) return word;
          return word.substring(0, firstLetter) +
              word[firstLetter].toUpperCase() +
              word.substring(firstLetter + 1).toLowerCase();
        })
        .join(' ');
    return converted;
  }

  // ---------------------------------------------------------------------------
  // vCard (QR code) parser
  // ---------------------------------------------------------------------------

  _VCardFields? _parseVCard(String raw) {
    if (!raw.toUpperCase().contains('BEGIN:VCARD')) return null;
    final unfolded = <String>[];
    final normalized = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    for (final line in normalized.split('\n')) {
      if ((line.startsWith(' ') || line.startsWith('\t')) &&
          unfolded.isNotEmpty) {
        unfolded[unfolded.length - 1] += line.substring(1);
      } else {
        unfolded.add(line);
      }
    }
    String? fullName;
    String? structuredName;
    final phones = <String>[];
    final emails = <String>[];
    String? organisation;
    String? title;
    final urls = <String>[];
    final addresses = <String>[];
    for (final line in unfolded) {
      final text = line.trim();
      if (text.isEmpty) continue;
      final colon = text.indexOf(':');
      if (colon < 0) continue;
      final rawKey = text.substring(0, colon);
      final value = text.substring(colon + 1).trim();
      var baseKey = rawKey.split(';').first.toUpperCase();
      if (baseKey.contains('.')) baseKey = baseKey.split('.').last;
      switch (baseKey) {
        case 'FN':
          fullName ??= _unescapeVCard(value);
        case 'N':
          structuredName ??= _nameFromStructured(value);
        case 'TEL':
          var number = value;
          if (number.toLowerCase().startsWith('tel:')) {
            number = number.substring(4);
          }
          number = number.split(';').first.trim();
          if (number.isNotEmpty && !rawKey.toUpperCase().contains('FAX')) {
            phones.add(number);
          }
        case 'EMAIL':
          final cleaned = value.replaceFirst(
            RegExp(r'^mailto:', caseSensitive: false),
            '',
          );
          emails.add(_unescapeVCard(cleaned));
        case 'ORG':
          organisation ??= _unescapeVCard(value.split(';').first);
        case 'TITLE':
          title ??= _unescapeVCard(value);
        case 'URL':
          urls.add(_unescapeVCard(value));
        case 'ADR':
          final address = value
              .split(';')
              .map(_unescapeVCard)
              .where((part) => part.isNotEmpty)
              .join(', ');
          if (address.isNotEmpty) addresses.add(address);
      }
    }
    final name = (fullName != null && fullName.trim().isNotEmpty)
        ? fullName.trim()
        : structuredName;
    if (name == null && phones.isEmpty && emails.isEmpty) return null;
    return _VCardFields(
      name: name == null ? null : _normalizeName(name),
      phones: phones,
      emails: emails,
      organisation: organisation,
      title: title,
      urls: urls,
      addresses: addresses,
    );
  }

  static String _nameFromStructured(String value) {
    final parts = value.split(';').map(_unescapeVCard).toList();
    while (parts.length < 5) {
      parts.add('');
    }
    // N: Last;First;Middle;Prefix;Suffix
    final pieces = <String>[
      parts[3].trim(),
      parts[1].trim(),
      parts[2].trim(),
      parts[0].trim(),
      parts[4].trim(),
    ].where((piece) => piece.isNotEmpty).toList();
    return pieces.join(' ');
  }

  static String _unescapeVCard(String value) {
    return value
        .replaceAll(r'\n', ' ')
        .replaceAll(r'\N', ' ')
        .replaceAll(r'\,', ',')
        .replaceAll(r'\;', ';')
        .replaceAll(r'\\', '\\')
        .trim();
  }
}

enum _LabelKind { name, email, phone }

class _LabelHit {
  const _LabelHit(this.kind, this.start, this.valueStart);

  final _LabelKind kind;
  final int start;
  final int valueStart;
}

class _LabelledResult {
  final List<String> names = [];
  final List<String> phones = [];
  final List<String> emails = [];
}

class _PhoneCandidate {
  const _PhoneCandidate({
    required this.display,
    required this.key,
    required this.score,
    required this.order,
    required this.isFax,
  });

  final bool isFax;
  final String display;
  final String key;
  final double score;
  final int order;
}

class _NameCandidate {
  const _NameCandidate({required this.text, required this.score});

  final String text;
  final double score;
}

class _VCardFields {
  const _VCardFields({
    this.name,
    this.phones = const [],
    this.emails = const [],
    this.organisation,
    this.title,
    this.urls = const [],
    this.addresses = const [],
  });

  final String? name;
  final List<String> phones;
  final List<String> emails;
  final String? organisation;
  final String? title;
  final List<String> urls;
  final List<String> addresses;
}

class _RankedList<T> {
  _RankedList(this._keyOf);

  final String Function(T value) _keyOf;
  final List<T> _items = [];
  final Set<String> _keys = {};

  List<T> get values => _items;

  void add(T value) {
    if (_keys.add(_keyOf(value))) _items.add(value);
  }
}
