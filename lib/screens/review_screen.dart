import 'package:material_ui/material_ui.dart';

import '../data/contact_store.dart';
import '../models/contact.dart';
import '../services/card_parser.dart';
import '../services/contact_merger.dart';
import '../theme.dart';

/// Shows the scanned values in editable fields, one section per person on the
/// card, before saving. Also used to edit a saved contact.
class ReviewScreen extends StatefulWidget {
  const ReviewScreen({
    super.key,
    required this.store,
    this.extracted,
    this.existing,
  });

  final ContactStore store;
  final ExtractedCard? extracted;
  final Contact? existing;

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

/// The editable state of one person. List fields hold one value per line.
class _Draft {
  _Draft(Contact c)
    : id = c.id,
      createdAt = c.createdAt,
      name = TextEditingController(text: c.name),
      phones = TextEditingController(text: c.phones.join('\n')),
      emails = TextEditingController(text: c.emails.join('\n')),
      titles = TextEditingController(text: c.titles.join('\n')),
      companies = TextEditingController(text: c.companies.join('\n')),
      websites = TextEditingController(text: c.websites.join('\n')),
      addresses = TextEditingController(text: c.addresses.join('\n')),
      socials = TextEditingController(text: c.socials.join('\n'));

  final String id;
  final DateTime createdAt;
  final TextEditingController name,
      phones,
      emails,
      titles,
      companies,
      websites,
      addresses,
      socials;
  bool include = true;
  bool merge = true;

  static List<String> _lines(TextEditingController c) => [
    for (final line in c.text.split('\n'))
      if (line.trim().isNotEmpty) line.trim(),
  ];

  Contact get contact => Contact(
    id: id,
    name: name.text.trim(),
    phones: _lines(phones),
    emails: _lines(emails),
    titles: _lines(titles),
    companies: _lines(companies),
    websites: _lines(websites),
    addresses: _lines(addresses),
    socials: _lines(socials),
    createdAt: createdAt,
  );

  void dispose() {
    for (final c in [
      name,
      phones,
      emails,
      titles,
      companies,
      websites,
      addresses,
      socials,
    ]) {
      c.dispose();
    }
  }
}

class _ReviewScreenState extends State<ReviewScreen> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final List<_Draft> _drafts;
  bool _saving = false;

