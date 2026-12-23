import 'dart:io';

import 'package:card_contacts/data/contact_store.dart';
import 'package:card_contacts/models/contact.dart';
import 'package:card_contacts/screens/bulk_upload_screen.dart';
import 'package:card_contacts/services/upload_plan.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Contact _contact(String id, String name, {List<String> phones = const []}) =>
    Contact(id: id, name: name, phones: phones, createdAt: DateTime(2026));

void main() {
  test('joins two photos of one person, whichever is picked first', () {
    final plan = planUpload(const [], [
      _contact('back', '', phones: ['+91 98765 43210', '+91 91234 56789']),
      _contact('front', 'Asha Rao', phones: ['+91 98765 43210']),
    ]);
    expect(plan.records.map((c) => c.id), ['front', 'back']);
    expect(plan.mergeInto, {'back': 'front'});
    expect(plan.contactCount, 1);
    expect(plan.unnamed, isEmpty);
  });

  test('leaves out a nameless card that matches nobody', () {
    final plan = planUpload(const [], [
      _contact('a', '', phones: ['+91 98765 43210']),
      _contact('b', '', phones: ['+91 98765 43210']),
    ]);
    expect(plan.records, isEmpty);
    expect(plan.unnamed, hasLength(2));
  });

  test('keeps a record separate when the user asked for that', () {
    final saved = [
      _contact('s', 'Asha Rao', phones: ['+91 98765 43210']),
    ];
    final incoming = [
      _contact('n', 'Asha Rao', phones: ['+91 98765 43210']),
    ];
    expect(planUpload(saved, incoming).duplicates, {'n': 's'});
    expect(planUpload(saved, incoming, keepSeparate: {'n'}).mergeInto, isEmpty);
  });

  test('never saves a contact with no number, email or handle', () {
    final plan = planUpload(const [], [_contact('a', 'Asha Rao')]);
    expect(plan.records, isEmpty);
    expect(plan.unreachable, hasLength(1));
  });

  test('rejects a name with nothing else, even if that name is saved', () {
    final saved = [
      _contact('s', 'Bolly Wood', phones: ['+91 98765 43210']),
    ];
    final plan = planUpload(saved, [_contact('n', 'Bolly Wood')]);
    expect(plan.records, isEmpty);
    expect(plan.unreachable, hasLength(1));
  });

  test('rejects a duplicate but keeps a new number for the same person', () {
    final saved = [
      _contact('s', 'Asha Rao', phones: ['+91 98765 43210']),
    ];
    final plan = planUpload(saved, [
      _contact('copy', 'Asha Rao', phones: ['098765 43210']),
      _contact('more', 'Asha Rao', phones: ['+91 91234 56789']),
    ]);
    expect(plan.duplicates, {'copy': 's'});
    expect(plan.mergeInto, {'more': 's'});
    expect(plan.records.map((c) => c.id), ['more']);
  });

  testWidgets('reads every chosen photo and saves them together', (
    tester,
  ) async {
    late Directory dir;
    late ContactStore store;
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('card_contacts_bulk');
      store = ContactStore(directory: dir);
      await store.load();
    });
    addTearDown(() => dir.deleteSync(recursive: true));

    const channel = MethodChannel('card_contacts/ocr');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'scanImage') return null;
      final path = (call.arguments as Map)['path'] as String;
      if (path == 'bad') throw PlatformException(code: 'SCAN_FAILED');
      final name = path == 'one' ? 'Asha Rao' : 'Vikram Shah';
      final phone = path == 'one' ? '+91 98765 43210' : '+91 91234 56789';
      return {
        'lines': [
          {'text': name, 'left': 0, 'top': 0, 'right': 400, 'bottom': 60},
          {'text': phone, 'left': 0, 'top': 100, 'right': 400, 'bottom': 130},
        ],
        'barcodes': <String>[],
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(
      MaterialApp(
        home: BulkUploadScreen(
          store: store,
          pickPhotos: () async => ['one', 'two', 'bad'],
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('choose-photos')));
    await tester.pumpAndSettle();

    expect(find.text('Asha Rao'), findsOneWidget);
    expect(find.text('Vikram Shah'), findsOneWidget);
    expect(find.text('Could not be read'), findsOneWidget);
    expect(find.text('Save 2 contacts'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('save-all')));
    await tester.pumpAndSettle();
    expect(find.text('Some cards are not complete'), findsOneWidget);
    await tester.runAsync(() async {
      await tester.tap(find.text('Save the rest'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();

    expect(
      store.contacts.map((c) => c.name),
      unorderedEquals(['Asha Rao', 'Vikram Shah']),
    );
  });
}
