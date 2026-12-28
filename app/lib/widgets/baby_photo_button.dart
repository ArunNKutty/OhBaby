import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../data/feeding_store.dart';
import '../theme.dart';
import 'common.dart';

/// Picks, replaces or removes the baby's photo, then tells [onResult] what went
/// wrong, or null.
Future<void> chooseBabyPhoto(
  BuildContext context,
  FeedingStore store,
  ValueChanged<String?> onResult, {
  Future<XFile?> Function()? pickPhoto,
}) async {
  if (store.babyPhoto != null) {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(leading: const Icon(Icons.photo_rounded), title: const Text('Choose another photo'), onTap: () => Navigator.pop(context, 'pick')),
            ListTile(leading: const Icon(Icons.delete_outline_rounded), title: const Text('Remove photo'), onTap: () => Navigator.pop(context, 'remove')),
          ],
        ),
      ),
    );
    if (action == 'remove') {
      await store.setBabyPhoto(null);
      onResult(null);
      return;
    }
    if (action != 'pick') return;
  }
  try {
    final file = await (pickPhoto ?? () => ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 512, maxHeight: 512, imageQuality: 80))();
    if (file == null) return;
    final bytes = await file.readAsBytes();
    // A photo that did not shrink (some browsers cannot resize HEIC) is still
    // kept, but not if it is too big for this phone's storage.
    if (bytes.length > 1500000) {
      onResult('That photo is too large. Try a smaller one.');
      return;
    }
    await store.setBabyPhoto(bytes);
    onResult(null);
  } catch (_) {
    onResult('The photo could not be added.');
  }
}

/// The baby's photo with a camera badge; tapping it chooses a photo.
class BabyPhotoButton extends StatelessWidget {
  const BabyPhotoButton({super.key, required this.store, required this.size, required this.onResult, this.pickPhoto});

  final FeedingStore store;
  final double size;

  /// What went wrong, or null.
  final ValueChanged<String?> onResult;

  /// Replaces the photo picker in tests.
  final Future<XFile?> Function()? pickPhoto;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final onTap = store.canEdit ? () => chooseBabyPhoto(context, store, onResult, pickPhoto: pickPhoto) : null;
    return Semantics(
      button: store.canEdit,
      onTap: onTap,
      label: !store.canEdit ? "Baby's photo" : store.babyPhoto == null ? 'Add a photo' : 'Change photo',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            BabyAvatar(photo: store.babyPhoto, size: size),
            if (store.canEdit)
              Positioned(
                right: -2,
                bottom: -2,
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(color: c.primary, shape: BoxShape.circle, border: Border.all(color: c.card, width: 3)),
                  child: Icon(Icons.photo_camera_rounded, size: 18, color: c.onPrimary),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
