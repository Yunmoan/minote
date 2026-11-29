import 'dart:convert';

import 'package:markdown/markdown.dart' as md;
import 'package:markdown_quill/markdown_quill.dart';

typedef NoteText = ({String text, String? richText, bool hasMedia});

final _taskLine = RegExp(r'^\s*[-*+]\s+\[[ xX]\]\s+', multiLine: true);

bool hasMarkdownTasks(String text) => _taskLine.hasMatch(text);

NoteText readMarkdown(String input) {
  try {
    final delta = MarkdownToDelta(
      markdownDocument: md.Document(
        extensionSet: md.ExtensionSet.gitHubFlavored,
        encodeHtml: false,
      ),
      softLineBreak: true,
    ).convert(input);
    final text = StringBuffer();
    final operations = <Map<String, Object?>>[];
    var hasMedia = false;
    for (final operation in delta.toJson()) {
      final value = operation['insert'];
      if (value is String) {
        final attrs = {...?operation['attributes'] as Map<String, Object?>?};
        attrs.remove('code-block-language');
        if (attrs['link'] case final String url) {
          final uri = Uri.tryParse(url);
          if (uri == null ||
              !const {'http', 'https'}.contains(uri.scheme) ||
              uri.host.isEmpty ||
              uri.userInfo.isNotEmpty) {
            attrs.remove('link');
          }
        }
        text.write(value);
        operations.add({
          'insert': value,
          if (attrs.isNotEmpty) 'attributes': attrs,
        });
      } else {
        hasMedia = true;
        final placeholder = value is Map && value.containsKey('image')
            ? '[图片]'
            : '[嵌入内容]';
        text.write(placeholder);
        operations.add({'insert': placeholder});
      }
    }
    if (text.isEmpty) {
      return (text: input.trim(), richText: null, hasMedia: hasMedia);
    }
    if (!(operations.last['insert'] as String).endsWith('\n')) {
      operations.add({'insert': '\n'});
    }
    return (
      text: text.toString().trim(),
      richText: jsonEncode(operations),
      hasMedia: hasMedia,
    );
  } catch (_) {
    return (text: input.trim(), richText: null, hasMedia: true);
  }
}
