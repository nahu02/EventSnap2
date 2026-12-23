import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../models/extraction.dart';
import '../services/platform/snap_file_store.dart';
import '../services/platform/snap_service.dart';
import '../ui/bottom_action_bar.dart';
import '../widgets/crop/selection_cropper.dart';

/// Full-screen crop of a screen snap ("Snap & crop", docs/v3_plan.md §9).
///
/// A free-form rectangle with draggable handles over the screenshot. Pops with
/// the cropped (ephemeral) [InputImage] on "Use selection", or with null on
/// Cancel / back. The full screenshot is deleted in both cases.
///
/// Cancel also goes back to the app the shortcut was used in, so EventSnap
/// does not stay open when nothing was picked.
class CropScreen extends StatefulWidget {
  const CropScreen({super.key, required this.image, this.imageProvider});

  final InputImage image;

  /// Overrides how [image] is loaded (tests).
  final ImageProvider? imageProvider;

  static const cancelKey = Key('crop_cancel_button');
  static const useSelectionKey = Key('crop_use_selection_button');

  @override
  State<CropScreen> createState() => _CropScreenState();
}

class _CropScreenState extends State<CropScreen> {
  final _selection = ValueNotifier(const Rect.fromLTRB(0, 0, 1, 1));
  late final ImageProvider _imageProvider =
      widget.imageProvider ?? FileImage(File(widget.image.path));

  /// Cropping, or leaving after Cancel.
  bool _busy = false;
  bool _cropping = false;

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  Future<void> _useSelection() async {
    if (_busy) return;
    setState(() => _busy = _cropping = true);
    final snapService = context.read<SnapService>();
    final store = context.read<SnapFileStore>();
    final messenger = ScaffoldMessenger.of(context);
    try {
      final cropped = await snapService.cropImage(
        widget.image,
        _selection.value,
      );
      // The full screenshot is not needed any more.
      await store.delete([widget.image]);
      if (mounted) Navigator.of(context).pop(cropped);
    } on SnapException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
      if (mounted) setState(() => _busy = _cropping = false);
    }
  }

  Future<void> _cancel() async {
    if (_busy) return;
    setState(() => _busy = true);
    final snapService = context.read<SnapService>();
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    // Delete first: leaving may end the app.
    await context.read<SnapFileStore>().delete([widget.image]);
    final left = await snapService.returnToPreviousApp();
    if (!mounted) return;
    if (left && route != null) {
      // In the background now: no closing animation to see next time.
      navigator.removeRoute(route);
    } else {
      navigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _cancel();
      },
      child: Scaffold(
        backgroundColor: cs.surfaceContainerLowest,
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.close),
            tooltip: 'Cancel',
            onPressed: _busy ? null : _cancel,
          ),
          title: const Text('Crop screenshot'),
        ),
        body: SafeArea(
          top: false,
          bottom: false,
          child: SelectionCropper(
            key: const Key('crop_image'),
            image: _imageProvider,
            selection: _selection,
          ),
        ),
        bottomNavigationBar: BottomActionBar(
          showProgress: _cropping,
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  key: CropScreen.cancelKey,
                  onPressed: _busy ? null : _cancel,
                  child: const Text('Cancel'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: FilledButton.icon(
                  key: CropScreen.useSelectionKey,
                  onPressed: _busy ? null : _useSelection,
                  icon: const Icon(Icons.crop),
                  label: const Text('Use selection'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
