import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../models/contact.dart';
import '../services/contact_merger.dart';

/// Keeps the contact list in a local JSON file inside the app folder.
/// No network is used.
class ContactStore extends ChangeNotifier {
  ContactStore({this.directory});

  /// Folder for the JSON file. Null means the app documents folder.
  final Directory? directory;
  final List<Contact> _contacts = [];
  bool _loaded = false;
  bool _disposed = false;

  List<Contact> get contacts => List.unmodifiable(_contacts);

  bool get loaded => _loaded;

  Future<File> _file() async {
    final dir = directory ?? await getApplicationDocumentsDirectory();
    return File('${dir.path}${Platform.pathSeparator}contacts.json');
  }

  Future<void> load() async {
    if (_loaded) return;
    try {
      final file = await _file();
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is List) {
          _contacts
            ..clear()
            ..addAll(
              decoded
                  .whereType<Map>()
                  .map(
                    (item) => Contact.fromJson(Map<String, dynamic>.from(item)),
                  )
                  .where((contact) => contact.id.isNotEmpty),
            );
        }
      }
    } catch (_) {
      // A broken file must not stop the app. Start with an empty list.
    }
    _loaded = true;
    _notify();
  }

  Future<void> add(Contact contact) async {
    _contacts.insert(0, contact);
    try {
      await _persist();
    } catch (_) {
      _contacts.remove(contact);
      rethrow;
    }
    _notify();
  }

  /// Saves scanned people. A record whose id is in [mergeInto] is added to
  /// that saved contact instead of creating a second person. All or nothing.
  Future<void> saveAll(
    List<Contact> incoming, {
    Map<String, String> mergeInto = const {},
  }) async {
    final previous = List<Contact>.of(_contacts);
    for (final contact in incoming) {
      final target = mergeInto[contact.id];
      final index = _contacts.indexWhere((item) => item.id == target);
      if (index == -1) {
        _contacts.insert(0, contact);
      } else {
        _contacts[index] = mergeContacts(_contacts[index], contact);
      }
    }
    try {
      await _persist();
    } catch (_) {
      _contacts
        ..clear()
        ..addAll(previous);
      rethrow;
    }
    _notify();
  }

  Future<void> update(Contact contact) async {
    final index = _contacts.indexWhere((item) => item.id == contact.id);
    if (index == -1) return;
    final previous = _contacts[index];
    _contacts[index] = contact;
    try {
      await _persist();
    } catch (_) {
      _contacts[index] = previous;
      rethrow;
    }
    _notify();
  }

  Future<void> remove(String id) async {
    final index = _contacts.indexWhere((item) => item.id == id);
    if (index == -1) return;
    final previous = _contacts.removeAt(index);
    try {
      await _persist();
    } catch (_) {
      _contacts.insert(index, previous);
      rethrow;
    }
    _notify();
  }

  Future<void> _persist() async {
    final file = await _file();
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(
      jsonEncode(_contacts.map((contact) => contact.toJson()).toList()),
      flush: true,
    );
    await temp.rename(file.path);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
