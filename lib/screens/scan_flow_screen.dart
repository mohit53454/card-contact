import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../data/contact_store.dart';
import '../services/card_parser.dart';
import '../services/ocr_service.dart';
import '../services/region.dart';
import 'review_screen.dart';

enum _ScanStep { front, back, processing, error }

/// Guided flow: photo of the front side, then photo of the back side,
/// then offline text reading and the review screen.
class ScanFlowScreen extends StatefulWidget {
  const ScanFlowScreen({super.key, required this.store});

  final ContactStore store;

  @override
  State<ScanFlowScreen> createState() => _ScanFlowScreenState();
}

class _ScanFlowScreenState extends State<ScanFlowScreen> {
  final CardScanner _scanner = CardScanner();
  final ImagePicker _picker = ImagePicker();
  _ScanStep _step = _ScanStep.front;
  String? _frontPath;
  String? _backPath;
  String? _errorMessage;
  Future<OcrPage>? _frontScan;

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

  Future<void> _pick({required bool front, required ImageSource source}) async {
    try {
      final XFile? file = await _picker.pickImage(
        source: source,
        maxWidth: 2400,
        maxHeight: 2400,
        imageQuality: 92,
      );
      if (file == null || !mounted) return;
      setState(() {
        if (front) {
          _frontPath = file.path;
          // Read the front while the user takes the back photo.
          _frontScan = _scanner.scan(file.path, isFront: true)..ignore();
          _step = _ScanStep.back;
        } else {
          _backPath = file.path;
        }
      });
      if (!front) await _process();
    } catch (_) {
      _showMessage(
        source == ImageSource.camera
            ? 'Could not open the camera.'
            : 'Could not open the gallery.',
      );
    }
  }

  Future<void> _skipBack() async {
    setState(() => _backPath = null);
    await _process();
  }

  void _retakeFront() {
    setState(() {
      _frontPath = null;
      _frontScan = null;
      _backPath = null;
      _errorMessage = null;
      _step = _ScanStep.front;
    });
  }

