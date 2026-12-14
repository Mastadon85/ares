import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/render/math_markdown.dart';
import 'package:hermes_android/core/render/rich_blocks.dart';
import 'package:hermes_android/core/render/rich_transcript.dart';

// Issue #418: \$...\$ and \$\$...\$\$ must typeset in chat replies while
// code stays literal, malformed TeX degrades to source and currency text
// ("$5 and $10") is never swallowed as math.

Widget _render(String data) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(
      child: MarkdownBody(
        data: data,
        inlineSyntaxes: mathInlineSyntaxes,
        builders: mathBuilders,
      ),
    ),
  ),
);

void main() {
  testWidgets('inline math typesets and hides the source', (tester) async {
    await tester.pumpWidget(_render('Energy: \$E=mc^2\$ today'));
    expect(find.byType(Math), findsOneWidget);
    expect(find.textContaining(r'$E=mc'), findsNothing);
  });

  testWidgets('display math typesets', (tester) async {
    await tester.pumpWidget(_render(r'$$\frac{a}{b}$$'));
    expect(find.byType(Math), findsOneWidget);
    expect(find.textContaining(r'\frac'), findsNothing);
  });

  testWidgets('math inside inline code stays literal', (tester) async {
    await tester.pumpWidget(_render(r'Use `$x$` in code'));
    expect(find.byType(Math), findsNothing);
    expect(find.textContaining(r'`$x$`'), findsNothing);
    expect(find.textContaining(r'$x$'), findsOneWidget);
  });

  testWidgets('math inside a fenced block stays literal', (tester) async {
    await tester.pumpWidget(_render('```\n\$x\$\n```'));
    expect(find.byType(Math), findsNothing);
    expect(find.textContaining(r'$x$'), findsOneWidget);
  });

  testWidgets('malformed TeX falls back to the source', (tester) async {
    await tester.pumpWidget(_render(r'$\unknowncmd{x}$'));
    // The Math widget stays mounted but renders its own source text,
    // not the package's red error box.
    expect(find.byType(Math), findsOneWidget);
    expect(find.textContaining(r'\unknowncmd{x}'), findsOneWidget);
  });

  testWidgets('currency amounts are not math', (tester) async {
    await tester.pumpWidget(_render(r'costs $5 and $10 total'));
    expect(find.byType(Math), findsNothing);
    expect(find.textContaining(r'costs $5 and $10 total'), findsOneWidget);
  });

  testWidgets('empty dollar pair is not math', (tester) async {
    await tester.pumpWidget(_render(r'zero: $$ here'));
    expect(find.byType(Math), findsNothing);
  });

  // The transcript's piece splitter claims $..$/$$..$$ into MathPieces
  // before markdown runs, so MathBlock is the real chat path (#418).
  testWidgets('MathBlock typesets a valid expression', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MathBlock(piece: MathPiece(r'e^{i\pi}+1=0', display: false)),
        ),
      ),
    );
    expect(find.byType(Math), findsOneWidget);
    expect(find.textContaining(r'\pi'), findsNothing);
    expect(find.byKey(const Key('math-expression')), findsNothing);
  });

  testWidgets('MathBlock keeps the labelled source for malformed TeX', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MathBlock(piece: MathPiece(r'\unknowncmd{x}', display: true)),
        ),
      ),
    );
    expect(find.byKey(const Key('math-expression')), findsOneWidget);
    expect(find.text(r'\unknowncmd{x}'), findsOneWidget);
  });
}
