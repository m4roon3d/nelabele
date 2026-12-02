import 'dart:math' as math;

import 'package:maplibre_gl/maplibre_gl.dart' show LatLng;

import 'api.dart';
import 'area_sheet.dart';
import 'commute.dart';
import 'format.dart';
import 'i18n.dart';
import 'infra.dart';
import 'location.dart';
import 'location_picker.dart';
import 'models.dart';
import 'ui.dart';
import 'upcoming.dart';

enum _From { anywhere, me, pin, commute }

enum _Sort { cheapest, nearest, rising, drive }

/// One place that fits the budget, with what the finder worked out for it.
class _Hit {
  _Hit(this.area, this.rate, this.total);

  final Area area;
  final Rate rate;
  final double total; // ₹ for the size asked
  double? km; // from the chosen point
  Nearby? metro;
  List<NearProject> upcoming = const [];
  Growth? growth;
  Drive? drive;
}

/// "What can I buy for ₹X?": places whose price for a given size fits a
/// budget, with limits on distance, metro, commute and upcoming projects.
class BudgetPage extends StatefulWidget {
  const BudgetPage({super.key});

  @override
  State<BudgetPage> createState() => _BudgetPageState();
}

class _BudgetPageState extends State<BudgetPage> {
  final _api = NelaBeleApi();
  final _budget = TextEditingController(text: '60');
  final _size = TextEditingController(text: '1200');

  String _type = 'plot';
  bool _market = true;
  _From _from = _From.anywhere;
  LatLng? _pin;
  double _radius = 25;
  double? _metroKm; // null: any
  bool _upcomingOnly = false;
  double? _maxDrive; // minutes; null: any
  _Sort _sort = _Sort.cheapest;

  bool _searching = false;
  double? _progress;
  String? _status;
  List<_Hit>? _hits;
  int _withoutPrice = 0;

  static const _types = ['plot', 'apartment', 'agricultural_land'];

  @override
  void dispose() {
    _budget.dispose();
    _size.dispose();
    super.dispose();
  }

  bool get _acres => _type == 'agricultural_land';

  double? get _sqft {
    final v = double.tryParse(_size.text.trim());
    if (v == null || v <= 0) return null;
    return _acres ? v * sqftPerAcre : v;
  }

  double? get _budgetRupees {
    final v = double.tryParse(_budget.text.trim());
    if (v == null || v <= 0) return null;
    return v * 1e5; // lakh
  }

  void _setType(String type) {
    if (type == _type) return;
    setState(() {
      _type = type;
      _size.text = switch (type) { 'agricultural_land' => '1', _ => '1200' };
      _budget.text = switch (type) { 'agricultural_land' => '100', 'apartment' => '90', _ => '60' };
      _hits = null;
    });
  }

  Future<(double, double)?> _origin() async {
    switch (_from) {
      case _From.anywhere:
        return null;
      case _From.me:
        final here = await currentLocation();
        return (here.lat, here.lon);
      case _From.pin:
        final p = _pin;
        return p == null ? null : (p.latitude, p.longitude);
      case _From.commute:
        final c = CommutePlace.current.value;
        return c == null ? null : (c.lat, c.lon);
    }
  }

  Future<void> _pickPin() async {
    final p = await Navigator.of(context).push<LatLng>(MaterialPageRoute(
      builder: (_) => LocationPickerPage(title: t('Search around this point'), initial: _pin),
    ));
    if (p != null) setState(() => _pin = p);
  }

