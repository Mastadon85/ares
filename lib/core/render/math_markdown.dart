import 'package:flutter/widgets.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:markdown/markdown.dart' as md;

/// LaTeX math for the chat markdown pipeline (issue #418).
///
/// Pass [mathInlineSyntaxes] and [mathBuilders] to a [MarkdownBody] to
/// typeset `$$...$$` (display) and `$...$` (inline) while leaving code
/// untouched: the markdown parser claims code spans and fenced blocks
/// before inline syntaxes run, so `$x$` inside backticks or a fence stays
/// literal. Currency text like "$5 and $10" is not mistaken for math —
/// the inline form requires non-space padding on both sides of the body
/// and rejects a closing `$` followed by a digit. Malformed TeX degrades
/// to the raw source instead of an error box.
final List<md.InlineSyntax> mathInlineSyntaxes = [_MathSyntax()];

final Map<String, MarkdownElementBuilder> mathBuilders = {
  'math': _MathBuilder(),
};

class _MathSyntax extends md.InlineSyntax {
  _MathSyntax()
    : super(
        // Display first so `$$..$$` never degrades to two inline matches.
        // Inline: `$…$` with no space after the opener, no space before the
        // closer and no digit after the closer — the "costs $5 and $10"
        // shape must stay prose.
        r'\$\$((?:\\.|[^$\\])+)\$\$'
        r'|\$(?!\s)((?:\\.|[^$\\\n])+?)(?<!\s)\$(?!\d)',
        // Both forms open with '$': skip the regex entirely at other
        // positions.
        startCharacter: 0x24,
      );

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final display = match.group(1);
    final tex = display ?? match.group(2);
    if (tex == null || tex.trim().isEmpty) {
      // package:markdown claims the parser position whenever the regex
      // matches and only advances when onMatch returns true — declining
      // the match outright would retry it forever (a whitespace-only body
      // like `$$ $$` would freeze the reply). Advance past the match by
      // hand instead: `advanceBy` keeps the text buffer's start where it
      // is, so the whole match flushes on as literal prose.
      parser.advanceBy(match[0]!.length);
      return false;
    }
    final element = md.Element.text('math', tex);
    element.attributes['display'] = display != null ? '1' : '0';
    parser.addNode(element);
    return true;
  }
}

class _MathBuilder extends MarkdownElementBuilder {
  Widget _buildMath(md.Element element, TextStyle? style) {
    final tex = element.textContent;
    final display = element.attributes['display'] == '1';
    final scrollable = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Math.tex(
        tex,
        mathStyle: display ? MathStyle.display : MathStyle.text,
        textStyle: style,
        // A malformed equation reads better as its own source than as the
        // package's red error box — the reply stays scannable.
        onErrorFallback: (_) => Text(tex, style: style),
      ),
    );
    if (display) {
      return Align(
        alignment: Alignment.center,
        heightFactor: 1.0,
        child: scrollable,
      );
    }
    return scrollable;
  }

  @override
  Widget visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) => _buildMath(element, preferredStyle ?? parentStyle);

  @override
  Widget visitElementAfter(md.Element element, TextStyle? preferredStyle) =>
      _buildMath(element, preferredStyle);
}
