import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:manu_anime/features/rooms/room_chat_text.dart';

void main() {
  const regular = TextStyle(fontSize: 14);

  test('doubles emoji-only strings while preserving entire graphemes', () {
    const emoji = '👩🏽‍💻 🇳🇮 1️⃣ ❤️';
    final span = roomChatSpan(emoji, regular, prefix: 'Ana: ');
    expect(span.toPlainText(), 'Ana: $emoji');
    final children = span.children!.cast<TextSpan>();
    expect(children.first.style, isNull);
    expect(children.last.text, emoji);
    expect(children.last.style?.fontSize, 28);
  });

  test(
    'uses a modest increase for inline emoji and leaves plain text alone',
    () {
      final plain = roomChatSpan('El episodio 1 cuesta 5%', regular);
      expect(plain.children, isNull);
      expect(roomChatSpan('© 2026', regular).children, isNull);

      final mixed = roomChatSpan('Hola 👋🏽 y 🎬', regular);
      final children = mixed.children!.cast<TextSpan>();
      final enlarged = children.where((span) => span.style != null);
      expect(enlarged.map((span) => span.text), ['👋🏽', '🎬']);
      expect(enlarged.map((span) => span.style?.fontSize), everyElement(16.8));
    },
  );
}
