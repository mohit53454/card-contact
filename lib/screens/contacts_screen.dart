import 'package:material_ui/material_ui.dart';

import '../data/contact_store.dart';
import '../models/contact.dart';
import '../theme.dart';
import 'bulk_upload_screen.dart';
import 'review_screen.dart';
import 'scan_flow_screen.dart';

/// Home screen: the local contact list and the + button that starts a scan.
class ContactsScreen extends StatefulWidget {
  const ContactsScreen({super.key, this.store});

  final ContactStore? store;

  @override
  State<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends State<ContactsScreen> {
  late final ContactStore _store;
  late final bool _ownsStore;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _ownsStore = widget.store == null;
    _store = widget.store ?? ContactStore();
    _store.load();
  }

  @override
  void dispose() {
    if (_ownsStore) _store.dispose();
    super.dispose();
  }

  Future<void> _scanCard() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => ScanFlowScreen(store: _store)),
    );
    if (saved == true && mounted) {
      _showMessage('Contact saved');
    }
  }

  Future<void> _bulkUpload() async {
    final count = await Navigator.of(context).push<Object?>(
      MaterialPageRoute(builder: (_) => BulkUploadScreen(store: _store)),
    );
    if (count is int && mounted) {
      _showMessage(count == 1 ? '1 contact saved' : '$count contacts saved');
    }
  }

  Future<void> _openContact(Contact contact) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ReviewScreen(store: _store, existing: contact),
      ),
    );
    if (saved == true && mounted) {
      _showMessage('Contact updated');
    }
  }

  Future<void> _deleteContact(Contact contact) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete contact?'),
        content: Text('Remove ${contact.name} from your list?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _store.remove(contact.id);
    } catch (_) {
      if (mounted) _showMessage('Could not delete the contact. Try again.');
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// Contacts that contain the search text in any field.
  List<Contact> _matching() {
    final query = _query.trim().toLowerCase();
    if (query.isEmpty) return _store.contacts;
    final digits = query.replaceAll(RegExp(r'[\s\-+]'), '');
    return [
      for (final c in _store.contacts)
        if ([
              c.name,
              ...c.companies,
              ...c.emails,
              ...c.titles,
              ...c.socials,
            ].any((value) => value.toLowerCase().contains(query)) ||
            (RegExp(r'^\d+$').hasMatch(digits) &&
                c.phones.any((p) => p.replaceAll(' ', '').contains(digits))))
          c,
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: _store,
          builder: (context, child) {
            if (!_store.loaded) {
              return const Center(child: CircularProgressIndicator());
            }
            final shown = _matching();
            return Column(
              children: [
                _Header(count: _store.contacts.length),
                if (_store.contacts.isEmpty)
                  const Expanded(child: _EmptyList())
                else ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                    child: TextField(
                      onChanged: (value) => setState(() => _query = value),
                      decoration: const InputDecoration(
                        hintText: 'Search contacts',
                        prefixIcon: Icon(Icons.search),
                      ),
                    ),
                  ),
                  Expanded(
                    child: shown.isEmpty
                        ? const Center(child: Text('No matching contacts'))
                        : ListView.builder(
                            padding: const EdgeInsets.fromLTRB(20, 4, 20, 184),
                            itemCount: shown.length,
                            itemBuilder: (context, index) {
                              final contact = shown[index];
                              return _ContactTile(
                                contact: contact,
                                onTap: () => _openContact(contact),
                                onDelete: () => _deleteContact(contact),
                              );
                            },
                          ),
                  ),
                ],
              ],
            );
          },
        ),
      ),
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          FloatingActionButton.extended(
            key: const ValueKey('bulk-upload'),
            heroTag: 'bulk-upload',
            onPressed: _bulkUpload,
            icon: const Icon(Icons.photo_library_outlined),
            label: const Text('Bulk upload'),
          ),
          const SizedBox(height: 12),
          FloatingActionButton.extended(
            key: const ValueKey('add-contact'),
            heroTag: 'add-contact',
            onPressed: _scanCard,
            icon: const Icon(Icons.add),
            label: const Text('Scan card'),
          ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
      child: Row(
        children: [
          // The empty list already shows the logo large.
          if (count > 0) ...[
            const BrandMark(size: 48),
            const SizedBox(width: 14),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Card Contacts', style: theme.textTheme.headlineSmall),
                Text(
                  count == 1 ? '1 contact' : '$count contacts',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyList extends StatelessWidget {
  const _EmptyList();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          children: [
            const BrandMark(size: 112),
            const SizedBox(height: 28),
            Text('No contacts yet', style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              'Scan a business card and its people are saved here. '
              'Everything stays on this phone.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ContactTile extends StatelessWidget {
  const _ContactTile({
    required this.contact,
    required this.onTap,
    required this.onDelete,
  });

  final Contact contact;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final subtitle = contact.companies.isNotEmpty
        ? contact.companies.join(', ')
        : (contact.emails.isNotEmpty ? contact.emails.first : '');
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 4, 14),
          child: Row(
            children: [
              ContactAvatar(initials: contact.initials, name: contact.name),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      contact.name.isEmpty ? 'No name' : contact.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                    if (subtitle.isNotEmpty)
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: muted,
                      ),
                    if (contact.phones.isNotEmpty)
                      Text(
                        contact.phones.length == 1
                            ? contact.phones.first
                            : '${contact.phones.first}\n'
                                  '+${contact.phones.length - 1} more',
                        style: muted,
                      ),
                  ],
                ),
              ),
              IconButton(
                onPressed: onDelete,
                icon: const Icon(Icons.delete_outline),
                color: theme.colorScheme.onSurfaceVariant,
                tooltip: 'Delete',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
