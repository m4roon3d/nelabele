import 'api.dart';
import 'area_sheet.dart';
import 'format.dart';
import 'i18n.dart';
import 'models.dart';
import 'ui.dart';

/// Places ranked by how fast their asking prices have moved.
class GrowthPage extends StatefulWidget {
  const GrowthPage({super.key});

  @override
  State<GrowthPage> createState() => _GrowthPageState();
}

class _GrowthPageState extends State<GrowthPage> {
  final _api = NelaBeleApi();
  late Future<List<Growth>> _all = _api.growth();
  bool _rising = true;

  /// One row per series: places that share a series (Jayanagar's blocks) show once.
  List<(Growth, int)> _rows(List<Growth> all) {
    final bySeries = <String, List<Growth>>{};
    for (final g in all) {
      bySeries.putIfAbsent('${g.type}|${g.series}', () => []).add(g);
    }
    final rows = [for (final list in bySeries.values) (list.first, list.length)];
    rows.sort((a, b) => _rising ? b.$1.annualPct.compareTo(a.$1.annualPct) : a.$1.annualPct.compareTo(b.$1.annualPct));
    return rows;
  }

  Future<void> _open(Growth g) async {
    try {
      final area = await _api.fetchArea(g.areaId);
      if (area != null && mounted) await showAreaSheet(context, area);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Scaffold(
      appBar: AppBar(title: const Text('Price growth')),
      body: FutureBuilder<List<Growth>>(
        future: _all,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(snap.error.toString(), textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  FilledButton.tonal(
                    onPressed: () => setState(() => _all = _api.growth()),
                    child: const Text('Try again'),
                  ),
                ]),
              ),
            );
          }
          final rows = _rows(snap.data ?? const []);
          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: true, icon: Icon(Icons.trending_up), label: Text('Fastest rising')),
                    ButtonSegment(value: false, icon: Icon(Icons.trending_down), label: Text('Falling')),
                  ],
                  selected: {_rising},
                  showSelectedIcon: false,
                  onSelectionChanged: (v) => setState(() => _rising = v.first),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
                child: Text(
                  'Asking-price trends published each quarter for a locality, so far apartments only. '
                  'The yearly figure is a straight-line trend through every quarter; with under '
                  'two years of figures, treat it as a rough direction, not a forecast.',
                  style: muted,
                ),
              ),
              if (rows.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('No price trends loaded yet.', textAlign: TextAlign.center),
                ),
              for (final (i, (g, places)) in rows.indexed)
                Card(
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: theme.colorScheme.secondaryContainer,
                      child: Text('${i + 1}', style: TextStyle(color: theme.colorScheme.onSecondaryContainer)),
                    ),
                    title: Text(g.series.split(' for ').last),
                    subtitle: Text(
                      '${propertyLabel(g.type)} · ${headline(g.type, g.fromRate)} → ${headline(g.type, g.toRate)} '
                      '(${monthYear(g.fromDate)} → ${monthYear(g.toDate)})'
                      '${places > 1 ? ' · ${t('{n} places', {'n': '$places'})}' : ''}',
                      style: muted,
                    ),
                    trailing: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '${g.annualPct >= 0 ? '+' : ''}${g.annualPct.toStringAsFixed(0)}%',
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: g.annualPct >= 0 ? theme.colorScheme.primary : theme.colorScheme.error,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text('a year', style: muted),
                      ],
                    ),
                    onTap: () => _open(g),
                  ),
                ),
              const SizedBox(height: 8),
              Text('Source: Square Yards locality pages (asking prices).', style: muted, textAlign: TextAlign.center),
            ],
          );
        },
      ),
    );
  }
}
