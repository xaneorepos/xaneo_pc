import 'package:dio/dio.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'xb_reaction_picker.dart';

// Used only to choose bubble layout. The server's content_format chooses the parser.
final _markdownBlocks = RegExp(
  r'^ {0,3}(?:#{1,6}[ \t]|>|[`~]{3}|[-+*][ \t]|\d+[.)][ \t]|(?:[-*_][ \t]*){3,}$|=+ *$)|^(?: {4}|\t)\S|^.*\|.*\n[ \t|:-]*-{3}',
  multiLine: true,
);
bool hasXbMarkdownBlocks(String text) => _markdownBlocks.hasMatch(text);

class XbMarkdownText extends StatelessWidget {
  const XbMarkdownText({
    super.key,
    required this.text,
    required this.style,
    this.dio,
    this.messageId,
    this.draftEmojiPreview = false,
  });

  final String text;
  final TextStyle style;
  final Dio? dio;
  final String? messageId;
  final bool draftEmojiPreview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final size = style.fontSize ?? 14;
    final foreground = style.color ?? theme.colorScheme.onSurface;
    final body = style.copyWith(color: foreground, height: 1.4);
    TextStyle heading(double factor) => body.copyWith(
      fontWeight: FontWeight.bold,
      fontSize: size * factor,
      height: 1.25,
    );
    final renderEmoji = dio != null && (messageId != null || draftEmojiPreview);
    return MarkdownBody(
      data: text,
      selectable: true,
      softLineBreak: true,
      syntaxHighlighter: _XbCodeHighlighter(
        body.copyWith(color: const Color(0xFFF2F4F5), fontSize: size * .94),
      ),
      inlineSyntaxes: renderEmoji
          ? [_XbEmojiSyntax()]
          : null,
      builders: {
        if (renderEmoji)
          'xaneo-emoji': _XbEmojiBuilder(dio!, messageId, size),
      },
      styleSheet: MarkdownStyleSheet.fromTheme(theme).copyWith(
        p: body,
        a: body.copyWith(decoration: TextDecoration.underline),
        h1: heading(1.65),
        h2: heading(1.4),
        h3: heading(1.2),
        h4: heading(1.1),
        h5: heading(1.05),
        h6: heading(1),
        blockSpacing: size * .55,
        listIndent: size * 1.45,
        blockquote: body,
        blockquotePadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        blockquoteDecoration: BoxDecoration(
          color: foreground.withValues(alpha: .08),
          border: Border(left: BorderSide(color: foreground.withValues(alpha: .6), width: 3)),
        ),
        horizontalRuleDecoration: BoxDecoration(
          border: Border(top: BorderSide(color: foreground.withValues(alpha: .25))),
        ),
        tableHead: body.copyWith(fontWeight: FontWeight.w600, fontSize: size * .94),
        tableBody: body.copyWith(fontSize: size * .94),
        tableColumnWidth: const IntrinsicColumnWidth(),
        tableCellsPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        tableBorder: TableBorder.all(color: foreground.withValues(alpha: .28)),
        tableCellsDecoration: BoxDecoration(color: foreground.withValues(alpha: .04)),
        code: body.copyWith(
          fontFamily: 'monospace',
          fontSize: size * .94,
          backgroundColor: foreground.withValues(alpha: .12),
        ),
        codeblockPadding: const EdgeInsets.all(10),
        codeblockDecoration: BoxDecoration(
          color: const Color(0xFF151719),
          borderRadius: BorderRadius.circular(8),
        ),
      ),
      // Messages may contain arbitrary URLs. Never fetch an embedded image
      // merely because a recipient opened a chat.
      imageBuilder: (uri, title, alt) => Text(alt ?? title ?? '', style: style),
      onTapLink: (_, href, __) async {
        final url = Uri.tryParse(href ?? '');
        if (url == null ||
            url.host.isEmpty ||
            url.userInfo.isNotEmpty ||
            (url.scheme != 'https' && url.scheme != 'http')) {
          return;
        }
        await launchUrl(url, mode: LaunchMode.externalApplication);
      },
    );
  }
}

