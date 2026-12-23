import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../data/contact_store.dart';
import '../models/contact.dart';
import '../services/card_parser.dart';
import '../services/ocr_service.dart';
import '../services/region.dart';
import '../services/upload_plan.dart';
import 'review_screen.dart';

/// Lets the user pick many card photos. Returns their file paths.
typedef PickPhotos = Future<List<String>> Function();

Future<List<String>> _pickFromGallery() async {
  final files = await ImagePicker().pickMultiImage(
    maxWidth: 2400,
    maxHeight: 2400,
    imageQuality: 92,
  );
  return [for (final file in files) file.path];
}

/// One chosen photo and what was read from it.
class _Item {
  _Item(this.path);

  final String path;

  /// Photo of the other side, when the user joined the two.
  String? backPath;

  /// What the reader saw, one page per side.
  List<OcrPage> pages = const [];
  bool edited = false;
  bool waiting = true;
  bool failed = false;
  ExtractedCard? card;
  List<Contact> people = const [];
  Set<String> keepSeparate = const {};
}

/// Reads many card photos one after another, lets the user check them in one
/// list and saves them together. Pops with the number of contacts saved.
class BulkUploadScreen extends StatefulWidget {
  const BulkUploadScreen({
    super.key,
    required this.store,
    this.pickPhotos = _pickFromGallery,
  });

  final ContactStore store;
  final PickPhotos pickPhotos;

  @override
  State<BulkUploadScreen> createState() => _BulkUploadScreenState();
}

class _BulkUploadScreenState extends State<BulkUploadScreen> {
  final CardScanner _scanner = CardScanner();
  final List<_Item> _items = [];
  bool _reading = false;
  bool _picking = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _scanner.warmUp();
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _choose() async {
    if (_picking) return;
    _picking = true;
    try {
      final paths = await widget.pickPhotos();
      if (!mounted || paths.isEmpty) return;
      setState(() => _items.addAll(paths.map(_Item.new)));
      await _readWaiting();
    } catch (_) {
      _showMessage('Could not open the gallery.');
    } finally {
      _picking = false;
    }
  }

  /// Reads the photos one at a time, to keep memory use low.
  Future<void> _readWaiting() async {
    if (_reading) return;
    setState(() => _reading = true);
    final parser = CardParser(defaultCountry: deviceIsoCountry());
    while (mounted) {
      final next = _items.where((i) => i.waiting).firstOrNull;
      if (next == null) break;
      try {
        final page = await _scanner.scan(next.path, isFront: true);
        next.pages = [page];
        final card = parser.parse(next.pages);
        if (card.isEmpty && card.rawText.trim().isEmpty) {
          next.failed = true;
        } else {
          next.card = card;
          next.people = contactsFromCard(card);
        }
      } catch (_) {
        next.failed = true;
      }
      next.waiting = false;
      if (mounted) setState(() {});
    }
    if (mounted) setState(() => _reading = false);
  }

  bool _canJoin(int index) {
    if (index == 0) return false;
    bool single(_Item i) =>
        !i.waiting && !i.edited && i.pages.length == 1 && i.backPath == null;
    return single(_items[index - 1]) && single(_items[index]);
  }

  /// Reads two photos as the front and back of one card.
  void _joinWithAbove(int index) {
    final front = _items[index - 1];
    final back = _items[index];
    final pages = [
      front.pages.single,
      OcrPage(
        isFront: false,
        lines: back.pages.single.lines,
        barcodes: back.pages.single.barcodes,
      ),
    ];
    final card = CardParser(defaultCountry: deviceIsoCountry()).parse(pages);
    setState(() {
      front
        ..pages = pages
        ..backPath = back.path
        ..card = card
        ..people = contactsFromCard(card)
        ..keepSeparate = const {}
        ..failed = card.isEmpty && card.rawText.trim().isEmpty;
      _items.removeAt(index);
    });
  }

  /// Drops the photos that have not been read yet.
  void _stop() => setState(() => _items.removeWhere((i) => i.waiting));

  UploadPlan _plan([_Item? except]) => planUpload(
    widget.store.contacts,
    [
      for (final item in _items)
        if (item != except) ...item.people,
    ],
    keepSeparate: {for (final item in _items) ...item.keepSeparate},
  );

  Future<void> _open(_Item item) async {
    if (item.waiting) return;
    final result = await Navigator.of(context).push<ReviewResult>(
      MaterialPageRoute(
        builder: (_) => ReviewScreen(
          store: widget.store,
          extracted: item.card,
          drafts: item.people.isNotEmpty
              ? item.people
              : contactsFromCard(const ExtractedCard()),
          keepSeparate: item.keepSeparate,
          known: _plan(item).known,
        ),
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      item.people = result.people;
      item.keepSeparate = result.keepSeparate;
      item.failed = false;
      item.edited = true;
    });
  }

