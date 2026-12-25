import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../language.dart';
import 'phone_receipts.dart';

bool get supportsPhotos =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

Uint8List _encode((Uint8List, int, int) raw) {
  final image = img.Image.fromBytes(
    width: raw.$2,
    height: raw.$3,
    bytes: raw.$1.buffer,
    bytesOffset: raw.$1.offsetInBytes,
    numChannels: 4,
  );
  return img.encodeJpg(image, quality: 93);
}

// Decode with bounds before copying pixels. Re-encoding from RGBA discards
// location, EXIF and original filenames while keeping the image readable.
Future<Uint8List> preparePhoto(Uint8List data) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(data);
  try {
    final descriptor = await ui.ImageDescriptor.encoded(buffer);
    try {
      final w = descriptor.width, h = descriptor.height;
      if (w < 1 || h < 1 || w * h > 80000000) {
        throw const ReceiptError('Invalid or oversized image.');
      }
      final codec = await descriptor.instantiateCodec(
        targetWidth: w >= h && w > 2560 ? 2560 : null,
        targetHeight: h > w && h > 2560 ? 2560 : null,
      );
      try {
        final picture = (await codec.getNextFrame()).image;
        try {
          final pixels = await picture.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          if (pixels == null) {
            throw const ReceiptError('Cannot read this image.');
          }
          final result = await compute(_encode, (
            Uint8List.sublistView(pixels),
            picture.width,
            picture.height,
          ));
          if (result.length > maxPhoto) {
            throw const ReceiptError('Choose a smaller photo.');
          }
          return result;
        } finally {
          picture.dispose();
        }
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
    }
  } finally {
    buffer.dispose();
  }
}

Future<Uint8List?> pickPhoto(ImageSource source) async {
  final file = await ImagePicker().pickImage(
    source: source,
    requestFullMetadata: false,
  );
  if (file == null) return null;
  try {
    if (await file.length() > 32 * 1024 * 1024) {
      throw const ReceiptError('Choose a smaller photo.');
    }
    return await preparePhoto(await file.readAsBytes());
  } finally {
    // Only remove picker-created temporary copies, never a gallery original.
    final temp = Directory.systemTemp.absolute.path;
    if (file.path.startsWith('$temp/')) {
      try {
        await File(file.path).delete();
      } on FileSystemException {
        /* OS cache */
      }
    }
  }
}

Future<void> zoomPhoto(BuildContext context, Uint8List data) async {
  final provider = MemoryImage(data);
  try {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(tr('View receipt'))),
          body: Center(
            child: InteractiveViewer(
              maxScale: 10,
              child: Image(image: provider, fit: BoxFit.contain),
            ),
          ),
        ),
      ),
    );
  } finally {
    await provider.evict();
  }
}

class PhotoInput extends StatefulWidget {
  final Uint8List? value;
  final ValueChanged<Uint8List?> onChanged;
  final ValueChanged<bool> onBusy;
  final bool disabled;
  const PhotoInput({
    super.key,
    required this.value,
    required this.onChanged,
    required this.onBusy,
    required this.disabled,
  });
  @override
  State<PhotoInput> createState() => _PhotoInputState();
}

class _PhotoInputState extends State<PhotoInput> {
  bool picking = false;
  String? problem;
  Future<void> choose(ImageSource source) async {
    if (picking || widget.disabled) return;
    widget.onBusy(true);
    setState(() {
      picking = true;
      problem = null;
    });
    try {
      final data = await pickPhoto(source);
      if (mounted && data != null) widget.onChanged(data);
    } catch (e) {
      if (mounted) {
        setState(
          () => problem = e is ReceiptError ? e.message : 'Could not open photo. Check permissions or choose another image.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => picking = false);
        widget.onBusy(false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final bytes = widget.value;
    final locked = picking || widget.disabled;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(),
        Text(
          tr('Attach receipt (optional)'),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        Text(
          tr('Kept on this phone only.'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (bytes != null) ...[
          const SizedBox(height: 8),
          InkWell(
            onTap: locked ? null : () => zoomPhoto(context, bytes),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.memory(
                bytes,
                height: 112,
                cacheHeight: 320,
                semanticLabel: tr('View receipt'),
              ),
            ),
          ),
        ],
        if (picking) const LinearProgressIndicator(),
        Wrap(
          children: [
            TextButton.icon(
              onPressed: locked ? null : () => choose(ImageSource.camera),
              icon: const Icon(Icons.camera_alt_outlined),
              label: Text(tr(bytes == null ? 'Take photo' : 'Retake')),
            ),
            TextButton.icon(
              onPressed: locked ? null : () => choose(ImageSource.gallery),
              icon: const Icon(Icons.photo_outlined),
              label: Text(tr(bytes == null ? 'Gallery' : 'Replace')),
            ),
            if (bytes != null)
              TextButton(
                onPressed: locked ? null : () => widget.onChanged(null),
                child: Text(tr('Remove')),
              ),
          ],
        ),
        if (problem != null)
          Text(
            tr(problem!),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }
}
