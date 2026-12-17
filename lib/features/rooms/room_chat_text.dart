import 'package:flutter/material.dart';

// The analyzer's RegExp check does not recognize these Unicode properties.
// ignore: valid_regexps
final _emojiPresentation = RegExp(r'\p{Emoji_Presentation}', unicode: true);
// ignore: valid_regexps
final _emojiCharacter = RegExp(r'\p{Emoji}', unicode: true);
final _keycap = RegExp(r'^[0-9#*]\uFE0F?\u20E3$');

bool _emoji(String grapheme) =>
    !grapheme.contains('\uFE0E') &&
    (_emojiPresentation.hasMatch(grapheme) ||
        (grapheme.contains('\uFE0F') && _emojiCharacter.hasMatch(grapheme)) ||
        _keycap.hasMatch(grapheme));

/// Composes a chat body without splitting flags, keycaps or joined emoji.
TextSpan roomChatSpan(String text, TextStyle style, {String prefix = ''}) {
  if (!_emojiPresentation.hasMatch(text) &&
      !text.contains('\uFE0F') &&
      !text.contains('\u20E3')) {
    return TextSpan(text: '$prefix$text', style: style);
  }

  final runs = <({bool emoji, String text})>[];
  final current = StringBuffer();
  var currentIsEmoji = false;
  var hasText = false;
  var hasEmoji = false;
  for (final grapheme in text.characters) {
    final isEmoji = _emoji(grapheme);
    hasText |= !isEmoji && grapheme.trim().isNotEmpty;
    hasEmoji |= isEmoji;
    if (currentIsEmoji != isEmoji && current.isNotEmpty) {
      runs.add((emoji: currentIsEmoji, text: current.toString()));
      current.clear();
    }
    currentIsEmoji = isEmoji;
    current.write(grapheme);
  }
  if (current.isNotEmpty) {
    runs.add((emoji: currentIsEmoji, text: current.toString()));
  }
  if (!hasEmoji) return TextSpan(text: '$prefix$text', style: style);

  final size = style.fontSize ?? 14;
  final emojiStyle = TextStyle(fontSize: size * (hasText ? 1.2 : 2));
  return TextSpan(
    style: style,
    children: [
      if (prefix.isNotEmpty) TextSpan(text: prefix),
      if (!hasText)
        TextSpan(text: text, style: emojiStyle)
      else
        for (final run in runs)
          TextSpan(text: run.text, style: run.emoji ? emojiStyle : null),
    ],
  );
}