class _XbEmojiSyntax extends md.InlineSyntax {
  _XbEmojiSyntax() : super(xbEmojiPattern.pattern);

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final element = md.Element.empty('xaneo-emoji');
    element.attributes['token'] = match.group(0)!;
    parser.addNode(element);
    return true;
  }
}

class _XbEmojiBuilder extends MarkdownElementBuilder {
  _XbEmojiBuilder(this.dio, this.messageId, this.size);

  final Dio dio;
  final String? messageId;
  final double size;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    return XbReactionGlyph(
      dio: dio,
      emoji: element.attributes['token']!,
      inlineMessageId: messageId,
      size: (parentStyle?.fontSize ?? size) * 1.25,
    );
  }
}

List<InlineSpan> xbMessageSpans(
  String text,
  TextStyle style,
  Dio dio,
  String? messageId,
  List<InlineSpan> Function(String, TextStyle) format,
) {
  if (messageId == null) return format(text, style);
  InlineSpan insertEmoji(TextSpan span) {
    final value = span.text;
    if (value == null || !xbEmojiPattern.hasMatch(value)) {
      final children = span.children;
      if (children == null || children.isEmpty) return span;
      return TextSpan(
        text: value,
        style: span.style,
        recognizer: span.recognizer,
        children: children
            .map((child) => child is TextSpan ? insertEmoji(child) : child)
            .toList(),
      );
    }
    final result = <InlineSpan>[];
    var last = 0;
    for (final token in xbEmojiPattern.allMatches(value)) {
      if (token.start > last)
        result.add(TextSpan(text: value.substring(last, token.start)));
      result.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: XbReactionGlyph(
            dio: dio,
            emoji: token.group(0)!,
            inlineMessageId: messageId,
            size: (span.style?.fontSize ?? style.fontSize ?? 14) * 1.25,
          ),
        ),
      );
      last = token.end;
    }
    if (last < value.length) result.add(TextSpan(text: value.substring(last)));
    return TextSpan(
      style: span.style,
      children: [
        ...result,
        ...?span.children?.map(
          (child) => child is TextSpan ? insertEmoji(child) : child,
        ),
      ],
    );
  }

  return format(
    text,
    style,
  ).map((span) => span is TextSpan ? insertEmoji(span) : span).toList();
}

class _XbCodeHighlighter extends SyntaxHighlighter {
  _XbCodeHighlighter(this.style);

  final TextStyle style;

  static final _tokens = RegExp(
    r'''(//[^\n]*|#[^\n]*|/\*[\s\S]*?\*/)|("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')|\b(class|def|fn|func|function|import|from|let|var|const|final|return|if|else|for|while|try|catch|match|switch|case|async|await|new|select|as|export|public|private|int|float|void|bool|struct|interface|string)\b|\b(true|false|null|None|True|False|undefined|[0-9]+(?:\.[0-9]+)?)\b''',
  );

  @override
  TextSpan format(String source) {
    final spans = <TextSpan>[];
    var offset = 0;
    final dark = (style.color ?? Colors.white).computeLuminance() > .4;
    for (final token in _tokens.allMatches(source)) {
      if (token.start > offset) {
        spans.add(TextSpan(text: source.substring(offset, token.start)));
      }
      final color = token.group(1) != null
          ? (dark ? const Color(0xFFB8C2CE) : const Color(0xFF505C68))
          : token.group(2) != null
          ? (dark ? const Color(0xFFBEE8A2) : const Color(0xFF205C31))
          : token.group(3) != null
          ? (dark ? const Color(0xFFE7BEFA) : const Color(0xFF69248B))
          : (dark ? const Color(0xFFF6CA98) : const Color(0xFF824410));
      spans.add(
        TextSpan(
          text: token.group(0),
          style: TextStyle(color: color),
        ),
      );
      offset = token.end;
    }
    if (offset < source.length)
      spans.add(TextSpan(text: source.substring(offset)));
    return TextSpan(
      style: style.copyWith(fontFamily: 'monospace'),
      children: spans,
    );
  }
}
