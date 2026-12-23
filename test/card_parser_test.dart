import 'package:card_contacts/services/card_parser.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phone_numbers_parser/phone_numbers_parser.dart';

OcrLine line(
  String text, {
  double top = 0.5,
  double height = 0.04,
  double left = 0.08,
  double right = 0.75,
  double? confidence,
}) {
  return OcrLine(
    text: text,
    left: left,
    top: top,
    right: right,
    bottom: top + height,
    confidence: confidence,
  );
}

String digitsOf(String value) => value.replaceAll(RegExp(r'\D'), '');

const india = CardParser(defaultCountry: IsoCode.IN);

void main() {
  test('reads name, phone and email from a clean front side', () {
    final front = OcrPage(
      isFront: true,
      lines: [
        line('NOVA LABS', top: 0.06, height: 0.05),
        line('Ananya Sharma', top: 0.22, height: 0.11, confidence: 0.95),
        line('Business Development Manager', top: 0.36, height: 0.045),
        line('Tel: +91 98765 43210', top: 0.62, height: 0.04),
        line('Email: ananya.sharma@novalabs.in', top: 0.72, height: 0.04),
        line('www.novalabs.in', top: 0.82, height: 0.035),
      ],
    );

    final card = india.parse([front]);

    expect(card.name, 'Ananya Sharma');
    expect(digitsOf(card.phone!), '919876543210');
    expect(card.email, 'ananya.sharma@novalabs.in');
    expect(card.names, isNot(contains('NOVA LABS')));
    expect(card.names, isNot(contains('Business Development Manager')));
  });

  test('joins a name that is split over two lines and title-cases it', () {
    final front = OcrPage(
      isFront: true,
      lines: [
        line('RAJESH', top: 0.20, height: 0.11, confidence: 0.9),
        line('KUMAR', top: 0.32, height: 0.11, confidence: 0.9),
        line('Sales Head', top: 0.48, height: 0.045),
        line('Tel: +91 98111 22233', top: 0.70, height: 0.04),
      ],
    );

    final card = india.parse([front]);

    expect(card.name, 'Rajesh Kumar');
  });

  test('keeps an honorific and title-cases an all-caps name', () {
    final front = OcrPage(
      isFront: true,
      lines: [
        line('DR. RAJESH KUMAR', top: 0.22, height: 0.11),
        line('Chief Medical Officer', top: 0.40, height: 0.045),
        line('City Care Hospital', top: 0.50, height: 0.045),
      ],
    );

    final card = india.parse([front]);

    expect(card.name, 'Dr. Rajesh Kumar');
  });

  test('ranks a mobile number above office and fax numbers', () {
    final front = OcrPage(
      isFront: true,
      lines: [
        line('Ananya Sharma', top: 0.20, height: 0.11),
        line('Fax: +91 22 2654 3299', top: 0.52, height: 0.04),
        line('Office: +91 22 2654 3210', top: 0.60, height: 0.04),
        line('Mob: +91 98765 43210', top: 0.68, height: 0.04),
      ],
    );

    final card = india.parse([front]);

    expect(digitsOf(card.phones.first), '919876543210');
    expect(card.phones.map(digitsOf), contains('912226543210'));
    expect(digitsOf(card.phones.first), isNot('912226543299'));
  });

  test('joins a phone number that is split over two lines', () {
    final front = OcrPage(
      isFront: true,
      lines: [
        line('Ananya Sharma', top: 0.20, height: 0.11),
        line('Tel: 022 2654', top: 0.60, height: 0.04),
        line('3210', top: 0.66, height: 0.04),
      ],
    );

    final card = india.parse([front]);

    expect(digitsOf(card.phone!), '912226543210');
  });

  test('joins an email address that is split over two lines', () {
    final front = OcrPage(
      isFront: true,
      lines: [
        line('Ananya Sharma', top: 0.20, height: 0.11),
        line('Email: ananya.sharma@', top: 0.60, height: 0.04),
        line('novalabs.in', top: 0.66, height: 0.04),
      ],
    );

    final card = india.parse([front]);

    expect(card.email, 'ananya.sharma@novalabs.in');
  });

  test('repairs spaces around @ and dots in an email address', () {
    final front = OcrPage(
      isFront: true,
      lines: [
        line('Ananya Sharma', top: 0.20, height: 0.11),
        line('Email : Ananya.S @ Gmail . com', top: 0.60, height: 0.04),
      ],
    );

    final card = india.parse([front]);

    expect(card.email, 'ananya.s@gmail.com');
  });

  test('does not invent a name from company-only text', () {
    final front = OcrPage(
      isFront: true,
      lines: [
        line('ACME TECHNOLOGIES PVT LTD', top: 0.10, height: 0.06),
        line('ISO 9001:2015 Certified', top: 0.50, height: 0.04),
        line('www.acmetech.in', top: 0.80, height: 0.04),
      ],
    );

    final card = india.parse([front]);

    expect(card.names, isEmpty);
    expect(card.rawText, contains('ACME TECHNOLOGIES'));
  });

  test('merges front and back sides and removes duplicates', () {
    final front = OcrPage(
      isFront: true,
      lines: [
        line('Ananya Sharma', top: 0.20, height: 0.11),
        line('Business Development Manager', top: 0.36, height: 0.045),
        line('Tel: +91 98765 43210', top: 0.62, height: 0.04),
        line('Email: ananya.sharma@novalabs.in', top: 0.72, height: 0.04),
      ],
    );
    final back = OcrPage(
      isFront: false,
      lines: [
        line('NOVA LABS', top: 0.10, height: 0.06),
        line('Tel: +91 98765 43210', top: 0.50, height: 0.04),
        line('Email: ananya.sharma@novalabs.in', top: 0.60, height: 0.04),
        line('Address: 4th Floor, Tower B, Pune 411001', top: 0.70, height: 0.035),
      ],
    );

    final card = india.parse([front, back]);

    expect(card.name, 'Ananya Sharma');
    expect(card.phones, hasLength(1));
    expect(card.emails, hasLength(1));
    expect(card.rawText, contains('NOVA LABS'));
  });

  test('uses a vCard QR code as exact data', () {
    final front = OcrPage(
      isFront: true,
      lines: [
        line('Ananya Sharma', top: 0.20, height: 0.11),
        line('Tel: +91 98765 43210', top: 0.62, height: 0.04),
      ],
    );
    final back = OcrPage(
      isFront: false,
      lines: const [],
      barcodes: const [
        'BEGIN:VCARD\n'
            'VERSION:3.0\n'
            'N:Doe;John;;;\n'
            'FN:John Doe\n'
            'TEL;TYPE=CELL:+1-415-234-5678\n'
            'EMAIL:john.doe@example.com\n'
            'END:VCARD',
      ],
    );

    final card = india.parse([front, back]);

    expect(card.name, 'John Doe');
    expect(digitsOf(card.phone!), '14152345678');
    expect(card.email, 'john.doe@example.com');
    expect(card.phones.map(digitsOf), contains('919876543210'));
  });

  test('keeps alternative name options for the review screen', () {
    final front = OcrPage(
      isFront: true,
      lines: [
        line('Ananya Sharma', top: 0.20, height: 0.11, confidence: 0.9),
        line('Ananya S Sharma', top: 0.35, height: 0.08, confidence: 0.8),
        line('Business Development Manager', top: 0.46, height: 0.045),
      ],
    );

    final card = india.parse([front]);

    expect(card.name, 'Ananya Sharma');
    expect(card.names, contains('Ananya S Sharma'));
  });

  test('ignores pin and postal codes as phone numbers', () {
    final front = OcrPage(
      isFront: true,
      lines: [
        line('Ananya Sharma', top: 0.20, height: 0.11),
        line('Address: 221B Baker Street', top: 0.40, height: 0.04),
        line('PIN: 411001', top: 0.48, height: 0.04),
        line('Tel: +91 98765 43210', top: 0.62, height: 0.04),
      ],
    );

    final card = india.parse([front]);

    expect(card.phones, hasLength(1));
    expect(digitsOf(card.phone!), '919876543210');
  });

  group('handwritten note with labels and uneven placement', () {
    test('reads the note when lines come in reading order', () {
      final page = OcrPage(
        isFront: true,
        lines: [
          line('Name:- mohit dholiya', top: 0.30, height: 0.08, confidence: 0.8),
          line('email:- mohit dholiya438', top: 0.42, height: 0.07, confidence: 0.8),
          line('@gmailcom', top: 0.47, height: 0.06, confidence: 0.7),
          line('Phone Num:-', top: 0.58, height: 0.07, confidence: 0.8),
          line('9000000600', top: 0.62, height: 0.07, confidence: 0.9),
        ],
      );

      final card = india.parse([page]);

      expect(card.name, 'Mohit Dholiya');
      expect(card.email, 'mohitdholiya438@gmail.com');
      expect(digitsOf(card.phone!), '919000000600');
    });

    test('reads the note when the email value sorts before its label', () {
      final page = OcrPage(
        isFront: true,
        lines: [
          line('Name:- mohit dholiya', top: 0.30, height: 0.08),
          line('@gmailcom', top: 0.41, height: 0.06),
          line('email:- mohit dholiya438', top: 0.42, height: 0.07),
          line('Phone Num:-', top: 0.58, height: 0.07),
          line('9000000600', top: 0.62, height: 0.07),
        ],
      );

      final card = india.parse([page]);

      expect(card.name, 'Mohit Dholiya');
      expect(card.email, 'mohitdholiya438@gmail.com');
      expect(digitsOf(card.phone!), '919000000600');
    });

    test('reads the note when OCR puts the whole email on one line', () {
      final page = OcrPage(
        isFront: true,
        lines: [
          line('Name: mohit dholiya', top: 0.30, height: 0.08),
          line('email: mohit dholiya438 @gmaicom', top: 0.42, height: 0.07),
          line('Phone: 9000000600', top: 0.58, height: 0.07),
        ],
      );

      final card = india.parse([page]);

      expect(card.name, 'Mohit Dholiya');
      expect(card.email, 'mohitdholiya438@gmail.com');
      expect(digitsOf(card.phone!), '919000000600');
    });

    test('reads a name label when OCR drops the colon and dash', () {
      final page = OcrPage(
        isFront: true,
        lines: [
          line('TRISTAN DA CUNHA', top: 0.78, height: 0.04),
          line('Name mohit dholu ya', top: 0.35, height: 0.07),
          line('Phone Num', top: 0.60, height: 0.07),
        ],
      );

      final card = india.parse([page]);

      expect(card.name, 'Mohit Dholu Ya');
    });

    test('reads labels with a wrong letter and an apostrophe from OCR', () {
      final page = OcrPage(
        isFront: true,
        lines: [
          line('GAPE VERUN', top: 0.05, height: 0.04),
          line("Nqme' mohit dholiya", top: 0.35, height: 0.07),
          line("emal'- mohit dholiyass", top: 0.48, height: 0.07),
          line('gmloy', top: 0.56, height: 0.05),
          line('Phone Num', top: 0.65, height: 0.07),
          line('Uta674 l600', top: 0.72, height: 0.07),
        ],
      );

      final card = india.parse([page]);

      expect(card.name, 'Mohit Dholiya');
    });

    test('repairs a name word that lost one letter using the email line', () {
      final page = OcrPage(
        isFront: true,
        lines: [
          line('Name mohit dhoiya', top: 0.35, height: 0.07),
          line("emal'- mohit dholiya438", top: 0.48, height: 0.07),
        ],
      );

      final card = india.parse([page]);

      expect(card.name, 'Mohit Dholiya');
    });

    test('builds the email and name from split handwriting boxes', () {
      final page = OcrPage(
        isFront: true,
        lines: [
          line('Name!- mohil', top: 0.32, height: 0.06, left: 0.30, right: 0.62),
          line('dholiya', top: 0.32, height: 0.06, left: 0.66, right: 0.86),
          line('dhoiya438', top: 0.40, height: 0.055, left: 0.64, right: 0.86),
          line('gmcilcor', top: 0.44, height: 0.055, left: 0.62, right: 0.82),
          line('emcul.-mohit.', top: 0.50, height: 0.065, left: 0.30, right: 0.65),
          line('PhoneNam!', top: 0.57, height: 0.06, left: 0.38, right: 0.62),
          line('9000000600', top: 0.57, height: 0.06, left: 0.62, right: 0.86),
        ],
      );

      final card = india.parse([page]);

      expect(card.name, 'Mohit Dholiya');
      expect(card.email, 'mohitdholiya438@gmail.com');
      expect(digitsOf(card.phone!), '919000000600');
    });

    test('reads the handwritten note from the PP-OCR text boxes', () {
      final page = OcrPage(
        isFront: true,
        lines: [
          line('ALOERIA', top: 0.02, height: 0.04, left: 0.65, right: 0.85),
          line('LIBYA', top: 0.04, height: 0.04, left: 0.90, right: 0.98),
          line('dhoiyo', top: 0.31, height: 0.05, left: 0.64, right: 0.83),
          line('Name!- mohil', top: 0.33, height: 0.05, left: 0.30, right: 0.60),
          line('dholiya438', top: 0.42, height: 0.05, left: 0.64, right: 0.86),
          line('gmcilton', top: 0.45, height: 0.05, left: 0.62, right: 0.82),
          line('emcul.-mohit', top: 0.51, height: 0.07, left: 0.30, right: 0.65),
          line('9000000600', top: 0.58, height: 0.06, left: 0.62, right: 0.86),
          line('phoneNam!', top: 0.59, height: 0.05, left: 0.36, right: 0.60),
        ],
      );

      final card = india.parse([page]);

      expect(card.name, 'Mohit Dholiya');
      expect(card.email, 'mohitdholiya438@gmail.com');
      expect(digitsOf(card.phone!), '919000000600');
    });

    test('repairs letter O inside a handwritten number', () {
      final page = OcrPage(
        isFront: true,
        lines: [
          line('Name:- mohit dholiya', top: 0.30, height: 0.08),
          line('Phone Num:- 90000006O0', top: 0.58, height: 0.07),
        ],
      );

      final card = india.parse([page]);

      expect(digitsOf(card.phone!), '919000000600');
    });

    test('reads a value that sits on the line below its label', () {
      final page = OcrPage(
        isFront: true,
        lines: [
          line('Name', top: 0.20, height: 0.06),
          line('Aisha Khan', top: 0.28, height: 0.08),
          line('Phone No.', top: 0.55, height: 0.05),
          line('+91 99887 76655', top: 0.62, height: 0.06),
        ],
      );

      final card = india.parse([page]);

      expect(card.name, 'Aisha Khan');
      expect(digitsOf(card.phone!), '919988776655');
    });

    test('repairs a garbled email ending from OCR', () {
      final page = OcrPage(
        isFront: true,
        lines: [
          line('Name: Rahul Verma', top: 0.20, height: 0.10),
          line('Email: rahul.verma@gmail.corn', top: 0.45, height: 0.05),
        ],
      );

      final card = india.parse([page]);

      expect(card.name, 'Rahul Verma');
      expect(card.email, 'rahul.verma@gmail.com');
    });

    test('does not take GST or invoice numbers as phone numbers', () {
      final page = OcrPage(
        isFront: true,
        lines: [
          line('Name: Rahul Verma', top: 0.20, height: 0.10),
          line('GST Number: 27ABCDE1234F1Z5', top: 0.40, height: 0.04),
          line('Invoice No: 9876543210', top: 0.50, height: 0.04),
          line('Phone: +91 99887 76655', top: 0.62, height: 0.05),
        ],
      );

      final card = india.parse([page]);

      expect(card.phones, hasLength(1));
      expect(digitsOf(card.phone!), '919988776655');
    });
  });

  test('gives each name on a number line only its own number', () {
    OcrLine at(String text, double top) => OcrLine(
      text: text,
      left: 0.1,
      top: top,
      right: 0.8,
      bottom: top + 0.06,
    );
    final card = const CardParser().parse([
      OcrPage(
        isFront: true,
        lines: [
          at('BUZZ YOUR HUB', 0.05),
          at('Rahul: +91 98765 43210', 0.3),
          at('Amit: +91 91234 56789', 0.45),
          at('hello@buzzyourhub.in', 0.7),
        ],
      ),
    ]);
    expect(card.people.map((p) => p.name), ['Rahul', 'Amit']);
    expect(card.people[0].phones, hasLength(1));
    expect(card.people[1].phones, hasLength(1));
    expect(card.people[0].phones, isNot(card.people[1].phones));
    expect(card.people.every((p) => p.emails.isNotEmpty), isTrue);
  });
}