  Future<void> _search() async {
    final budget = _budgetRupees, sqft = _sqft;
    if (budget == null || sqft == null) {
      setState(() => _status = t('Enter a budget and a size.'));
      return;
    }
    if (_from == _From.pin && _pin == null) await _pickPin();
    if (_from == _From.commute && CommutePlace.current.value == null) {
      if (!mounted) return;
      await pickCommutePlace(context);
    }
    final needDrive = _maxDrive != null || _sort == _Sort.drive;
    if (needDrive && CommutePlace.current.value == null && mounted) await pickCommutePlace(context);
    setState(() {
      _searching = true;
      _progress = null;
      _status = t('Fetching rates…');
      _hits = null;
    });
    try {
      final origin = await _origin();
      final results = await Future.wait([
        _api.fetchMapAreas(_type),
        Infra.load(),
        Upcoming.load(),
        _api.growth().catchError((_) => <Growth>[]),
      ]);
      final areas = results[0] as List<Area>;
      final infra = results[1] as Infra;
      final upcoming = results[2] as Upcoming;
      final growth = {for (final g in results[3] as List<Growth>) if (g.type == _type) g.areaId: g};

      var withoutPrice = 0;
      var hits = <_Hit>[];
      for (final a in areas) {
        final r = a.rates[_type];
        if (r == null || a.lat == null || a.lon == null) continue;
        final perSqft = _market ? r.bestMarketMid : r.guidanceRate;
        if (perSqft == null) {
          withoutPrice++;
          continue;
        }
        final total = perSqft * sqft;
        if (total > budget) continue;
        final h = _Hit(a, r, total);
        if (origin != null) {
          h.km = _km(origin.$1, origin.$2, a.lat!, a.lon!);
          if (h.km! > _radius) continue;
        }
        final stations = infra.stations(a.lat!, a.lon!);
        h.metro = stations.isEmpty ? null : stations.first;
        if (_metroKm != null && (h.metro == null || h.metro!.km > _metroKm!)) continue;
        h.upcoming = upcoming.near(a.lat!, a.lon!);
        if (_upcomingOnly && h.upcoming.isEmpty) continue;
        h.growth = growth[a.id];
        hits.add(h);
      }

      final commute = CommutePlace.current.value;
      if (needDrive && commute != null && hits.isNotEmpty) {
        // ask the router only about the closest few hundred, to stay polite to the free server
        hits.sort((x, y) => _km(commute.lat, commute.lon, x.area.lat!, x.area.lon!)
            .compareTo(_km(commute.lat, commute.lon, y.area.lat!, y.area.lon!)));
        final ask = hits.take(240).toList();
        if (mounted) setState(() => _status = t('Working out drive times to {place}…', {'place': commute.name}));
        final drives = await RoadRouter.drivesTo(
          commute.lat,
          commute.lon,
          {for (final h in ask) h.area.id: (h.area.lat!, h.area.lon!)},
          onProgress: (p) {
            if (mounted) setState(() => _progress = p);
          },
        );
        for (final h in hits) {
          h.drive = drives[h.area.id];
        }
        if (_maxDrive != null) {
          hits = [for (final h in hits) if (h.drive != null && h.drive!.minutes <= _maxDrive!) h];
        }
      }

      final int Function(_Hit, _Hit) order = switch (_sort) {
        _Sort.cheapest => (x, y) => x.total.compareTo(y.total),
        _Sort.nearest => (x, y) => (x.km ?? x.drive?.km ?? 0).compareTo(y.km ?? y.drive?.km ?? 0),
        _Sort.rising => (x, y) => (y.growth?.annualPct ?? -999).compareTo(x.growth?.annualPct ?? -999),
        _Sort.drive => (x, y) => (x.drive?.minutes ?? 9999).compareTo(y.drive?.minutes ?? 9999),
      };
      hits.sort(order);
      if (!mounted) return;
      setState(() {
        _hits = hits;
        _withoutPrice = withoutPrice;
        _searching = false;
        _status = null;
        _progress = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _progress = null;
        _status = e.toString();
      });
    }
  }

  static double _km(double lat1, double lon1, double lat2, double lon2) {
    final x = (lon2 - lon1) * 111.32 * math.cos((lat1 + lat2) / 2 * math.pi / 180);
    final y = (lat2 - lat1) * 110.57;
    return math.sqrt(x * x + y * y);
  }

