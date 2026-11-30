import 'dart:convert';

import 'package:flutter_quill/flutter_quill.dart' as quill;
import 'package:markdown/markdown.dart' as md;
import 'package:markdown_quill/markdown_quill.dart';

typedef NoteText = ({String text, String? richText, bool hasMedia});

final _taskLine = RegExp(r'^\s*[-*+]\s+\[[ xX]\]\s+', multiLine: true);

bool hasMarkdownTasks(String text) => _taskLine.hasMatch(text);

const noteHighlight = quill.BackgroundAttribute('#f7dd89');
const noteDivider = quill.BlockEmbed('divider', 'hr');

class _InlineMark extends md.InlineSyntax {
  _InlineMark(super.pattern, this.tag);

  final String tag;

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Element(tag, parser.document.parseInline(match[1]!)));
    return true;
  }
}

Uri? noteLink(String value) {
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      !const {'http', 'https'}.contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  return uri;
}

NoteText readMarkdown(String input) {
  try {
    final delta = MarkdownToDelta(
      markdownDocument: md.Document(
        extensionSet: md.ExtensionSet.gitHubFlavored,
        encodeHtml: false,
        blockSyntaxes: const [EmbeddableTableSyntax()],
        inlineSyntaxes: [
          _InlineMark(r'<u>([^\n]+?)</u>', 'u'),
          _InlineMark(r'==(\S(?:.*?\S)?)==', 'mark'),
        ],
      ),
      customElementToInlineAttribute: {
        'u': (_) => [quill.Attribute.underline],
        'mark': (_) => [noteHighlight],
      },
      customElementToBlockAttribute: {
        'h4': (_) => [quill.Attribute.h4],
        'h5': (_) => [quill.Attribute.h5],
        'h6': (_) => [quill.Attribute.h6],
      },
      customElementToEmbeddable: {
        EmbeddableTable.tableType: EmbeddableTable.fromMdSyntax,
      },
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
          if (noteLink(url) == null) attrs.remove('link');
        }
        text.write(value);
        operations.add({
          'insert': value,
          if (attrs.isNotEmpty) 'attributes': attrs,
        });
      } else if (value is Map && value.containsKey(noteDivider.type)) {
        operations.add({'insert': noteDivider.toJson()});
      } else if (value is Map && value[EmbeddableTable.tableType] is String) {
        text.write(value[EmbeddableTable.tableType]);
        operations.add({'insert': value});
      } else {
        hasMedia = true;
        final placeholder = value is Map && value.containsKey('image')
            ? '[图片]'
            : '[嵌入内容]';
        text.write(placeholder);
        operations.add({'insert': placeholder});
      }
    }
    if (operations.isEmpty) {
      return (text: input.trim(), richText: null, hasMedia: hasMedia);
    }
    final end = operations.last['insert'];
    if (end is! String || !end.endsWith('\n')) {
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

String writeMarkdown(quill.Document document) => DeltaToMarkdown(
  customEmbedHandlers: {EmbeddableTable.tableType: EmbeddableTable.toMdSyntax},
  customTextAttrsHandlers: {
    'underline': _inlineMark('<u>', '</u>'),
    'background': _inlineMark('==', '==', value: noteHighlight.value),
  },
).convert(document.toDelta());

List<List<String>> noteTable(String markdown) {
  final elements = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    encodeHtml: false,
  ).parseLines(markdown.split('\n'));
  return [
    for (final table in elements.whereType<md.Element>())
      if (table.tag == 'table')
        for (final section in (table.children ?? []).whereType<md.Element>())
          for (final row in (section.children ?? []).whereType<md.Element>())
            if (row.tag == 'tr')
              (row.children ?? []).map((cell) => cell.textContent).toList(),
  ];
}

CustomAttributeHandler _inlineMark(
  String open,
  String close, {
  Object? value,
}) => CustomAttributeHandler(
  beforeContent: (attribute, node, output) {
    if ((value == null || attribute.value == value) &&
        node.previous?.style.attributes[attribute.key]?.value !=
            attribute.value) {
      output.write(open);
    }
  },
  afterContent: (attribute, node, output) {
    if ((value == null || attribute.value == value) &&
        node.next?.style.attributes[attribute.key]?.value != attribute.value) {
      output.write(close);
    }
  },
);