  Future<void> _process() async {
    final frontPath = _frontPath;
    if (frontPath == null) return;
    setState(() {
      _step = _ScanStep.processing;
      _errorMessage = null;
    });
    try {
      final pages = <OcrPage>[
        await (_frontScan ?? _scanner.scan(frontPath, isFront: true)),
      ];
      final backPath = _backPath;
      if (backPath != null) {
        pages.add(await _scanner.scan(backPath, isFront: false));
      }
      final extracted = CardParser(defaultCountry: deviceIsoCountry())
          .parse(pages);
      if (!mounted) return;
      if (extracted.isEmpty && extracted.rawText.trim().isEmpty) {
        setState(() {
          _step = _ScanStep.error;
          _errorMessage = 'No text was found in the photos.';
        });
        return;
      }
      final saved = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) =>
              ReviewScreen(store: widget.store, extracted: extracted),
        ),
      );
      if (!mounted) return;
      if (saved == true) {
        Navigator.of(context).pop(true);
      } else {
        setState(() => _step = _ScanStep.back);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _step = _ScanStep.error;
        _errorMessage =
            'The card could not be read. Try again with a clearer photo.';
      });
    }
  }

  Future<void> _enterManually() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) =>
            ReviewScreen(store: widget.store, extracted: const ExtractedCard()),
      ),
    );
    if (!mounted) return;
    if (saved == true) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _step != _ScanStep.processing,
      child: Scaffold(
        appBar: AppBar(title: const Text('Scan card')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: switch (_step) {
              _ScanStep.front => _buildFrontStep(),
              _ScanStep.back => _buildBackStep(),
              _ScanStep.processing => _buildProcessing(),
              _ScanStep.error => _buildError(),
            },
          ),
        ),
      ),
    );
  }

  List<Widget> _buildFrontStep() {
    return const [
      _StepHeader(
        number: 'Step 1 of 2',
        title: 'Take a photo of the FRONT side',
      ),
      SizedBox(height: 16),
      _PhotoTips(),
    ].followedWithActions(
      primaryLabel: 'Take photo',
      primaryIcon: Icons.photo_camera_outlined,
      onPrimary: () => _pick(front: true, source: ImageSource.camera),
      secondaryLabel: 'Choose from gallery',
      onSecondary: () => _pick(front: true, source: ImageSource.gallery),
    );
  }

  List<Widget> _buildBackStep() {
    final frontPath = _frontPath;
    return [
      const _StepHeader(
        number: 'Step 2 of 2',
        title: 'Now take a photo of the BACK side',
      ),
      const SizedBox(height: 16),
      if (frontPath != null)
        Card(
          margin: const EdgeInsets.only(bottom: 12),
          child: ListTile(
            leading: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Image.file(
                File(frontPath),
                width: 56,
                height: 40,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) => const SizedBox(
                  width: 56,
                  height: 40,
                  child: Icon(Icons.broken_image_outlined),
                ),
              ),
            ),
            title: const Text('Front photo ready'),
            trailing: TextButton(
              onPressed: _retakeFront,
              child: const Text('Retake'),
            ),
          ),
        ),
      const _PhotoTips(),
      const SizedBox(height: 20),
      FilledButton.icon(
        onPressed: () => _pick(front: false, source: ImageSource.camera),
        icon: const Icon(Icons.photo_camera_outlined),
        label: const Text('Take back photo'),
      ),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        onPressed: () => _pick(front: false, source: ImageSource.gallery),
        icon: const Icon(Icons.photo_library_outlined),
        label: const Text('Choose from gallery'),
      ),
      const SizedBox(height: 8),
      TextButton(
        onPressed: _skipBack,
        child: const Text('No back side - scan the front only'),
      ),
    ];
  }

  List<Widget> _buildProcessing() {
    return const [
      SizedBox(height: 48),
      Center(child: CircularProgressIndicator()),
      SizedBox(height: 20),
      Center(
        child: Text(
          'Reading the card on this phone...',
          textAlign: TextAlign.center,
        ),
      ),
    ];
  }

  List<Widget> _buildError() {
    final theme = Theme.of(context);
    return [
      const SizedBox(height: 24),
      Icon(Icons.error_outline, size: 56, color: theme.colorScheme.error),
      const SizedBox(height: 12),
      Text(
        _errorMessage ?? 'The card could not be read.',
        textAlign: TextAlign.center,
        style: theme.textTheme.titleMedium,
      ),
      const SizedBox(height: 8),
      Text(
        'Use a plain background and good light. Keep the whole card inside the photo.',
        textAlign: TextAlign.center,
        style: theme.textTheme.bodyMedium,
      ),
      const SizedBox(height: 24),
      FilledButton.icon(
        onPressed: _retakeFront,
        icon: const Icon(Icons.refresh),
        label: const Text('Try again'),
      ),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        onPressed: _enterManually,
        icon: const Icon(Icons.edit_outlined),
        label: const Text('Enter details manually'),
      ),
    ];
  }
}

extension on List<Widget> {
  List<Widget> followedWithActions({
    required String primaryLabel,
    required IconData primaryIcon,
    required VoidCallback onPrimary,
    required String secondaryLabel,
    required VoidCallback onSecondary,
  }) {
    return [
      ...this,
      const SizedBox(height: 20),
      FilledButton.icon(
        onPressed: onPrimary,
        icon: Icon(primaryIcon),
        label: Text(primaryLabel),
      ),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        onPressed: onSecondary,
        icon: const Icon(Icons.photo_library_outlined),
        label: Text(secondaryLabel),
      ),
    ];
  }
}

class _StepHeader extends StatelessWidget {
  const _StepHeader({required this.number, required this.title});

  final String number;
  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final second = number.startsWith('Step 2');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Progress through the two sides of the card.
        Row(
          children: [
            for (final done in [true, second])
              Expanded(
                child: Container(
                  height: 4,
                  margin: const EdgeInsets.only(right: 6),
                  decoration: BoxDecoration(
                    color: done
                        ? theme.colorScheme.secondary
                        : theme.colorScheme.outlineVariant,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 20),
        Text(
          number.toUpperCase(),
          style: theme.textTheme.labelMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(height: 6),
        Text(title, style: theme.textTheme.headlineSmall),
      ],
    );
  }
}

class _PhotoTips extends StatelessWidget {
  const _PhotoTips();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const tips = [
      'Place the card on a plain, dark surface.',
      'Use good light. Avoid glare and shadows.',
      'Keep the whole card inside the frame.',
      'Hold the phone steady and straight above the card.',
    ];
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('For an accurate scan', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            for (final tip in tips)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 2),
                      child: Icon(Icons.check_circle_outline, size: 16),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(tip, style: theme.textTheme.bodyMedium),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
