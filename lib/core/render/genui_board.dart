import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'render_contract.dart';

/// Renders a Hermes GenUI board. [markdown] is a trusted, local renderer; it
/// must not itself fetch resources or execute links.
class GenuiBoard extends StatefulWidget {
  const GenuiBoard({
    super.key,
    required this.id,
    required this.loadBoard,
    required this.markdown,
    this.loadMarkdown,
    this.onIntent,
  });

  final String id;
  final Future<Map<String, dynamic>> Function(String) loadBoard;
  final Widget Function(String) markdown;
  final Future<String> Function(String)? loadMarkdown;
  final Future<void> Function(String)? onIntent;

  @override
  State<GenuiBoard> createState() => _GenuiBoardState();
}

class _GenuiBoardState extends State<GenuiBoard> {
  late Future<Map<String, dynamic>> _board;
  String? _actionError;
  int _generation = 0;
  final Stopwatch _clock = Stopwatch()..start();
  int? _lastAcceptedAt;
  bool _inFlight = false;
  bool _fallbackLoading = false;
  int _fallbackGeneration = 0;
  String? _fallbackText;
  String? _fallbackError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _generation++;
    _actionError = null;
    _clearFallback();
    _board = Future.sync(() => widget.loadBoard(widget.id));
  }

  void _clearFallback() {
    _fallbackGeneration++;
    _fallbackLoading = false;
    _fallbackText = null;
    _fallbackError = null;
  }

  @override
  void didUpdateWidget(covariant GenuiBoard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id || oldWidget.loadBoard != widget.loadBoard) {
      _load();
    } else if (oldWidget.loadMarkdown != widget.loadMarkdown) {
      _clearFallback();
    }
  }

  Future<void> _loadFallback() async {
    if (_fallbackLoading) return;
    final load = widget.loadMarkdown;
    if (load == null) {
      setState(() => _fallbackError = 'Plain-text fallback unavailable.');
      return;
    }
    final generation = _fallbackGeneration;
    setState(() {
      _fallbackLoading = true;
      _fallbackError = null;
    });
    try {
      final result = await load(widget.id);
      if (mounted && generation == _fallbackGeneration) {
        setState(() {
          _fallbackLoading = false;
          _fallbackText = result.isEmpty
              ? null
              : result.length > 12000
                  ? '${result.substring(0, 12000)}…'
                  : result;
          _fallbackError = result.isEmpty ? 'Plain-text fallback unavailable.' : null;
        });
      }
    } catch (_) {
      if (mounted && generation == _fallbackGeneration) {
        setState(() {
          _fallbackLoading = false;
          _fallbackError = 'Could not load plain-text fallback.';
        });
      }
    }
  }

  String _safeFallback(String value) {
    const limit = 12000;
    final bounded = value.length > limit ? '${value.substring(0, limit)}…' : value;
    const replacements = {
      '[': '［', ']': '］', '<': '＜', '>': '＞', '!': '！',
      ':': '：', '/': '／', '\\': '＼', '@': '＠', '.': '．',
    };
    return bounded.replaceAllMapped(
      RegExp(r'[\[\]<>!:./\\@]'),
      (match) => replacements[match[0]]!,
    );
  }

  Future<void> _send(String message) async {
    final now = _clock.elapsedMilliseconds;
    if (_inFlight ||
        (_lastAcceptedAt != null && now - _lastAcceptedAt! < intentThrottleMs)) {
      setState(() => _actionError = 'Message refused: please wait before sending again.');
      return;
    }
    _inFlight = true;
    final generation = _generation;
    final deliver = widget.onIntent;
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Send this message?'),
          content: SingleChildScrollView(child: SelectableText(message.trim())),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Send'),
            ),
          ],
        ),
      );
      if (!mounted ||
          generation != _generation ||
          confirmed != true ||
          deliver == null ||
          deliver != widget.onIntent) {
        return;
      }
      _lastAcceptedAt = _clock.elapsedMilliseconds;
      await deliver(message.trim());
      if (mounted && generation == _generation && _actionError != null) {
        setState(() => _actionError = null);
      }
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _actionError = 'Message refused: could not send message.');
      }
    } finally {
      _inFlight = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: _board,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError || snapshot.data?['blocks'] is! List) {
          return const Text('Could not load board.');
        }
        final renderer = _BoardRenderer(
          context,
          widget.markdown,
          widget.onIntent == null ? null : _send,
          boardGeneration: _generation,
        );
        final board = snapshot.data!;
        final content = renderer.blocks(board['blocks'], 0);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            ...content,
            if (board['follow_ups'] != null)
              renderer.actions(board['follow_ups']),
            if (renderer.hasUnsupported) ...[
              OutlinedButton(
                onPressed: _fallbackLoading ? null : _loadFallback,
                child: const Text('Load plain-text fallback'),
              ),
              if (_fallbackLoading) const Text('Loading plain-text fallback…'),
              if (_fallbackError != null) Text(_fallbackError!),
              if (_fallbackText != null) widget.markdown(_safeFallback(_fallbackText!)),
            ],
            if (_actionError != null) Text(_actionError!),
          ],
        );
      },
    );
  }
}

