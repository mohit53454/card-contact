import 'package:card_contacts/models/contact.dart';
import 'package:card_contacts/services/card_sides.dart';
import 'package:flutter_test/flutter_test.dart';

Side _side(
  String name,
  String text, {
  List<String> phones = const [],
  List<String> emails = const [],
}) => Side([
  Contact(
    id: name + text,
    name: name,
    phones: phones,
    emails: emails,
    createdAt: DateTime(2026),
  ),
], text);

void main() {
  final front = _side(
    'Buzz Your Hub',
    'BUZZ YOUR HUB\nbuzzyourhub@gmail.com',
    emails: ['buzzyourhub@gmail.com'],
  );
  final back = _side(
    'Mohit Dholiya',
    'Mohit Dholiya\nFounder, Buzz Your Hub\n+91 98765 43210',
    phones: ['+91 98765 43210'],
  );

  test('joins a business front to the owner on the back, in any order', () {
    for (final sides in [
      [front, back],
      [back, front],
    ]) {
      final linked = linkSides(sides);
      final owner = linked.people.expand((p) => p).single;
      expect(owner.name, 'Mohit Dholiya');
      expect(owner.phones, ['+91 98765 43210']);
      expect(owner.emails, ['buzzyourhub@gmail.com']);
      expect(owner.companies, ['Buzz Your Hub']);
      expect(linked.joinedTo, hasLength(1));
    }
  });

  test('matches the business name through the email address', () {
    final linked = linkSides([
      _side(
        'Buzz Your Hub',
        'Buzz Your Hub\nhello@example.in',
        emails: ['hello@example.in'],
      ),
      _side('Asha Rao', 'Asha Rao\nwww.buzzyourhub.com'),
    ]);
    expect(linked.people.expand((p) => p).single.name, 'Asha Rao');
  });

  test('keeps two people of one business separate', () {
    final linked = linkSides([
      _side('Asha Rao', 'Asha Rao\nBuzz Your Hub', phones: ['9876543210']),
      _side('Vikram Shah', 'Vikram Shah\nBuzz Your Hub', phones: ['9123456789']),
    ]);
    expect(linked.joinedTo, isEmpty);
  });

  test('never gives one person the number of another', () {
    final linked = linkSides([
      _side(
        'Buzz Your Hub',
        'Buzz Your Hub\nhello@buzz.example',
        phones: ['9876543210', '9123456789'],
        emails: ['hello@buzz.example'],
      ),
      _side('Asha Rao', 'Asha Rao\nBuzz Your Hub', phones: ['9876543210']),
      _side('Vikram Shah', 'Vikram Shah\nBuzz Your Hub', phones: ['9123456789']),
    ]);
    final people = linked.people.expand((p) => p).toList();
    expect(people.map((c) => c.phones), [
      ['9876543210'],
      ['9123456789'],
    ]);
    expect(people.every((c) => c.emails.contains('hello@buzz.example')), isTrue);
  });

  test('does not guess whose number is whose', () {
    final linked = linkSides([
      _side(
        'Buzz Your Hub',
        'Buzz Your Hub',
        phones: ['9876543210', '9123456789'],
      ),
      _side('Asha Rao', 'Asha Rao\nBuzz Your Hub'),
      _side('Vikram Shah', 'Vikram Shah\nBuzz Your Hub'),
    ]);
    expect(linked.people.expand((p) => p).expand((c) => c.phones), isEmpty);
  });

  test('does not join unrelated photos', () {
    final linked = linkSides([
      _side('Bollywood', 'BOLLYWOOD'),
      back,
    ]);
    expect(linked.joinedTo, isEmpty);
  });
}
