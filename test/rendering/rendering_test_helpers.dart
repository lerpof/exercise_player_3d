import 'dart:typed_data';
import 'dart:ui' as ui;

/// Encodes a solid 4x4 PNG filled with [argbColor].
Future<Uint8List> buildSolidPng(int argbColor) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder, const ui.Rect.fromLTWH(0, 0, 4, 4)).drawRect(
    const ui.Rect.fromLTWH(0, 0, 4, 4),
    ui.Paint()..color = ui.Color(argbColor),
  );
  final picture = recorder.endRecording();
  final ui.Image image;
  try {
    image = await picture.toImage(4, 4);
  } finally {
    picture.dispose();
  }
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image.dispose();
  }
}