class _BoardRenderer {
  _BoardRenderer(
    this.context,
    this.markdown,
    this.send, {
    required this.boardGeneration,
  });

  final BuildContext context;
  final Widget Function(String) markdown;
  final Future<void> Function(String)? send;
  final int boardGeneration;
  static const int maxItems = 30;
  static const int maxDepth = 6;
  static const int maxText = 2000;
  int remaining = 200;
  int remainingTableCells = 1200;
  int tableIndex = 0;
  bool hasUnsupported = false;

  String text(Object? value, [int limit = maxText]) {
    if (value is! String && value is! num) return '';
    final s = value.toString();
    return s.length > limit ? '${s.substring(0, limit)}…' : s;
  }

  String first(Map block, List<String> keys) {
    for (final key in keys) {
      final value = text(block[key]);
      if (value.trim().isNotEmpty) return value;
    }
    return '';
  }

  List? firstList(Map block, List<String> keys) {
    for (final key in keys) {
      if (block[key] is List) return block[key] as List;
    }
    return null;
  }

  Widget prose(Object? value) {
    final s = text(value);
    // Keep potentially active markdown (links, images, HTML, autolinks) inert.
    if (RegExp(r'[\[\]<>!:./\\@]').hasMatch(s)) return Text(s);
    return markdown(s);
  }