  bool get _isEdit => widget.existing != null;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    if (existing != null) {
      _drafts = [_Draft(existing)];
      return;
    }
    final card = widget.extracted ?? const ExtractedCard();
    final people = card.people.isNotEmpty
        ? card.people
        : [
            ExtractedPerson(
              name: card.name ?? '',
              phones: card.phones,
              emails: card.emails,
            ),
          ];
    _drafts = [
      for (final person in people)
        _Draft(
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
        ),
    ];
  }

  @override
  void dispose() {
    for (final draft in _drafts) {
      draft.dispose();
    }
    super.dispose();
  }

  /// Gives one number its own person, for a card the scanner did not split.
  void _moveToNewPerson(_Draft from, String phone) {
    final source = from.contact;
    setState(() {
      from.phones.text = source.phones.where((p) => p != phone).join('\n');
      _drafts.add(
        _Draft(
          Contact(
            id: newContactId(),
            name: '',
            phones: [phone],
            companies: source.companies,
            websites: source.websites,
            addresses: source.addresses,
            createdAt: DateTime.now(),
          ),
        ),
      );
    });
  }

  Contact? _match(_Draft draft) =>
      _isEdit ? null : findSamePerson(widget.store.contacts, draft.contact);

  Future<void> _save() async {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final chosen = _drafts.where((d) => d.include).toList();
    if (chosen.isEmpty) return;
    setState(() => _saving = true);
    try {
      if (_isEdit) {
        await widget.store.update(chosen.first.contact);
      } else {
        await widget.store.saveAll(
          [for (final d in chosen) d.contact],
          mergeInto: {
            for (final d in chosen)
              if (d.merge)
                if (_match(d) case final match?) d.id: match.id,
          },
        );
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save the contact. Try again.')),
      );
    }
  }

  Widget _field(
    TextEditingController controller,
    String label,
    IconData icon, {
    Key? key,
    TextInputType? keyboard,
    bool list = true,
    FormFieldValidator<String>? validator,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        key: key,
        controller: controller,
        keyboardType: keyboard ?? (list ? TextInputType.multiline : null),
        textCapitalization: list
            ? TextCapitalization.none
            : TextCapitalization.words,
        minLines: 1,
        maxLines: list ? null : 1,
        onChanged: (_) => setState(() {}),
        validator: validator,
        decoration: InputDecoration(
          labelText: label,
          prefixIcon: Icon(icon, size: 20),
        ),
      ),
    );
  }

  List<Widget> _person(int index) {
    final draft = _drafts[index];
    final match = _match(draft);
    final several = _drafts.length > 1;
    // Only the first section gets the plain keys.
    Key key(String name) => ValueKey(index == 0 ? name : '$name-$index');
    final names = <String>[
      if (!several)
        for (final name in widget.extracted?.names ?? const <String>[])
          if (name.toLowerCase() != draft.name.text.trim().toLowerCase()) name,
    ];
    return [
      if (several)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('Person ${index + 1} of ${_drafts.length}'),
          value: draft.include,
          onChanged: (value) => setState(() => draft.include = value ?? true),
        ),
      if (draft.include) ...[
        if (match != null)
          SwitchListTile(
            key: key('merge-switch'),
            contentPadding: EdgeInsets.zero,
            title: Text('Add to ${match.name} (already saved)'),
            subtitle: const Text('Turn off to save as a separate person'),
            value: draft.merge,
            onChanged: (value) => setState(() => draft.merge = value),
          ),
        _field(
          draft.name,
          'Name',
          Icons.person_outline,
          key: key('name-field'),
          list: false,
          validator: (value) =>
              draft.include && (value == null || value.trim().isEmpty)
              ? 'Enter a name'
              : null,
        ),
        if (names.isNotEmpty)
          Wrap(
            spacing: 8,
            children: [
              for (final name in names)
                ActionChip(
                  label: Text(name),
                  onPressed: () => setState(() => draft.name.text = name),
                ),
            ],
          ),
        _field(
          draft.phones,
          'Phone numbers (one per line)',
          Icons.phone_outlined,
          key: key('phone-field'),
        ),
        if (!_isEdit && draft.contact.phones.length > 1)
          Wrap(
            spacing: 8,
            children: [
              for (final phone in draft.contact.phones)
                ActionChip(
                  avatar: const Icon(Icons.person_add_alt, size: 18),
                  label: Text('$phone is another person'),
                  onPressed: () => _moveToNewPerson(draft, phone),
                ),
            ],
          ),
        _field(
          draft.emails,
          'Emails',
          Icons.email_outlined,
          key: key('email-field'),
          keyboard: TextInputType.emailAddress,
        ),
        _field(draft.companies, 'Company', Icons.business_outlined),
        _field(draft.titles, 'Job title', Icons.badge_outlined),
        _field(draft.websites, 'Website', Icons.language),
        _field(draft.socials, 'Social handles', Icons.alternate_email),
        _field(draft.addresses, 'Address', Icons.place_outlined),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final rawText = widget.extracted?.rawText.trim() ?? '';
    return Scaffold(
      appBar: AppBar(
        title: Text(_isEdit ? 'Edit contact' : 'Check the details'),
      ),
      body: SafeArea(
        child: Form(
          key: _formKey,
          // A Column keeps off-screen fields alive, so all are validated.
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < _drafts.length; i++)
                  Card(
                    margin: const EdgeInsets.only(bottom: 16),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 16, 14, 4),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Center(
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 12),
                              child: ContactAvatar(
                                initials: _drafts[i].contact.initials,
                                name: _drafts[i].contact.name,
                                radius: 30,
                              ),
                            ),
                          ),
                          ..._person(i),
                        ],
                      ),
                    ),
                  ),
                if (rawText.isNotEmpty)
                  ExpansionTile(
                    title: const Text('Scanned text'),
                    children: [SelectableText(rawText)],
                  ),
                const SizedBox(height: 16),
                FilledButton.icon(
                  key: const ValueKey('save-contact'),
                  onPressed: _saving ? null : _save,
                  icon: const Icon(Icons.check),
                  label: Text(_isEdit ? 'Save changes' : 'Save'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
