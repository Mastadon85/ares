import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/render/genui_board.dart';

Widget _app({
  String id = 'board',
  required Future<Map<String, dynamic>> Function(String) load,
  Future<String> Function(String)? loadMarkdown,
  Future<void> Function(String)? send,
}) {
  return MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: GenuiBoard(
          id: id,
          loadBoard: load,
          loadMarkdown: loadMarkdown,
          markdown: (text) => Text('markdown: $text'),
          onIntent: send,
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('renders upstream blocks, nested sections and unknowns', (tester) async {
    final board = <String, dynamic>{
      'blocks': [
        {'type': 'heading', 'text': 'Trip'},
        {'type': 'text', 'text': '**Kyoto**'},
        {'type': 'callout', 'title': 'Tip', 'text': 'Take the train'},
        {'type': 'stat', 'label': 'Days', 'value': 3, 'unit': 'days'},
        {
          'type': 'table',
          'columns': ['Place', 'Cost'],
          'rows': [
            ['Kyoto', 42],
            {'Place': 'Nara', 'Cost': 12},
          ],
        },
        {
          'type': 'list',
          'ranked': true,
          'items': ['Temple', {'name': 'Garden', 'subtitle': 'Morning', 'value': 4.5}],
        },
        {'type': 'divider'},
        {
          'type': 'section',
          'title': 'Details',
          'collapsed': true,
          'children': [
            {
              'type': 'row',
              'children': [
                {'type': 'text', 'text': 'Hidden detail'},
                {'type': 'mystery', 'title': 'Unrecognized'},
              ],
            },
          ],
        },
      ],
    };
    await tester.pumpWidget(_app(load: (_) async => board));
    await tester.pumpAndSettle();
    expect(find.text('Trip'), findsOneWidget);
    expect(find.text('markdown: **Kyoto**'), findsOneWidget);
    expect(find.text('Tip'), findsOneWidget);
    expect(find.text('Days: 3 days'), findsOneWidget);
    expect(find.text('Kyoto'), findsOneWidget);
    expect(find.text('42'), findsOneWidget);
    expect(find.text('1. Temple'), findsOneWidget);
    expect(find.text('2. Garden — Morning · 4.5'), findsOneWidget);
    expect(find.byType(Divider), findsWidgets);
    expect(find.text('markdown: Hidden detail'), findsNothing);
    await tester.ensureVisible(find.text('Details'));
    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(find.text('markdown: Hidden detail'), findsOneWidget);
    expect(find.text('Unsupported block: mystery — Unrecognized'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('structured table and unsafe markdown remain inert', (tester) async {
    final seen = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: GenuiBoard(
          id: 'x',
          loadBoard: (_) async => {
            'blocks': [
              {'type': 'text', 'text': '![image](https://example.com/a.png)'},
              {'type': 'image', 'url': 'https://example.com/a.png', 'caption': 'Picture'},
              {
                'type': 'table',
                'columns': [{'id': 'city', 'label': 'City'}, {'id': 'count', 'label': 'Count'}],
                'rows': [
                  {'cells': {'city': {'text': 'Osaka'}, 'count': {'value': 7}}},
                ],
              },
            ],
          },
          markdown: (s) {
            seen.add(s);
            return Text(s);
          },
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(seen, isEmpty);
    expect(find.text('![image](https://example.com/a.png)'), findsOneWidget);
    expect(find.text('Unsupported block: image — Picture'), findsOneWidget);
    expect(find.text('Osaka'), findsOneWidget);
    expect(find.text('7'), findsOneWidget);
  });

  testWidgets('loading, failure, malformed envelope and board replacement', (tester) async {
    final first = Completer<Map<String, dynamic>>();
    final second = Completer<Map<String, dynamic>>();
    Future<Map<String, dynamic>> load(String id) => id == 'first' ? first.future : second.future;
    await tester.pumpWidget(_app(id: 'first', load: load));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.pumpWidget(_app(id: 'second', load: load));
    first.complete({'blocks': [{'type': 'heading', 'text': 'Old'}]});
    await tester.pump();
    expect(find.text('Old'), findsNothing);
    second.complete({'blocks': [{'type': 'heading', 'text': 'New'}]});
    await tester.pumpAndSettle();
    expect(find.text('New'), findsOneWidget);
    await tester.pumpWidget(_app(load: (_) async => throw StateError('offline')));
    await tester.pumpAndSettle();
    expect(find.text('Could not load board.'), findsOneWidget);
    await tester.pumpWidget(_app(load: (_) async => {'blocks': 'bad'}));
    await tester.pumpAndSettle();
    expect(find.text('Could not load board.'), findsOneWidget);
  });

  testWidgets('only sends safe bounded messages and gates concurrent taps', (tester) async {
    final pending = Completer<void>();
    final sent = <String>[];
    await tester.pumpWidget(_app(
      load: (_) async => {
        'blocks': [
          {'type': 'button', 'label': 'Ask', 'run': '  Tell me more  '},
          {
            'type': 'actions',
            'items': [
              {'label': 'Command', 'run': '/reset'},
              {'label': 'Reference', 'run': 'Read @file:secret'},
              {'label': 'Hidden command', 'run': '\u200b!ls'},
              {'label': 'Long', 'run': 'x' * 501},
              {'label': 'Link only', 'url': 'https://example.com'},
            ],
          },
        ],
        'follow_ups': [{'label': 'Next', 'run': 'Next question'}],
      },
      send: (message) {
        sent.add(message);
        return pending.future;
      },
    ));
    await tester.pumpAndSettle();
    for (final label in ['Command', 'Reference', 'Hidden command', 'Long', 'Link only']) {
      expect(tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, label)).onPressed, isNull);
    }
    await tester.tap(find.text('Ask'));
    await tester.pumpAndSettle();
    expect(find.text('Tell me more'), findsOneWidget);
    expect(sent, isEmpty);
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Next'));
    await tester.pump();
    expect(sent, ['Tell me more']);
    expect(find.text('Message refused: please wait before sending again.'), findsOneWidget);
    pending.complete();
    await tester.pump();
    await tester.tap(find.text('Next'));
    await tester.pump();
    expect(sent, hasLength(1));
  });

  testWidgets('failed delivery is visible and absent handler disables actions', (tester) async {
    final board = {
      'blocks': [{'type': 'button', 'label': 'Ask', 'run': 'Help'}],
    };
    await tester.pumpWidget(_app(load: (_) async => board, send: (_) async => throw StateError('offline')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ask'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send'));
    await tester.pumpAndSettle();
    expect(find.text('Message refused: could not send message.'), findsOneWidget);
    await tester.pumpWidget(_app(load: (_) async => board));
    await tester.pumpAndSettle();
    expect(tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Ask')).onPressed, isNull);
  });

  testWidgets('cancelling a board action does not send its prompt', (tester) async {
    final sent = <String>[];
    await tester.pumpWidget(_app(
      load: (_) async => {
        'blocks': [{'type': 'button', 'label': 'Show', 'run': 'Private request'}],
      },
      send: (message) async => sent.add(message),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Show'));
    await tester.pumpAndSettle();
    expect(find.text('Private request'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(sent, isEmpty);
  });

  testWidgets('caps nested blocks, lists and text without traversing cycles', (tester) async {
    final cycle = <String, dynamic>{'type': 'section', 'title': 'Loop'};
    cycle['children'] = [cycle];
    await tester.pumpWidget(_app(load: (_) async => {
      'blocks': [
        cycle,
        {'type': 'text', 'text': 'x' * 2100},
        {'type': 'list', 'items': List.generate(31, (i) => 'Item $i')},
      ],
    }));
    await tester.pumpAndSettle();
    expect(find.text('Nested content omitted.'), findsOneWidget);
    expect(find.text('markdown: ${'x' * 2000}…'), findsOneWidget);
    expect(find.text('Additional items omitted.'), findsOneWidget);
    expect(find.text('• Item 30'), findsNothing);
  });

  testWidgets('loads fallback only on request, preserving native cards', (tester) async {
    final request = Completer<String>();
    final ids = <String>[];
    await tester.pumpWidget(_app(
      id: 'abc123',
      load: (_) async => {
        'blocks': [
          {'type': 'heading', 'text': 'Native'},
          {'type': 'chart', 'title': 'Revenue'},
        ],
      },
      loadMarkdown: (id) {
        ids.add(id);
        return request.future;
      },
    ));
    await tester.pumpAndSettle();
    expect(ids, isEmpty);
    expect(find.text('Unsupported block: chart — Revenue'), findsOneWidget);
    await tester.tap(find.text('Load plain-text fallback'));
    await tester.pump();
    expect(ids, ['abc123']);
    expect(find.text('Loading plain-text fallback…'), findsOneWidget);
    request.complete('**Revenue** ![photo](https://example.com/a.png)');
    await tester.pumpAndSettle();
    expect(find.text('Native'), findsOneWidget);
    expect(find.text('Unsupported block: chart — Revenue'), findsOneWidget);
    expect(find.text('markdown: **Revenue** ！［photo］(https：／／example．com／a．png)'), findsOneWidget);
  });

  testWidgets('missing and failed fallbacks are visible', (tester) async {
    final board = {'blocks': [{'type': 'chart'}]};
    await tester.pumpWidget(_app(load: (_) async => board));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load plain-text fallback'));
    await tester.pump();
    expect(find.text('Plain-text fallback unavailable.'), findsOneWidget);
    await tester.pumpWidget(_app(
      load: (_) async => board,
      loadMarkdown: (_) async => throw StateError('offline'),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load plain-text fallback'));
    await tester.pumpAndSettle();
    expect(find.text('Could not load plain-text fallback.'), findsOneWidget);
  });

  testWidgets('ignores a fallback from a previous board', (tester) async {
    final pending = Completer<String>();
    Future<Map<String, dynamic>> load(String id) async => {
      'blocks': [{'type': 'chart', 'title': id}],
    };
    Future<String> fallback(String id) => pending.future;
    await tester.pumpWidget(_app(id: 'old', load: load, loadMarkdown: fallback));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load plain-text fallback'));
    await tester.pump();
    await tester.pumpWidget(_app(id: 'new', load: load, loadMarkdown: fallback));
    await tester.pumpAndSettle();
    pending.complete('Outdated');
    await tester.pump();
    expect(find.text('markdown: Outdated'), findsNothing);
    expect(find.text('Unsupported block: chart — new'), findsOneWidget);
  });

  testWidgets('accepts a 500 character prompt and handles disposal during delivery', (tester) async {
    final pending = Completer<void>();
    final sent = <String>[];
    await tester.pumpWidget(_app(
      load: (_) async => {
        'blocks': [{'type': 'button', 'label': 'Ask', 'run': 'x' * 500}],
      },
      send: (message) {
        sent.add(message);
        return pending.future;
      },
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ask'));
    await tester.pumpAndSettle();
    // Board messages are confirmed before they are sent.
    expect(find.text('Send this message?'), findsOneWidget);
    await tester.tap(find.text('Send'));
    await tester.pump();
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    pending.completeError(StateError('offline'));
    await tester.pump();
    expect(sent.single, hasLength(500));
    expect(tester.takeException(), isNull);
  });

  testWidgets('renders pie and donut chart blocks with legend and guards edge cases', (tester) async {
    final pieLabels = ['Core ETFs', 'Cash', 'Bonds', 'Individual stocks', 'Crypto'];
    await tester.pumpWidget(_app(
      id: 'pie-board',
      load: (_) async => {
        'blocks': [
          {
            'type': 'chart',
            'kind': 'pie',
            'title': 'Sample portfolio split',
            'x': pieLabels,
            'series': [
              {'name': 'Share', 'data': [40, 25, 15, 12, 8]},
            ],
            'unit': '%',
          },
        ],
      },
    ));
    await tester.pumpAndSettle();

    expect(find.text('Sample portfolio split'), findsOneWidget);
    expect(find.text('Load plain-text fallback'), findsNothing);
    final piePaints = tester
        .widgetList<CustomPaint>(
          find.descendant(of: find.byType(GenuiBoard), matching: find.byType(CustomPaint)),
        )
        .where((cp) => cp.painter != null)
        .toList();
    expect(piePaints, hasLength(1));
    expect(tester.getSize(find.byWidget(piePaints.single)), const Size(240, 240));
    for (var i = 0; i < pieLabels.length; i++) {
      expect(find.byKey(ValueKey('genui_pie_legend_row_$i')), findsOneWidget);
      expect(find.text(pieLabels[i]), findsOneWidget);
    }
    expect(find.byKey(ValueKey('genui_pie_legend_row_${pieLabels.length}')), findsNothing);
    for (final pct in ['40%', '25%', '15%', '12%', '8%']) {
      expect(find.text(pct), findsOneWidget);
    }
    expect(tester.takeException(), isNull);

    final donutLabels = ['Housing', 'Food', 'Other'];
    await tester.pumpWidget(_app(
      id: 'donut-board',
      load: (_) async => {
        'blocks': [
          {
            'type': 'chart',
            'kind': 'donut',
            'height': 180,
            'x': donutLabels,
            'series': [
              {'name': 'Monthly spend', 'data': [60, 30, 10]},
            ],
            'unit': r'$',
          },
        ],
      },
    ));
    await tester.pumpAndSettle();

    expect(find.text('Monthly spend'), findsOneWidget);
    expect(find.text('Load plain-text fallback'), findsNothing);
    final donutPaints = tester
        .widgetList<CustomPaint>(
          find.descendant(of: find.byType(GenuiBoard), matching: find.byType(CustomPaint)),
        )
        .where((cp) => cp.painter != null)
        .toList();
    expect(donutPaints, hasLength(1));
    expect(tester.getSize(find.byWidget(donutPaints.single)), const Size(180, 180));
    for (var i = 0; i < donutLabels.length; i++) {
      expect(find.byKey(ValueKey('genui_pie_legend_row_$i')), findsOneWidget);
      expect(find.text(donutLabels[i]), findsOneWidget);
    }
    expect(find.byKey(ValueKey('genui_pie_legend_row_${donutLabels.length}')), findsNothing);
    expect(find.text(r'$60'), findsOneWidget);
    expect(find.text('60%'), findsOneWidget);
    expect(find.text(r'$30'), findsOneWidget);
    expect(find.text('30%'), findsOneWidget);
    expect(find.text(r'$10'), findsOneWidget);
    expect(find.text('10%'), findsOneWidget);
    final otherSwatch = tester.widget<Container>(
      find.descendant(
        of: find.byKey(const ValueKey('genui_pie_legend_row_2')),
        matching: find.byType(Container),
      ),
    );
    expect((otherSwatch.decoration as BoxDecoration).color, const Color(0xFF9E9E9E));

    await tester.pumpWidget(_app(
      id: 'fallback-charts',
      load: (_) async => {
        'blocks': [
          {
            'type': 'chart',
            'kind': 'bar',
            'title': 'Unsupported bar',
            'x': ['A', 'B'],
            'series': [
              {'name': 'S', 'data': [1, 2]},
            ],
          },
          {
            'type': 'chart',
            'kind': 'pie',
            'title': 'Empty pie',
            'x': ['A', 'B'],
            'series': [
              {'name': 'S', 'data': [0, 0]},
            ],
          },
        ],
      },
    ));
    await tester.pumpAndSettle();

    expect(find.text('Unsupported block: chart — Unsupported bar'), findsOneWidget);
    expect(find.text('Unsupported block: chart — Empty pie'), findsOneWidget);
    expect(find.text('Load plain-text fallback'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sorts structured table rows when column headers are tapped', (tester) async {
    await tester.pumpWidget(_app(
      load: (_) async => {
        'blocks': [
          {
            'type': 'table',
            'title': 'Trips',
            'columns': [
              {'id': 'city', 'label': 'City'},
              {'id': 'cost', 'label': 'Cost', 'kind': 'currency'},
              {'id': 'date', 'label': 'Date', 'kind': 'date'},
            ],
            'rows': [
              {
                'cells': {
                  'city': {'text': 'osaka'},
                  'cost': {'text': r'$150', 'value': 150, 'kind': 'currency'},
                  'date': {'text': 'Feb 12', 'value': '2025-02-12', 'kind': 'date'},
                },
              },
              {
                'cells': {
                  'city': {'text': 'Tokyo'},
                  'cost': {'text': r'$30', 'value': 30, 'kind': 'currency'},
                  'date': {'text': 'Mar 20', 'value': '2025-03-20', 'kind': 'date'},
                },
              },
              {
                'cells': {
                  'city': {'text': 'Kyoto'},
                  'cost': {'text': r'$75', 'value': 75, 'kind': 'currency'},
                  'date': {'text': 'Jan 5', 'value': '2025-01-05', 'kind': 'date'},
                },
              },
            ],
          },
        ],
      },
    ));
    await tester.pumpAndSettle();

    List<String> renderedCityOrder() {
      final table = tester.widget<DataTable>(find.byType(DataTable));
      final labels = [
        for (final row in table.rows) (row.cells.first.child as Text).data!,
      ];
      for (var i = 0; i + 1 < labels.length; i++) {
        expect(
          tester.getTopLeft(find.text(labels[i])).dy,
          lessThan(tester.getTopLeft(find.text(labels[i + 1])).dy),
        );
      }
      return labels;
    }

    expect(renderedCityOrder(), ['osaka', 'Tokyo', 'Kyoto']);

    // City cycles ascending -> descending -> clear (back to the order as written).
    await tester.tap(find.text('City'));
    await tester.pumpAndSettle();
    expect(renderedCityOrder(), ['Kyoto', 'osaka', 'Tokyo']);

    await tester.tap(find.text('City'));
    await tester.pumpAndSettle();
    expect(renderedCityOrder(), ['Tokyo', 'osaka', 'Kyoto']);

    await tester.tap(find.text('City'));
    await tester.pumpAndSettle();
    expect(renderedCityOrder(), ['osaka', 'Tokyo', 'Kyoto']);

    // Cost cycles ascending -> descending -> clear.
    await tester.tap(find.text('Cost'));
    await tester.pumpAndSettle();
    expect(renderedCityOrder(), ['Tokyo', 'Kyoto', 'osaka']);

    await tester.tap(find.text('Cost'));
    await tester.pumpAndSettle();
    expect(renderedCityOrder(), ['osaka', 'Kyoto', 'Tokyo']);

    await tester.tap(find.text('Cost'));
    await tester.pumpAndSettle();
    expect(renderedCityOrder(), ['osaka', 'Tokyo', 'Kyoto']);

    // Date cycles ascending -> descending -> clear.
    await tester.tap(find.text('Date'));
    await tester.pumpAndSettle();
    expect(renderedCityOrder(), ['Kyoto', 'osaka', 'Tokyo']);

    await tester.tap(find.text('Date'));
    await tester.pumpAndSettle();
    expect(renderedCityOrder(), ['Tokyo', 'osaka', 'Kyoto']);

    await tester.tap(find.text('Date'));
    await tester.pumpAndSettle();
    expect(renderedCityOrder(), ['osaka', 'Tokyo', 'Kyoto']);

    expect(tester.takeException(), isNull);
  });

  testWidgets('merges pie slices past 8 into a single Other slice without repeating colors', (tester) async {
    Color swatchColor(int index) {
      final swatch = tester.widget<Container>(
        find.descendant(
          of: find.byKey(ValueKey('genui_pie_legend_row_$index')),
          matching: find.byType(Container),
        ),
      );
      return (swatch.decoration as BoxDecoration).color!;
    }

    await tester.pumpWidget(_app(
      id: 'ten-slices',
      load: (_) async => {
        'blocks': [
          {
            'type': 'chart',
            'kind': 'pie',
            'title': 'Ten categories',
            'x': ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J'],
            'series': [
              {'name': 'Count', 'data': [5, 30, 12, 25, 8, 2, 18, 1, 15, 10]},
            ],
          },
        ],
      },
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('genui_pie_legend_row_7')), findsOneWidget);
    expect(find.byKey(const ValueKey('genui_pie_legend_row_8')), findsNothing);
    final colors = [for (var i = 0; i < 8; i++) swatchColor(i)];
    expect(colors.toSet(), hasLength(8));
    expect(colors[7], const Color(0xFF9E9E9E));

    // Kept slices stay in input order, matching the web reference renderer.
    final expectedTop = ['B', 'C', 'D', 'E', 'G', 'I', 'J'];
    for (var i = 0; i < expectedTop.length; i++) {
      expect(
        find.descendant(
          of: find.byKey(ValueKey('genui_pie_legend_row_$i')),
          matching: find.text(expectedTop[i]),
        ),
        findsOneWidget,
      );
    }
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('genui_pie_legend_row_7')),
        matching: find.text('Other'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('genui_pie_legend_row_7')),
        matching: find.text('8'),
      ),
      findsOneWidget,
    );
    for (final merged in ['A', 'F', 'H']) {
      expect(find.text(merged), findsNothing);
    }

    // When 'Other' already exists among 9+ slices, merge into one 'Other' row.
    await tester.pumpWidget(_app(
      id: 'nine-with-other',
      load: (_) async => {
        'blocks': [
          {
            'type': 'chart',
            'kind': 'donut',
            'title': 'Existing Other',
            'x': ['Other', 'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H'],
            'series': [
              {'name': 'Count', 'data': [50, 20, 18, 16, 14, 12, 10, 8, 6]},
            ],
          },
        ],
      },
    ));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('genui_pie_legend_row_7')), findsOneWidget);
    expect(find.byKey(const ValueKey('genui_pie_legend_row_8')), findsNothing);
    expect(find.text('Other'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('genui_pie_legend_row_7')),
        matching: find.text('56'),
      ),
      findsOneWidget,
    );
    final mergedColors = [for (var i = 0; i < 8; i++) swatchColor(i)];
    expect(mergedColors.toSet(), hasLength(8));
    expect(mergedColors[7], const Color(0xFF9E9E9E));
    expect(find.text('H'), findsNothing);

    // Exactly 8 slices remain unmerged with 8 unique colors.
    final eightLabels = ['S1', 'S2', 'S3', 'S4', 'S5', 'S6', 'S7', 'S8'];
    await tester.pumpWidget(_app(
      id: 'eight-slices',
      load: (_) async => {
        'blocks': [
          {
            'type': 'chart',
            'kind': 'pie',
            'title': 'Eight categories',
            'x': eightLabels,
            'series': [
              {'name': 'Count', 'data': [1, 2, 3, 4, 5, 6, 7, 8]},
            ],
          },
        ],
      },
    ));
    await tester.pumpAndSettle();

    expect(find.text('Other'), findsNothing);
    for (final label in eightLabels) {
      expect(find.text(label), findsOneWidget);
    }
    expect({for (var i = 0; i < 8; i++) swatchColor(i)}, hasLength(8));
    expect(tester.takeException(), isNull);
  });

  testWidgets('formats chart values beyond int64 without overflowing', (tester) async {
    await tester.pumpWidget(_app(
      id: 'huge-values',
      load: (_) async => {
        'blocks': [
          {
            'type': 'chart',
            'kind': 'pie',
            'title': 'Huge values',
            'x': ['Alpha', 'Beta', 'Boundary'],
            'series': [
              {
                'name': 'Total',
                'data': [1e20, 1.5e20, 9223372036854775808.0],
              },
            ],
            'unit': r'$',
          },
        ],
      },
    ));
    await tester.pumpAndSettle();

    expect(find.text(r'$1e+20'), findsOneWidget);
    expect(find.text(r'$1.5e+20'), findsOneWidget);
    expect(find.text(r'$9.22e+18'), findsOneWidget);
    expect(find.textContaining('9223372036854775807'), findsNothing);
    expect(find.textContaining('-9223372036854775808'), findsNothing);

    await tester.pumpWidget(_app(
      id: 'normal-values',
      load: (_) async => {
        'blocks': [
          {
            'type': 'chart',
            'kind': 'pie',
            'title': 'Normal values',
            'x': ['Whole', 'Decimal', 'Large'],
            'series': [
              {'name': 'Total', 'data': [42, 42.5, 1000000]},
            ],
            'unit': r'$',
          },
        ],
      },
    ));
    await tester.pumpAndSettle();

    expect(find.text(r'$42'), findsOneWidget);
    expect(find.text(r'$42.5'), findsOneWidget);
    expect(find.text(r'$1000000'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('resets table sort state on board reload and preserves it on unrelated rebuilds', (tester) async {
    List<String> firstColumnOrder() {
      final table = tester.widget<DataTable>(find.byType(DataTable));
      return [
        for (final row in table.rows) (row.cells.first.child as Text).data!,
      ];
    }

    Future<Map<String, dynamic>> loadBoardA(String _) async => {
          'blocks': [
            {
              'type': 'table',
              'title': 'Trips',
              'columns': [
                {'id': 'city', 'label': 'City'},
                {'id': 'cost', 'label': 'Cost', 'kind': 'number'},
              ],
              'rows': [
                ['Osaka', 150],
                ['Tokyo', 30],
                ['Kyoto', 75],
              ],
            },
            {'type': 'mystery', 'title': 'Triggers fallback'},
          ],
        };

    await tester.pumpWidget(_app(
      id: 'board-a',
      load: loadBoardA,
      loadMarkdown: (_) async => 'Plain fallback',
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Cost'));
    await tester.pumpAndSettle();
    expect(tester.widget<DataTable>(find.byType(DataTable)).sortColumnIndex, 1);
    expect(firstColumnOrder(), ['Tokyo', 'Kyoto', 'Osaka']);

    // Unrelated rebuild inside GenuiBoard preserves the active sort.
    await tester.tap(find.text('Load plain-text fallback'));
    await tester.pumpAndSettle();
    expect(tester.widget<DataTable>(find.byType(DataTable)).sortColumnIndex, 1);
    expect(firstColumnOrder(), ['Tokyo', 'Kyoto', 'Osaka']);

    // Reloading a different board with the same column count resets sort.
    await tester.pumpWidget(_app(
      id: 'board-b',
      load: (_) async => {
        'blocks': [
          {
            'type': 'table',
            'title': 'Scores',
            'columns': [
              {'id': 'item', 'label': 'Item'},
              {'id': 'score', 'label': 'Score', 'kind': 'number'},
            ],
            'rows': [
              ['Z', 30],
              ['A', 10],
              ['M', 20],
            ],
          },
        ],
      },
    ));
    await tester.pumpAndSettle();

    final tableB = tester.widget<DataTable>(find.byType(DataTable));
    expect(tableB.sortColumnIndex, isNull);
    expect(tableB.sortAscending, isTrue);
    expect(firstColumnOrder(), ['Z', 'A', 'M']);

    // Reloading the same id with a new loadBoard returning identical schema also resets sort.
    await tester.tap(find.text('Score'));
    await tester.pumpAndSettle();
    expect(tester.widget<DataTable>(find.byType(DataTable)).sortColumnIndex, 1);
    expect(firstColumnOrder(), ['A', 'M', 'Z']);

    await tester.pumpWidget(_app(
      id: 'board-b',
      load: (_) async => {
        'blocks': [
          {
            'type': 'table',
            'title': 'Scores',
            'columns': [
              {'id': 'item', 'label': 'Item'},
              {'id': 'score', 'label': 'Score', 'kind': 'number'},
            ],
            'rows': [
              ['Z', 30],
              ['A', 10],
              ['M', 20],
            ],
          },
        ],
      },
    ));
    await tester.pumpAndSettle();

    final tableBReloaded = tester.widget<DataTable>(find.byType(DataTable));
    expect(tableBReloaded.sortColumnIndex, isNull);
    expect(tableBReloaded.sortAscending, isTrue);
    expect(firstColumnOrder(), ['Z', 'A', 'M']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('formats numeric table cells by column kind with adaptive decimals', (tester) async {
    await tester.pumpWidget(_app(
      id: 'formatted-table',
      load: (_) async => {
        'blocks': [
          {
            'type': 'table',
            'title': 'Metrics',
            'columns': [
              {'id': 'label', 'label': 'Label', 'kind': 'text'},
              {'id': 'usd', 'label': 'USD', 'kind': 'currency', 'unit': r'$'},
              {'id': 'eur', 'label': 'EUR', 'kind': 'currency', 'unit': 'EUR'},
              {'id': 'bad_unit', 'label': 'NoCurr', 'kind': 'currency', 'unit': 'kg'},
              {'id': 'num', 'label': 'Count', 'kind': 'number'},
              {'id': 'pct', 'label': 'Share', 'kind': 'percent'},
              {'id': 'bar', 'label': 'Bar', 'kind': 'bar'},
              {'id': 'date', 'label': 'Date', 'kind': 'date'},
            ],
            'rows': [
              {
                'cells': {
                  'label': {'value': 1440},
                  'usd': {'text': '1440', 'value': 1440},
                  'eur': {'value': 1440},
                  'bad_unit': {'value': 1440},
                  'num': {'value': 1440},
                  'pct': {'value': 12.5},
                  'bar': {'value': 1440},
                  'date': {'text': 'Feb 12', 'value': '2025-02-12'},
                },
              },
              {
                'cells': {
                  'label': {'text': 'Mid'},
                  'usd': {'value': 144.5},
                  'eur': {'value': 12.345},
                  'bad_unit': {'text': 'TBD'},
                  'num': {'value': 144.5},
                  'pct': {'value': 12},
                  'bar': {'value': 144.5},
                  'date': {'text': 'Mar 20', 'value': '2025-03-20'},
                },
              },
              {
                'cells': {
                  'label': {'text': 'Small'},
                  'usd': {'value': 12.345},
                  'eur': {'value': -1440},
                  'bad_unit': null,
                  'num': {'value': 12.345},
                  'pct': {'value': 12.345},
                  'bar': {'value': 1440},
                  'date': {'text': 'Apr 1', 'value': '2025-04-01'},
                },
              },
            ],
          },
          {
            'type': 'table',
            'title': 'Legacy',
            'columns': ['Item', 'Amount'],
            'rows': [
              ['Widget', 1440],
            ],
          },
        ],
      },
    ));
    await tester.pumpAndSettle();

    List<List<String>> tableRows(int index) {
      final table = tester.widget<DataTable>(find.byType(DataTable).at(index));
      return [
        for (final row in table.rows)
          [for (final cell in row.cells) (cell.child as Text).data!],
      ];
    }

    expect(tableRows(0), [
      ['1440', r'$1,440', '€1,440', '1,440', '1,440', '12.5%', '1,440', 'Feb 12'],
      ['Mid', r'$144.50', '€12.35', 'TBD', '144.5', '12.0%', '144.5', 'Mar 20'],
      ['Small', r'$12.35', '-€1,440', '–', '12.35', '12.3%', '1,440', 'Apr 1'],
    ]);
    // Legacy table (columns: string[]) keeps bare numeric rendering.
    expect(tableRows(1), [
      ['Widget', '1440'],
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('currency column without unit falls back to thousands separators', (tester) async {
    await tester.pumpWidget(_app(
      id: 'currency-no-unit',
      load: (_) async => {
        'blocks': [
          {
            'type': 'table',
            'columns': [
              {'id': 'cost', 'label': 'Cost', 'kind': 'currency'},
              {'id': 'pct', 'label': 'BigPct', 'kind': 'percent'},
            ],
            'rows': [
              [1440, 1440],
              [-1440, -12.5],
            ],
          },
        ],
      },
    ));
    await tester.pumpAndSettle();

    final table = tester.widget<DataTable>(find.byType(DataTable));
    final rows = [
      for (final row in table.rows)
        [for (final cell in row.cells) (cell.child as Text).data!],
    ];
    expect(rows, [
      ['1,440', '1,440.0%'],
      ['-1,440', '-12.5%'],
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('formats structured table numbers using the ambient locale', (tester) async {
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('de'),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('en'), Locale('de')],
      home: Scaffold(
        body: SingleChildScrollView(
          child: GenuiBoard(
            id: 'de-table',
            loadBoard: (_) async => {
              'blocks': [
                {
                  'type': 'table',
                  'columns': [
                    {'id': 'usd', 'label': 'USD', 'kind': 'currency', 'unit': r'$'},
                    {'id': 'eur', 'label': 'EUR', 'kind': 'currency', 'unit': 'EUR'},
                    {'id': 'num', 'label': 'Count', 'kind': 'number'},
                    {'id': 'pct', 'label': 'Share', 'kind': 'percent'},
                  ],
                  'rows': [
                    [144.5, 1440, 1440, 12.345],
                  ],
                },
              ],
            },
            markdown: (text) => Text(text),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    final table = tester.widget<DataTable>(find.byType(DataTable));
    final row = [
      for (final cell in table.rows.single.cells) (cell.child as Text).data!,
    ];
    // Normalize non-breaking spaces that intl inserts before currency/percent symbols in de.
    final normalized = [for (final s in row) s.replaceAll('\u00a0', ' ')];
    expect(normalized, [r'144,50 $', '1.440 €', '1.440', '12,3 %']);
    expect(tester.takeException(), isNull);
  });
}