  List<Widget> blocks(Object? value, int depth) {
    if (value is! List) return [const Text('Invalid block list.')];
    if (depth > maxDepth) return [const Text('Nested content omitted.')];
    final result = <Widget>[];
    var count = 0;
    for (final block in value) {
      if (count >= maxItems || remaining <= 0) {
        result.add(const Text('Additional content omitted.'));
        break;
      }
      count++;
      remaining--;
      result.add(Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: render(block, depth),
      ));
    }
    return result;
  }

  Widget render(Object? raw, int depth) {
    if (raw is! Map) {
      hasUnsupported = true;
      return const Text('Unsupported block.');
    }
    final kind = text(raw['type'], 80);
    switch (kind) {
      case 'heading':
        return Text(text(raw['text']), style: Theme.of(context).textTheme.titleLarge);
      case 'text':
        return prose(raw['text']);
      case 'callout':
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (first(raw, ['title']).isNotEmpty)
                Text(text(raw['title']), style: Theme.of(context).textTheme.titleMedium),
              prose(raw['text']),
            ]),
          ),
        );
      case 'divider':
        return const Divider();
      case 'stat':
        return stat(raw);
      case 'kpis':
        final items = raw['items'];
        if (items is! List) return fallback(raw);
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (final item in items.take(maxItems))
            item is Map ? stat(item) : const Text('Invalid stat.'),
          if (items.length > maxItems) const Text('Additional items omitted.'),
        ]);
      case 'list':
        return list(raw);
      case 'chart':
        return chart(raw);
      case 'table':
        return table(raw);
      case 'button':
        return action(raw);
      case 'actions':
        return actions(raw['items']);
      case 'section':
      case 'row':
      case 'grid':
      case 'columns':
        final children = firstList(raw, ['children', 'items', 'blocks', 'content']);
        if (children == null) return fallback(raw);
        final contents = blocks(children, depth + 1);
        final title = first(raw, ['title', 'label']);
        if (kind == 'section' && raw['collapsed'] == true) {
          return ExpansionTile(
            title: Text(title.isEmpty ? 'Details' : title),
            children: contents,
          );
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (title.isNotEmpty)
            Text(title, style: Theme.of(context).textTheme.titleMedium),
          ...contents,
        ]);
      case 'tabs':
        final tabs = raw['tabs'];
        if (tabs is! List) return fallback(raw);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (final tab in tabs.take(maxItems))
            if (tab is Map)
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(first(tab, ['label']), style: Theme.of(context).textTheme.titleMedium),
                ...blocks(tab['children'], depth + 1),
              ])
            else
              const Text('Invalid tab.'),
          if (tabs.length > maxItems) const Text('Additional tabs omitted.'),
        ]);
      default:
        return fallback(raw);
    }
  }

  Widget stat(Map raw) {
    final label = first(raw, ['label', 'title']);
    final value = text(raw['value']);
    final unit = text(raw['unit'], 80);
    return Text('$label: ${value.isEmpty ? 'no data' : '$value${unit.isEmpty ? '' : ' $unit'}'}');
  }

  Widget list(Map raw) {
    final items = firstList(raw, ['items', 'rows']);
    if (items == null) return fallback(raw);
    final title = first(raw, ['title']);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (title.isNotEmpty) Text(title, style: Theme.of(context).textTheme.titleMedium),
      for (var i = 0; i < items.length && i < maxItems; i++)
        listItem(items[i], i, raw['ranked'] == true),
      if (items.length > maxItems) const Text('Additional items omitted.'),
    ]);
  }

  Widget listItem(Object? item, int index, bool ranked) {
    final prefix = ranked ? '${index + 1}.' : '•';
    if (item is String) return Text('$prefix ${text(item)}');
    if (item is! Map) return Text('$prefix Unsupported item');
    final name = first(item, ['title', 'name', 'label', 'text']);
    final subtitle = first(item, ['subtitle']);
    final value = first(item, ['value', 'price', 'rating', 'score', 'meta', 'badge']);
    return Text('$prefix $name${subtitle.isEmpty ? '' : ' — $subtitle'}${value.isEmpty ? '' : ' · $value'}');
  }

  Widget chart(Map raw) {
    final chartKind = text(raw['kind'], 80).trim().toLowerCase();
    if (chartKind != 'pie' && chartKind != 'donut') return fallback(raw);
    final rawX = raw['x'];
    final rawSeries = raw['series'];
    if (rawX is! List || rawSeries is! List || rawSeries.isEmpty) {
      return fallback(raw);
    }
    final firstSeries = rawSeries.first;
    if (firstSeries is! Map) return fallback(raw);
    final rawData = firstSeries['data'];
    if (rawData is! List) return fallback(raw);

    final count = math.min(math.min(rawX.length, rawData.length), maxItems);
    final entries = <({String label, double value})>[];
    var total = 0.0;
    for (var i = 0; i < count; i++) {
      final rawValue = rawData[i];
      if (rawValue is! num || !rawValue.isFinite || rawValue <= 0) continue;
      final label = text(rawX[i]);
      final value = rawValue.toDouble();
      entries.add((label: label, value: value));
      total += value;
    }
    if (entries.isEmpty || total <= 0) return fallback(raw);

    final slices = <_PieSlice>[];
    if (entries.length > _piePalette.length) {
      final named = [
        for (var i = 0; i < entries.length; i++)
          if (entries[i].label != 'Other') (index: i, entry: entries[i]),
      ]..sort((a, b) {
          final cmp = b.entry.value.compareTo(a.entry.value);
          return cmp != 0 ? cmp : a.index.compareTo(b.index);
        });
      final keepCount = _piePalette.length - 1;
      final keepIndexes = <int>{
        for (var i = 0; i < keepCount && i < named.length; i++) named[i].index,
      };
      var otherValue = 0.0;
      for (final entry in entries) {
        if (entry.label == 'Other') otherValue += entry.value;
      }
      // The web reference keeps the top slices in input order
      // (`shown = slices.filter(s => kept.has(s))`) and assigns palette
      // colors by position, so replay the kept set through `entries`
      // instead of emitting them in sorted-descending order.
      var palettePos = 0;
      for (var i = 0; i < entries.length; i++) {
        if (keepIndexes.contains(i)) {
          slices.add(_PieSlice(
            label: entries[i].label,
            value: entries[i].value,
            color: _piePalette[palettePos++],
          ));
        } else if (entries[i].label != 'Other') {
          otherValue += entries[i].value;
        }
      }
      if (otherValue > 0) {
        slices.add(_PieSlice(
          label: 'Other',
          value: otherValue,
          color: _pieOtherColor,
        ));
      }
    } else {
      for (final entry in entries) {
        final color = entry.label == 'Other'
            ? _pieOtherColor
            : _piePalette[slices.length % _piePalette.length];
        slices.add(_PieSlice(label: entry.label, value: entry.value, color: color));
      }
    }

    final rawTitle = first(raw, ['title']);
    final seriesName = first(firstSeries, ['name']);
    final title = rawTitle.isNotEmpty
        ? rawTitle
        : (seriesName.isNotEmpty ? seriesName : 'Chart');
    final seriesUnit = text(firstSeries['unit'], 40).trim();
    final chartUnit = text(raw['unit'], 40).trim();
    final unit = seriesUnit.isNotEmpty ? seriesUnit : chartUnit;
    final rawHeight = raw['height'];
    final size = rawHeight is num && rawHeight.isFinite
        ? rawHeight.toDouble().clamp(120.0, 480.0)
        : 240.0;

    return _PieChartBlock(
      title: title,
      seriesName: seriesName,
      unit: unit,
      donut: chartKind == 'donut',
      size: size,
      total: total,
      slices: slices,
    );
  }

  Widget table(Map raw) {
    final columns = raw['columns'];
    final rows = raw['rows'];
    if (columns is! List || columns.isEmpty || rows is! List) return fallback(raw);
    final cols = columns.take(8).toList();
    final rowCount = (remainingTableCells ~/ cols.length).clamp(0, maxItems);
    final visibleRows = rows.take(rowCount).toList();
    remainingTableCells -= visibleRows.length * cols.length;
    final omitted = columns.length > 8 || rows.length > visibleRows.length;
    if (omitted) hasUnsupported = true;
    final title = first(raw, ['caption', 'title']);
    String cell(Object? value) {
      if (value is Map) return text(value['text'] ?? value['value']);
      return value == null ? '–' : text(value);
    }

    if (cols.every((col) => col is Map)) {
      final locale = Localizations.localeOf(context).toString();
      final parsedCols = [
        for (final col in cols.cast<Map>())
          _TableColumn(
            id: col['id'],
            label: first(col, ['label', 'id']),
            kind: text(col['kind'], 40).trim().toLowerCase(),
            unit: text(col['unit'], 12).trim(),
          ),
      ];
      final parsedRows = [
        for (final row in visibleRows)
          _TableRow(
            cells: [
              for (var i = 0; i < parsedCols.length; i++)
                () {
                  final col = parsedCols[i];
                  final rawCell = row is List
                      ? (i < row.length ? row[i] : '')
                      : row is Map
                          ? (row['cells'] is Map
                              ? (row['cells'] as Map)[col.id]
                              : row[col.id])
                          : '';
                  final display = _formatTableCell(
                    rawCell,
                    col,
                    cell,
                    locale: locale,
                  );
                  return _TableCellData(
                    display: display,
                    sortKey: _parseSortKey(rawCell, display, col.kind),
                  );
                }(),
            ],
          ),
      ];
      return _SortableTable(
        key: ValueKey('genui_table_${boardGeneration}_${tableIndex++}'),
        title: title,
        columns: parsedCols,
        rows: parsedRows,
        omitted: omitted,
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (title.isNotEmpty) Text(title, style: Theme.of(context).textTheme.titleMedium),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          columns: [
            for (final col in cols)
              DataColumn(label: Text(col is Map ? first(col, ['label', 'id']) : text(col))),
          ],
          rows: [
            for (final row in visibleRows)
              DataRow(cells: [
                for (var i = 0; i < cols.length; i++)
                  DataCell(Text(cell(
                    row is List
                        ? (i < row.length ? row[i] : '')
                        : row is Map
                            ? (cols[i] is Map
                                ? (row['cells'] is Map ? (row['cells'] as Map)[(cols[i] as Map)['id']] : row[(cols[i] as Map)['id']])
                                : row[cols[i]])
                            : '',
                  ))),
              ]),
          ],
        ),
      ),
      if (omitted)
        const Text('Additional table data omitted.'),
    ]);
  }

  bool safeMessage(Object? value) {
    if (value is! String || value.length > maxText ||
        value.trim().isEmpty || value.trim().length > maxIntentLength) {
      return false;
    }
    // Refuse control and Unicode format characters, including invisible
    // prefixes that can hide commands from a visual inspection.
    for (final c in value.runes) {
      if (c <= 0x1f || (c >= 0x7f && c <= 0x9f) ||
          c == 0xad || (c >= 0x600 && c <= 0x605) || c == 0x61c ||
          c == 0x6dd || c == 0x70f || (c >= 0x890 && c <= 0x891) ||
          c == 0x8e2 || c == 0x180e || (c >= 0x200b && c <= 0x200f) ||
          (c >= 0x202a && c <= 0x202e) || (c >= 0x2060 && c <= 0x206f) ||
          c == 0xfeff || (c >= 0xfff9 && c <= 0xfffb) || c == 0x110bd ||
          c == 0x110cd || (c >= 0x13430 && c <= 0x1343f) ||
          (c >= 0x1bca0 && c <= 0x1bca3) || (c >= 0x1d173 && c <= 0x1d17a) ||
          c == 0xe0001 || (c >= 0xe0020 && c <= 0xe007f)) {
        return false;
      }
    }
    final s = value.trim();
    return !RegExp(r'^[/@!]|@\w[\w-]*:|@(?:diff|staged)\b', caseSensitive: false).hasMatch(s);
  }

  Widget action(Object? raw) {
    if (raw is! Map) return const Text('Unsupported action.');
    final label = first(raw, ['label', 'text']);
    final message = raw['run'] ?? raw['ask'] ?? raw['message'];
    final enabled = label.isNotEmpty && safeMessage(message) && send != null;
    return OutlinedButton(
      onPressed: enabled ? () => send!(message as String) : null,
      child: Text(label.isEmpty ? 'Unsupported action' : label),
    );
  }

  Widget actions(Object? raw) {
    if (raw is! List) return const Text('Unsupported actions.');
    return Wrap(spacing: 8, runSpacing: 4, children: [
      for (final item in raw.take(maxItems)) action(item),
      if (raw.length > maxItems) const Text('Additional actions omitted.'),
    ]);
  }

  Widget fallback(Map raw) {
    hasUnsupported = true;
    final kind = text(raw['type'], 80);
    final description = first(raw, ['title', 'label', 'text', 'caption']);
    return Text('Unsupported block${kind.isEmpty ? '' : ': $kind'}${description.isEmpty ? '' : ' — $description'}');
  }
}