  Widget _chips<T>(List<(T, String)> options, T selected, ValueChanged<T> onSelected) => Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final (v, label) in options)
            ChoiceChip(label: Text(label), selected: selected == v, onSelected: (_) => onSelected(v)),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final commute = CommutePlace.current.value;
    final hits = _hits;
    return Scaffold(
      appBar: AppBar(title: const Text('Find by budget')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          _chips<String>([for (final ty in _types) (ty, propertyLabel(ty))], _type, _setType),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _budget,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: t('Budget'),
                  suffixText: t('lakh'),
                  helperText: _budgetRupees == null ? null : rupeesShort(_budgetRupees!),
                  border: const OutlineInputBorder(),
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _size,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: t('Size'),
                  suffixText: _acres ? t('acres') : t('sq ft'),
                  helperText: _type == 'plot' ? t('30×40 = 1200') : null,
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
          ]),
          const SizedBox(height: 12),
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: true, label: Text('Market price')),
              ButtonSegment(value: false, label: Text('Guidance value')),
            ],
            selected: {_market},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => _market = v.first),
          ),
          const SizedBox(height: 4),
          Text(
            _market
                ? 'Market mid where known, else the estimate from guidance values. Asking prices vary a lot.'
                : 'Government minimum for registration. Real prices are usually higher.',
            style: muted,
          ),
          const SizedBox(height: 20),
          Text('Where', style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          _chips<_From>([
            (_From.anywhere, t('Anywhere')),
            (_From.me, t('Near me')),
            (_From.pin, _pin == null ? t('Near a point…') : t('Near the pin')),
            (_From.commute, commute == null ? t('Near my office…') : t('Near {place}', {'place': commute.name})),
          ], _from, (v) async {
            setState(() => _from = v);
            if (v == _From.pin) await _pickPin();
            if (v == _From.commute && CommutePlace.current.value == null && context.mounted) {
              await pickCommutePlace(context);
              if (mounted) setState(() {});
            }
          }),
          if (_from != _From.anywhere) ...[
            Row(children: [
              Expanded(
                child: Slider(
                  value: _radius,
                  min: 3,
                  max: 60,
                  divisions: 57,
                  label: '${_radius.round()} km',
                  onChanged: (v) => setState(() => _radius = v),
                ),
              ),
              SizedBox(width: 92, child: Text(t('within {km} km', {'km': '${_radius.round()}'}))),
            ]),
          ],
          const SizedBox(height: 12),
          Text('Metro station within', style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          _chips<double?>([
            (null, t('Any')),
            (2.0, '2 km'),
            (5.0, '5 km'),
            (10.0, '10 km'),
          ], _metroKm, (v) => setState(() => _metroKm = v)),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Only near upcoming projects'),
            subtitle: const Text('Metro and suburban rail being built, the PRR, KWIN City, Bidadi township'),
            value: _upcomingOnly,
            onChanged: (v) => setState(() => _upcomingOnly = v),
          ),
          const SizedBox(height: 4),
          Text(
            commute == null ? t('Drive to your office') : t('Drive to {place}', {'place': commute.name}),
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: 6),
          _chips<double?>([
            (null, t('Any')),
            (30.0, t('{m} min', {'m': '30'})),
            (45.0, t('{m} min', {'m': '45'})),
            (60.0, t('{m} min', {'m': '60'})),
            (90.0, t('{m} min', {'m': '90'})),
          ], _maxDrive, (v) => setState(() => _maxDrive = v)),
          Text('By road with no traffic, from OpenStreetMap. Peak hours take longer.', style: muted),
          const SizedBox(height: 16),
          Text('Sort by', style: theme.textTheme.titleSmall),
          const SizedBox(height: 6),
          _chips<_Sort>([
            (_Sort.cheapest, t('Cheapest')),
            (_Sort.nearest, t('Nearest')),
            (_Sort.rising, t('Fastest rising')),
            (_Sort.drive, t('Shortest drive')),
          ], _sort, (v) => setState(() => _sort = v)),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: _searching ? null : _search,
            icon: _searching
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.search),
            label: const Text('Find places'),
          ),
          if (_status != null) ...[
            const SizedBox(height: 12),
            Text(_status!, style: theme.textTheme.bodyMedium),
            if (_progress != null) ...[
              const SizedBox(height: 6),
              LinearProgressIndicator(value: _progress),
            ],
          ],
          if (hits != null) ...[
            const SizedBox(height: 20),
            Text(
              hits.isEmpty
                  ? t('Nothing fits. Try a bigger budget, a smaller size or fewer limits.')
                  : t('{n} places fit', {'n': '${hits.length}'}),
              style: theme.textTheme.titleMedium,
            ),
            if (_market && _withoutPrice > 0)
              Text(t('{n} places have no market figure or estimate yet and are left out.', {'n': '$_withoutPrice'}),
                  style: muted),
            const SizedBox(height: 8),
            for (final h in hits.take(150)) _HitCard(hit: h, type: _type, market: _market),
            if (hits.length > 150)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(t('Showing the first {n}. Add limits to narrow down.', {'n': '150'}),
                    style: muted, textAlign: TextAlign.center),
              ),
          ],
        ],
      ),
    );
  }
}

class _HitCard extends StatelessWidget {
  const _HitCard({required this.hit, required this.type, required this.market});

  final _Hit hit;
  final String type;
  final bool market;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final r = hit.rate;
    final perSqft = market ? r.bestMarketMid! : r.guidanceRate!;
    final estimated = market && r.marketMid == null;
    final facts = [
      if (hit.km != null) t('{d} away', {'d': kmLabel(hit.km!)}),
      if (hit.drive != null) '${t('drive')} ${hit.drive!.label}',
      if (hit.metro != null) '${hit.metro!.name} ${t('metro')} ${kmLabel(hit.metro!.km)}',
      if (hit.growth != null)
        t('trend about {pct}% a year', {
          'pct': '${hit.growth!.annualPct >= 0 ? '+' : ''}${hit.growth!.annualPct.toStringAsFixed(0)}',
        }),
    ];
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => showAreaSheet(context, hit.area),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: Text(hit.area.name, style: theme.textTheme.titleMedium)),
                const SizedBox(width: 8),
                Text(
                  '${estimated ? '~' : ''}${rupeesShort(hit.total)}',
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
                ),
              ]),
              Text('${hit.area.subtitle} · ${headline(type, perSqft)}${estimated ? ' (${t('estimate')})' : ''}',
                  style: muted),
              if (facts.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(facts.join(' · '), style: theme.textTheme.bodySmall),
              ],
              if (hit.upcoming.isNotEmpty) ...[
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 4, children: [
                  for (final n in hit.upcoming.take(3))
                    ActionChip(
                      avatar: Icon(n.project.icon, size: 16),
                      label: Text('${n.label} · ${n.project.expected}'),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => showProjectSheet(context, n.project),
                    ),
                ]),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
