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

  testWidgets('whitespace-only display math stays literal prose', (tester) async {
    // Regression: `$$ $$` matched the syntax but was declined in onMatch,
    // and package:markdown retries an unconsumed match forever — the
    // reply froze instead of rendering.
    await tester.pumpWidget(_render(r'empty: $$ $$ done'));
    expect(find.byType(Math), findsNothing);
    expect(find.textContaining(r'$$ $$'), findsOneWidget);
  });

  testWidgets('newline-only display math stays literal prose', (tester) async {
    await tester.pumpWidget(_render('a\n\$\$\n\$\$\nb'));
    expect(find.byType(Math), findsNothing);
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

  testWidgets('long formulas do not overflow in narrow columns', (
    tester,
  ) async {
    const longTex =
        r'\sum_{k=0}^{n} \binom{n}{k} x^{k} y^{n-k} = '
        r'(x + y)^{n} = a_0 + a_1 + a_2 + a_3 + a_4 + a_5';

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 200,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const MathBlock(piece: MathPiece(longTex, display: true)),
                const MathBlock(piece: MathPiece(longTex, display: false)),
                MarkdownBody(
                  data: '\$\$$longTex\$\$',
                  inlineSyntaxes: mathInlineSyntaxes,
                  builders: mathBuilders,
                ),
                MarkdownBody(
                  data: 'See \$$longTex\$ here',
                  inlineSyntaxes: mathInlineSyntaxes,
                  builders: mathBuilders,
                ),
              ],
            ),
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.byType(Math), findsNWidgets(4));
  });

  testWidgets('_MathBuilder inherits parent TextStyle for valid and fallback', (
    tester,
  ) async {
    const headingStyle = TextStyle(fontSize: 30, color: Colors.teal);
    const bodyStyle = TextStyle(fontSize: 22, color: Colors.purple);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: MarkdownBody(
              data: '# Title \$a + b\$\n\nBody \$\\unknowncmd{x}\$',
              inlineSyntaxes: mathInlineSyntaxes,
              builders: mathBuilders,
              styleSheet: MarkdownStyleSheet(h1: headingStyle, p: bodyStyle),
            ),
          ),
        ),
      ),
    );

    final mathWidgets = tester.widgetList<Math>(find.byType(Math)).toList();
    expect(mathWidgets, hasLength(2));
    expect(mathWidgets.first.textStyle?.fontSize, 30);
    expect(mathWidgets.first.textStyle?.color, Colors.teal);

    final fallbackText = tester.widget<Text>(find.text(r'\unknowncmd{x}'));
    expect(fallbackText.style?.fontSize, 22);
    expect(fallbackText.style?.color, Colors.purple);
  });

  testWidgets('MathBlock centers display math and start-aligns inline math', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 300,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MathBlock(piece: MathPiece('x^2', display: true)),
                MathBlock(piece: MathPiece('y^2', display: false)),
              ],
            ),
          ),
        ),
      ),
    );

    final mathFinder = find.byType(Math);
    expect(mathFinder, findsNWidgets(2));
    expect(tester.getCenter(mathFinder.at(0)).dx, closeTo(150.0, 1.0));
    expect(tester.getTopLeft(mathFinder.at(1)).dx, closeTo(0.0, 1.0));
  });

  testWidgets(
    'richProseWidgets keeps inline code-span math literal end-to-end',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: richProseWidgets(
                  text: r'Use `$x^2$` in code and real $e^{i\pi}+1=0$ here',
                  markdown: (chunk) => MarkdownBody(
                    data: chunk,
                    inlineSyntaxes: mathInlineSyntaxes,
                    builders: mathBuilders,
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
      expect(find.byType(Math), findsOneWidget);
      expect(find.textContaining(r'$x^2$'), findsOneWidget);
      expect(find.textContaining('`'), findsNothing);
      expect(find.textContaining(r'\pi'), findsNothing);
    },
  );
}