const _piePalette = <Color>[
  Color(0xFF4F7CFF),
  Color(0xFFF59E0B),
  Color(0xFF10B981),
  Color(0xFF8B5CF6),
  Color(0xFF06B6D4),
  Color(0xFFEF4444),
  Color(0xFF84CC16),
  Color(0xFFEC4899),
];

const _pieOtherColor = Color(0xFF9E9E9E);

class _PieSlice {
  const _PieSlice({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final double value;
  final Color color;
}

class _PieChartBlock extends StatelessWidget {
  const _PieChartBlock({
    required this.title,
    required this.seriesName,
    required this.unit,
    required this.donut,
    required this.size,
    required this.total,
    required this.slices,
  });

  final String title;
  final String seriesName;
  final String unit;
  final bool donut;
  final double size;
  final double total;
  final List<_PieSlice> slices;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final valuesAreShares = unit == '%';
    final showSeriesHeader = seriesName.isNotEmpty && seriesName != title;

    Widget buildLegend() {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showSeriesHeader)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(seriesName, style: theme.textTheme.bodySmall),
            ),
          for (var i = 0; i < slices.length; i++)
            Padding(
              key: ValueKey('genui_pie_legend_row_$i'),
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: slices[i].color,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      slices[i].label,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (valuesAreShares)
                    Text(_formatChartValue(slices[i].value, '%'))
                  else ...[
                    Text(_formatChartValue(slices[i].value, unit)),
                    const SizedBox(width: 8),
                    Text(
                      _formatSharePct(slices[i].value / total),
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
        ],
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final effectiveSize = math.min(size, constraints.maxWidth);
                final chartDrawing = SizedBox(
                  width: effectiveSize,
                  height: effectiveSize,
                  child: CustomPaint(
                    painter: _PieChartPainter(
                      slices: slices,
                      total: total,
                      donut: donut,
                    ),
                  ),
                );
                final sideBySide =
                    constraints.maxWidth >= 440 &&
                    constraints.maxWidth >= effectiveSize + 180;
                if (sideBySide) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      chartDrawing,
                      const SizedBox(width: 16),
                      Expanded(child: buildLegend()),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Center(child: chartDrawing),
                    const SizedBox(height: 12),
                    buildLegend(),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _PieChartPainter extends CustomPainter {
  const _PieChartPainter({
    required this.slices,
    required this.total,
    required this.donut,
  });

  // Geometry ratios matching PieChart.tsx (BOX=168, OUTER=80, HOLE=52).
  static const double _outerRatio = 80.0 / 168.0;
  static const double _holeRatio = 52.0 / 168.0;

  final List<_PieSlice> slices;
  final double total;
  final bool donut;

  @override
  void paint(Canvas canvas, Size size) {
    if (slices.isEmpty || total <= 0) return;
    final diameter = math.min(size.width, size.height);
    if (diameter <= 0) return;
    final center = Offset(size.width / 2, size.height / 2);
    final outerRadius = diameter * _outerRatio;
    final innerRadius = donut ? diameter * _holeRatio : 0.0;

    var startAngle = -math.pi / 2;
    const fullTurn = 2 * math.pi;

    for (final slice in slices) {
      final sweep = (slice.value / total) * fullTurn;
      if (sweep <= 0) continue;
      if (donut) {
        final ringWidth = outerRadius - innerRadius;
        final midRadius = innerRadius + ringWidth / 2;
        final paint = Paint()
          ..color = slice.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = ringWidth
          ..strokeCap = StrokeCap.butt;
        if (sweep >= fullTurn - 1e-6) {
          canvas.drawCircle(center, midRadius, paint);
        } else {
          canvas.drawArc(
            Rect.fromCircle(center: center, radius: midRadius),
            startAngle,
            sweep,
            false,
            paint,
          );
        }
      } else {
        final paint = Paint()
          ..color = slice.color
          ..style = PaintingStyle.fill;
        if (sweep >= fullTurn - 1e-6) {
          canvas.drawCircle(center, outerRadius, paint);
        } else {
          canvas.drawArc(
            Rect.fromCircle(center: center, radius: outerRadius),
            startAngle,
            sweep,
            true,
            paint,
          );
        }
      }
      startAngle += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _PieChartPainter oldDelegate) {
    if (oldDelegate.donut != donut ||
        oldDelegate.total != total ||
        oldDelegate.slices.length != slices.length) {
      return true;
    }
    for (var i = 0; i < slices.length; i++) {
      if (oldDelegate.slices[i].value != slices[i].value ||
          oldDelegate.slices[i].color != slices[i].color) {
        return true;
      }
    }
    return false;
  }
}

const double _int64AbsBound = 9223372036854775808.0; // 2^63

String _formatChartNumber(double value) {
  if (!value.isFinite) return value.toString();
  if (value.abs() >= _int64AbsBound) {
    final exp = value.toStringAsExponential(2);
    final eIndex = exp.indexOf('e');
    var mantissa = exp.substring(0, eIndex);
    while (mantissa.contains('.') &&
        (mantissa.endsWith('0') || mantissa.endsWith('.'))) {
      mantissa = mantissa.substring(0, mantissa.length - 1);
    }
    return '$mantissa${exp.substring(eIndex)}';
  }
  if (value == value.truncateToDouble()) {
    return value.toInt().toString();
  }
  var formatted = value.toStringAsFixed(2);
  while (formatted.contains('.') &&
      (formatted.endsWith('0') || formatted.endsWith('.'))) {
    formatted = formatted.substring(0, formatted.length - 1);
  }
  return formatted;
}

String _formatChartValue(double value, String unit) {
  final number = _formatChartNumber(value);
  if (unit.isEmpty) return number;
  if (unit == '%') return '$number%';
  if (unit == r'$' || unit == '€' || unit == '£' || unit == '¥' || unit == '₹') {
    return '$unit$number';
  }
  return '$number $unit';
}

String _formatSharePct(double share) {
  final pct = share * 100;
  if (pct < 10) {
    final s = pct.toStringAsFixed(1);
    return '${s.endsWith('.0') ? s.substring(0, s.length - 2) : s}%';
  }
  return '${pct.round()}%';
}

const _currencySymbols = <String>{
  r'$',
  '€',
  '£',
  '¥',
  '₹',
  '₩',
};

const _currencyCodes = <String>{
  'USD',
  'EUR',
  'GBP',
  'JPY',
  'INR',
  'CNY',
  'KRW',
  'CAD',
  'AUD',
  'CHF',
  'NZD',
  'SEK',
  'NOK',
  'DKK',
  'PLN',
  'BRL',
  'MXN',
  'SGD',
  'HKD',
};

int _tableFractionDigits(num value) {
  final abs = value.abs();
  return abs >= 1000 ? 0 : abs >= 100 ? 1 : 2;
}

String _formatTableNumber(num value, {String? locale}) {
  final format = NumberFormat.decimalPattern(locale)
    ..minimumFractionDigits = 0
    ..maximumFractionDigits = _tableFractionDigits(value);
  return format.format(value);
}

// The web reference (`formatAmount`) recognizes currency symbols plus scale
// suffixes (e.g. `₹Cr`, `$M`) with `abs >= 1000 ? 0 : scale ? 1 : 2`
// decimals. Scale-unit suffixes are not yet handled here; ISO currency codes
// (USD, EUR, …) are an intentional Dart-side extension.
String _formatTableCurrency(num value, String unit, {String? locale}) {
  final digits = value.abs() >= 1000 ? 0 : 2;
  final NumberFormat format;
  if (_currencySymbols.contains(unit)) {
    format = NumberFormat.currency(
      locale: locale,
      symbol: unit,
      decimalDigits: digits,
    );
  } else {
    final upper = unit.toUpperCase();
    if (!_currencyCodes.contains(upper)) {
      return _formatTableNumber(value, locale: locale);
    }
    format = NumberFormat.simpleCurrency(
      locale: locale,
      name: upper,
      decimalDigits: digits,
    );
  }
  return format.format(value);
}

String _formatTablePercent(num value, {String? locale}) {
  final format = NumberFormat.percentPattern(locale)
    ..minimumFractionDigits = 1
    ..maximumFractionDigits = 1;
  return format.format(value / 100);
}

String _formatTableCell(
  Object? rawCell,
  _TableColumn col,
  String Function(Object?) fallbackText, {
  String? locale,
}) {
  final rawValue = rawCell is Map ? rawCell['value'] : rawCell;
  if (rawValue is num && rawValue.isFinite) {
    switch (col.kind) {
      case 'currency':
        return _formatTableCurrency(rawValue, col.unit, locale: locale);
      case 'percent':
        return _formatTablePercent(rawValue, locale: locale);
      case 'number':
      case 'bar':
        return _formatTableNumber(rawValue, locale: locale);
    }
  }
  return fallbackText(rawCell);
}

class _TableColumn {
  const _TableColumn({
    required this.id,
    required this.label,
    required this.kind,
    required this.unit,
  });

  final Object? id;
  final String label;
  final String kind;
  final String unit;

  bool get numeric =>
      kind == 'number' || kind == 'currency' || kind == 'percent';
}

class _TableCellData {
  const _TableCellData({
    required this.display,
    required this.sortKey,
  });

  final String display;
  final _CellSortKey sortKey;
}

class _TableRow {
  const _TableRow({required this.cells});

  final List<_TableCellData> cells;
}

class _CellSortKey {
  const _CellSortKey({
    this.numeric,
    this.timestampMs,
    required this.text,
    required this.isBlank,
  });

  final double? numeric;
  final int? timestampMs;
  final String text;
  final bool isBlank;
}

_CellSortKey _parseSortKey(Object? rawCell, String display, String colKind) {
  final rawValue = rawCell is Map ? rawCell['value'] : rawCell;
  final rawKind = rawCell is Map && rawCell['kind'] is String
      ? (rawCell['kind'] as String).trim().toLowerCase()
      : colKind;
  final trimmedDisplay = display.trim();
  final isBlank = rawCell == null ||
      (rawValue == null && (trimmedDisplay.isEmpty || trimmedDisplay == '–'));
  if (isBlank) {
    return const _CellSortKey(text: '', isBlank: true);
  }

  final fallbackText =
      (rawValue is String && rawValue.trim().isNotEmpty ? rawValue : display)
          .trim()
          .toLowerCase();

  if (rawKind == 'date') {
    final ts = _parseDateMs(rawValue) ?? _parseDateMs(trimmedDisplay);
    if (ts != null) {
      return _CellSortKey(timestampMs: ts, text: fallbackText, isBlank: false);
    }
  } else if (rawValue is String &&
      RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(rawValue.trim())) {
    final ts = _parseDateMs(rawValue);
    if (ts != null) {
      return _CellSortKey(timestampMs: ts, text: fallbackText, isBlank: false);
    }
  }

  if (rawValue is num && rawValue.isFinite) {
    return _CellSortKey(
      numeric: rawValue.toDouble(),
      text: fallbackText,
      isBlank: false,
    );
  }

  final isNumericKind =
      rawKind == 'number' || rawKind == 'currency' || rawKind == 'percent';
  if (isNumericKind) {
    final parsed = (rawValue is String ? _parseNumeric(rawValue) : null) ??
        _parseNumeric(trimmedDisplay);
    if (parsed != null) {
      return _CellSortKey(numeric: parsed, text: fallbackText, isBlank: false);
    }
  } else if (rawValue is String) {
    final parsed = double.tryParse(rawValue.trim());
    if (parsed != null && parsed.isFinite) {
      return _CellSortKey(numeric: parsed, text: fallbackText, isBlank: false);
    }
  }

  return _CellSortKey(text: fallbackText, isBlank: false);
}

int? _parseDateMs(Object? value) {
  if (value is num && value.isFinite) return value.toInt();
  if (value is String) {
    final dt = DateTime.tryParse(value.trim());
    if (dt != null) return dt.millisecondsSinceEpoch;
  }
  return null;
}

double? _parseNumeric(String raw) {
  final cleaned = raw.trim().replaceAll(',', '').replaceAll('−', '-');
  if (cleaned.isEmpty) return null;
  final stripped = cleaned.replaceAll(RegExp(r'[\$€£¥₹%\s]'), '');
  final direct = double.tryParse(stripped);
  if (direct != null && direct.isFinite) return direct;
  final match = RegExp(
    r'^([-+]?)[^\d\-+]{0,4}([-+]?\d+(?:\.\d+)?)\s*(?:%|[a-zA-Z]{0,4})?$',
  ).firstMatch(cleaned);
  if (match == null) return null;
  final parsed = double.tryParse(match.group(2)!);
  if (parsed == null || !parsed.isFinite) return null;
  return match.group(1) == '-' ? -parsed : parsed;
}

int _compareSortKeys(_CellSortKey a, _CellSortKey b, bool ascending) {
  if (a.isBlank && b.isBlank) return 0;
  if (a.isBlank) return 1;
  if (b.isBlank) return -1;
  final int cmp;
  if (a.timestampMs != null && b.timestampMs != null) {
    cmp = a.timestampMs!.compareTo(b.timestampMs!);
  } else if (a.numeric != null && b.numeric != null) {
    cmp = a.numeric!.compareTo(b.numeric!);
  } else {
    cmp = a.text.compareTo(b.text);
  }
  return ascending ? cmp : -cmp;
}

class _SortableTable extends StatefulWidget {
  const _SortableTable({
    super.key,
    required this.title,
    required this.columns,
    required this.rows,
    required this.omitted,
  });

  final String title;
  final List<_TableColumn> columns;
  final List<_TableRow> rows;
  final bool omitted;

  @override
  State<_SortableTable> createState() => _SortableTableState();
}

bool _tableColumnsEqual(List<_TableColumn> a, List<_TableColumn> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i].id != b[i].id ||
        a[i].label != b[i].label ||
        a[i].kind != b[i].kind ||
        a[i].unit != b[i].unit) {
      return false;
    }
  }
  return true;
}

class _SortableTableState extends State<_SortableTable> {
  int? _sortColumnIndex;
  bool _sortAscending = true;

  @override
  void didUpdateWidget(covariant _SortableTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.title != widget.title ||
        !_tableColumnsEqual(oldWidget.columns, widget.columns)) {
      _sortColumnIndex = null;
      _sortAscending = true;
    }
  }

  /// Three-state cycle per column, mirroring the webapp's `nextSort`: a first tap
  /// sorts the column ascending, a second tap on it sorts descending, and a third
  /// tap clears the sort back to the order as written. Tapping a different column
  /// starts that column over at ascending.
  void _onSort(int columnIndex, bool ascending) {
    setState(() {
      if (columnIndex != _sortColumnIndex) {
        _sortColumnIndex = columnIndex;
        _sortAscending = true;
      } else if (_sortAscending) {
        _sortAscending = false;
      } else {
        _sortColumnIndex = null;
      }
    });
  }

  List<_TableRow> get _sortedRows {
    final col = _sortColumnIndex;
    if (col == null || col >= widget.columns.length) return widget.rows;
    final indexed = [
      for (var i = 0; i < widget.rows.length; i++) (i, widget.rows[i]),
    ];
    indexed.sort((a, b) {
      final cmp = _compareSortKeys(
        a.$2.cells[col].sortKey,
        b.$2.cells[col].sortKey,
        _sortAscending,
      );
      return cmp != 0 ? cmp : a.$1.compareTo(b.$1);
    });
    return [for (final entry in indexed) entry.$2];
  }

  @override
  Widget build(BuildContext context) {
    final rows = _sortedRows;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.title.isNotEmpty)
          Text(widget.title, style: Theme.of(context).textTheme.titleMedium),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            sortColumnIndex: _sortColumnIndex,
            sortAscending: _sortAscending,
            columns: [
              for (final col in widget.columns)
                DataColumn(
                  label: Text(col.label),
                  numeric: col.numeric,
                  onSort: _onSort,
                ),
            ],
            rows: [
              for (final row in rows)
                DataRow(
                  cells: [
                    for (final cell in row.cells) DataCell(Text(cell.display)),
                  ],
                ),
            ],
          ),
        ),
        if (widget.omitted) const Text('Additional table data omitted.'),
      ],
    );
  }
}
