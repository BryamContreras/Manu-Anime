import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'account_session.dart';

const accountAvatarSourceLimit = 8 * 1024 * 1024;

Future<Uint8List> prepareAccountAvatar(Uint8List bytes) async {
  if (bytes.isEmpty || bytes.length > accountAvatarSourceLimit) {
    throw const FormatException('Invalid image size');
  }
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? decoded;
  ui.Picture? picture;
  ui.Image? resized;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final width = descriptor.width;
    final height = descriptor.height;
    if (width < 1 || height < 1 || width * height > 32 * 1000 * 1000) {
      throw const FormatException('Invalid image dimensions');
    }
    final scale = math.min(1.0, 640 / math.max(width, height));
    codec = await descriptor.instantiateCodec(
      targetWidth: math.max(1, (width * scale).round()),
      targetHeight: math.max(1, (height * scale).round()),
    );
    decoded = (await codec.getNextFrame()).image;
    const avatarSide = 160;
    final croppedSide = math.min(decoded.width, decoded.height).toDouble();
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawImageRect(
      decoded,
      ui.Rect.fromLTWH(
        (decoded.width - croppedSide) / 2,
        (decoded.height - croppedSide) / 2,
        croppedSide,
        croppedSide,
      ),
      ui.Rect.fromLTWH(0, 0, avatarSide.toDouble(), avatarSide.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
    picture = recorder.endRecording();
    resized = await picture.toImage(avatarSide, avatarSide);
    final png = await resized.toByteData(format: ui.ImageByteFormat.png);
    if (png == null || png.lengthInBytes > accountAvatarLimit) {
      throw const FormatException('Unable to encode avatar');
    }
    return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
  } finally {
    resized?.dispose();
    picture?.dispose();
    decoded?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}