  Future<bool> _confirm(String title, String message, String action) async {
    final answer = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Go back'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(action),
          ),
        ],
      ),
    );
    return answer == true;
  }

  Future<void> _save() async {
    if (_saving) return;
    final plan = _plan();
    final skipped = _items
        .where(
          (i) =>
              i.failed ||
              i.people.any(plan.unnamed.contains) ||
              i.people.any(plan.unreachable.contains),
        )
        .length;
    if (skipped > 0) {
      final go = await _confirm(
        'Some cards are not complete',
        '$skipped ${skipped == 1 ? 'card is' : 'cards are'} missing a name, '
            'or a phone number, email or social handle, or could not be read. '
            '${skipped == 1 ? 'It' : 'They'} will not be fully saved. Tap a '
            'card to fill it in.',
        'Save the rest',
      );
      if (!go || !mounted) return;
    }
    setState(() => _saving = true);
    try {
      await widget.store.saveAll(plan.records, mergeInto: plan.mergeInto);
      if (mounted) Navigator.of(context).pop(plan.contactCount);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      _showMessage('Could not save the contacts. Try again.');
    }
  }

  Future<void> _leave() async {
    final go = await _confirm(
      'Discard this upload?',
      'The cards you chose have not been saved.',
      'Discard',
    );
    if (go && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<Object?>(
      canPop: _items.isEmpty,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && !_saving) _leave();
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Bulk upload')),
        body: SafeArea(
          child: ListenableBuilder(
            listenable: widget.store,
            builder: (context, child) =>
                _items.isEmpty ? _buildStart() : _buildList(),
          ),
        ),
      ),
    );
  }

  Widget _buildStart() {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          'Add many cards at once',
          style: theme.textTheme.headlineSmall,
        ),
        const SizedBox(height: 8),
        const Text(
          'First photograph your cards with the camera, one card in each '
          'photo. Then choose all of those photos here.\n\n'
          'A card is saved only with a phone number, email or social handle. '
          'Back sides can be chosen too. If one does not join its front by '
          'itself, use the menu on it.',
        ),
        const SizedBox(height: 24),
        FilledButton.icon(
          key: const ValueKey('choose-photos'),
          onPressed: _choose,
          icon: const Icon(Icons.photo_library_outlined),
          label: const Text('Choose photos'),
        ),
      ],
    );
  }

  Widget _buildList() {
    final plan = _plan();
    final read = _items.where((i) => !i.waiting).length;
    final count = plan.contactCount;
    return Column(
      children: [
        if (_reading) ...[
          LinearProgressIndicator(value: read / _items.length),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    read < _items.length
                        ? 'Reading card ${read + 1} of ${_items.length}...'
                        : 'Finishing...',
                  ),
                ),
                TextButton(onPressed: _stop, child: const Text('Stop')),
              ],
            ),
          ),
        ],
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
            itemCount: _items.length,
            itemBuilder: (context, index) => _tile(index, plan),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              OutlinedButton.icon(
                onPressed: _choose,
                icon: const Icon(Icons.add_photo_alternate_outlined),
                label: const Text('Add more photos'),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                key: const ValueKey('save-all'),
                onPressed: _reading || _saving || count == 0 ? null : _save,
                icon: const Icon(Icons.check),
                label: Text(
                  count == 1 ? 'Save 1 contact' : 'Save $count contacts',
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tile(int index, UploadPlan plan) {
    final item = _items[index];
    final theme = Theme.of(context);
    String title;
    String detail = '';
    var warning = false;
    if (item.waiting) {
      title = 'Waiting to be read';
    } else if (item.failed) {
      title = 'Could not be read';
      detail = 'Tap to type the details';
      warning = true;
    } else if (item.people.isEmpty) {
      title = 'Nothing to save';
    } else {
      final names = [
        for (final p in item.people)
          if (p.name.isNotEmpty) p.name,
      ];
      final values = [
        for (final p in item.people) ...[...p.phones, ...p.emails],
      ];
      title = names.isEmpty ? 'No name' : names.join(', ');
      detail = values.isEmpty ? '' : values.first;
      final missing = item.people.any(plan.unnamed.contains);
      final noReach = item.people.any(plan.unreachable.contains);
      final joins = item.people
          .map((p) => plan.mergeInto[p.id])
          .nonNulls
          .firstOrNull;
      if (noReach) {
        warning = true;
        detail = 'No number, email or handle - not saved';
      } else if (missing) {
        warning = true;
        detail = 'Needs a name - tap to add it';
      } else if (joins != null) {
        final target = plan.known.firstWhere((c) => c.id == joins);
        if (names.isEmpty) title = target.name;
        detail = 'Adds to ${target.name}';
      }
    }
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: ListTile(
        onTap: item.waiting ? null : () => _open(item),
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: Image.file(
            File(item.path),
            width: 56,
            height: 40,
            cacheWidth: 168,
            fit: BoxFit.cover,
            errorBuilder: (context, error, stackTrace) => const SizedBox(
              width: 56,
              height: 40,
              child: Icon(Icons.image_outlined),
            ),
          ),
        ),
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: detail.isEmpty
            ? null
            : Text(
                detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: warning
                    ? TextStyle(color: theme.colorScheme.error)
                    : null,
              ),
        trailing: item.waiting
            ? null
            : PopupMenuButton<String>(
                tooltip: 'Options',
                onSelected: (choice) {
                  if (choice == 'join') {
                    _joinWithAbove(index);
                  } else {
                    setState(() => _items.remove(item));
                  }
                },
                itemBuilder: (context) => [
                  if (_canJoin(index))
                    const PopupMenuItem(
                      value: 'join',
                      child: Text('Back side of the card above'),
                    ),
                  const PopupMenuItem(value: 'remove', child: Text('Remove')),
                ],
              ),
      ),
    );
  }
}
