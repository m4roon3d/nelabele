import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'i18n.dart';
import 'infra.dart' show kmLabel;
import 'ui.dart';

/// One project from the bundled list (assets/upcoming.geojson, made by
/// ingest/upcoming.py): a metro or rail line being built, a road, a township.
class Project {
  Project({
    required this.id,
    required this.name,
    required this.kind,
    required this.status,
    required this.expected,
    required this.note,
    required this.sources,
    required this.approximate,
    required this.checked,
  });

  final String id;
  final String name;
  final String kind; // metro, rail, road, township
  final String status;
  final String expected;
  final String note;
  final List<String> sources;
  final bool approximate;
  final DateTime checked;

  IconData get icon => switch (kind) {
        'metro' => Icons.subway_outlined,
        'rail' => Icons.train_outlined,
        'road' => Icons.add_road,
        _ => Icons.location_city_outlined,
      };

  /// Short name for chips: "Orange Line metro", "KWIN City".
  String get shortName => name.split(' (').first;

  factory Project.fromJson(Map<String, dynamic> j) => Project(
        id: j['id'] as String,
        name: j['name'] as String,
        kind: j['kind'] as String,
        status: j['status'] as String,
        expected: j['expected'] as String,
        note: j['note'] as String,
        sources: [for (final s in j['sources'] as List) s as String],
        approximate: j['approximate'] as bool? ?? true,
        checked: DateTime.parse(j['checked'] as String),
      );
}

/// A project near a place: how far, and the nearest stop if it has stops.
class NearProject {
  const NearProject(this.project, this.km, {this.stop, this.inside = false});

  final Project project;
  final double km;
  final String? stop;
  final bool inside;

  String get label {
    if (inside) return t('{name}: inside the planned area', {'name': project.shortName});
    if (stop != null) return '${project.shortName}: ${t('{stop} stop', {'stop': stop!})} ${kmLabel(km)}';
    return '${project.shortName} ${kmLabel(km)}';
  }
}

/// Upcoming projects and their shapes, loaded once from the app's assets.
class Upcoming {
  Upcoming._(this.projects, this._lines, this._stops, this._areas, this.geojson);

  final List<Project> projects;
  final Map<String, List<List<(double, double)>>> _lines; // project -> lines of (lat, lon)
  final Map<String, List<(String, double, double)>> _stops; // project -> (name, lat, lon)
  final Map<String, List<(double, double)>> _areas; // project -> outline ring
  final Map<String, dynamic> geojson;

  static Future<Upcoming>? _loading;
  static Future<Upcoming> load() => _loading ??= _read();

  Project? byId(String id) {
    for (final p in projects) {
      if (p.id == id) return p;
    }
    return null;
  }

  static Future<Upcoming> _read() async {
    final data = jsonDecode(await rootBundle.loadString('assets/upcoming.geojson')) as Map<String, dynamic>;
    final projects = [for (final p in data['projects'] as List) Project.fromJson((p as Map).cast<String, dynamic>())];
    final lines = <String, List<List<(double, double)>>>{};
    final stops = <String, List<(String, double, double)>>{};
    final areas = <String, List<(double, double)>>{};
    List<(double, double)> path(List coords) =>
        [for (final c in coords) (((c as List)[1] as num).toDouble(), (c[0] as num).toDouble())];
    for (final f in (data['features'] as List).cast<Map<String, dynamic>>()) {
      final p = (f['properties'] as Map).cast<String, dynamic>();
      final g = (f['geometry'] as Map).cast<String, dynamic>();
      final id = p['project'] as String;
      switch (p['shape']) {
        case 'line':
          final parts = g['type'] == 'LineString' ? [g['coordinates'] as List] : (g['coordinates'] as List);
          for (final part in parts) {
            lines.putIfAbsent(id, () => []).add(path(part as List));
          }
        case 'stop':
          final c = g['coordinates'] as List;
          stops.putIfAbsent(id, () => []).add((p['name'] as String, (c[1] as num).toDouble(), (c[0] as num).toDouble()));
        case 'area':
          areas[id] = path((g['coordinates'] as List).first as List);
      }
    }
    return Upcoming._(projects, lines, stops, areas, data);
  }

  /// Projects within reach of a point, nearest first: lines within [lineKm]
  /// (by their nearest stop when they have stops), townships within [areaKm].
  List<NearProject> near(double lat, double lon, {double lineKm = 3, double areaKm = 5}) {
    final out = <NearProject>[];
    for (final p in projects) {
      final stops = _stops[p.id];
      if (stops != null && stops.isNotEmpty) {
        var best = double.infinity;
        String? name;
        for (final (n, la, lo) in stops) {
          final d = _km(lat, lon, la, lo);
          if (d < best) {
            best = d;
            name = n;
          }
        }
        if (best <= lineKm) out.add(NearProject(p, best, stop: name));
        continue;
      }
      final lines = _lines[p.id];
      if (lines != null) {
        var best = double.infinity;
        for (final line in lines) {
          for (var i = 1; i < line.length; i++) {
            best = math.min(best, _toSegment(lat, lon, line[i - 1], line[i]));
          }
        }
        if (best <= lineKm) out.add(NearProject(p, best));
        continue;
      }
      final ring = _areas[p.id];
      if (ring != null) {
        if (_inside(lat, lon, ring)) {
          out.add(NearProject(p, 0, inside: true));
        } else {
          var best = double.infinity;
          for (var i = 1; i < ring.length; i++) {
            best = math.min(best, _toSegment(lat, lon, ring[i - 1], ring[i]));
          }
          if (best <= areaKm) out.add(NearProject(p, best));
        }
      }
    }
    out.sort((a, b) => a.km.compareTo(b.km));
    return out;
  }

  static bool _inside(double lat, double lon, List<(double, double)> ring) {
    var inside = false;
    for (var i = 0, j = ring.length - 1; i < ring.length; j = i++) {
      final (yi, xi) = ring[i];
      final (yj, xj) = ring[j];
      if ((yi > lat) != (yj > lat) && lon < (xj - xi) * (lat - yi) / (yj - yi) + xi) inside = !inside;
    }
    return inside;
  }

  static double _km(double lat1, double lon1, double lat2, double lon2) {
    final x = (lon2 - lon1) * 111.32 * math.cos((lat1 + lat2) / 2 * math.pi / 180);
    final y = (lat2 - lat1) * 110.57;
    return math.sqrt(x * x + y * y);
  }

  static double _toSegment(double lat, double lon, (double, double) a, (double, double) b) {
    final k = 111.32 * math.cos(lat * math.pi / 180);
    final ax = (a.$2 - lon) * k, ay = (a.$1 - lat) * 110.57;
    final bx = (b.$2 - lon) * k, by = (b.$1 - lat) * 110.57;
    final dx = bx - ax, dy = by - ay;
    final len2 = dx * dx + dy * dy;
    final t = len2 == 0 ? 0.0 : (-(ax * dx + ay * dy) / len2).clamp(0.0, 1.0);
    final px = ax + t * dx, py = ay + t * dy;
    return math.sqrt(px * px + py * py);
  }
}

/// Status, expected year and sources for one project.
Future<void> showProjectSheet(BuildContext context, Project p) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) {
      final theme = Theme.of(context);
      final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(p.icon, color: theme.colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(child: Text(p.name, style: theme.textTheme.titleLarge)),
            ]),
            const SizedBox(height: 14),
            _Row(label: t('Status'), value: p.status),
            _Row(label: t('Expected'), value: p.expected),
            const SizedBox(height: 6),
            Text(p.note, style: theme.textTheme.bodyMedium),
            const SizedBox(height: 12),
            Text(
              [
                if (p.approximate) t('Drawn approximately, through its main stops or around the villages named in reports.'),
                t('Dates are official targets and often slip. Checked {date}.', {'date': _date(p.checked)}),
              ].join(' '),
              style: muted,
            ),
            const SizedBox(height: 8),
            for (final s in p.sources)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
                  onPressed: () => launchUrl(Uri.parse(s), mode: LaunchMode.externalApplication),
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: Text(Uri.parse(s).host.replaceFirst('www.', '')),
                ),
              ),
          ],
        ),
      );
    },
  );
}

String _date(DateTime d) {
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${d.day} ${m[d.month - 1]} ${d.year}';
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 84, child: Text(label, style: theme.textTheme.labelLarge)),
        Expanded(child: Text(value, style: theme.textTheme.bodyMedium)),
      ]),
    );
  }
}

/// "Upcoming nearby" chips for a place's rate card.
class UpcomingNearby extends StatelessWidget {
  const UpcomingNearby({super.key, required this.lat, required this.lon});

  final double lat, lon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FutureBuilder<Upcoming>(
      future: Upcoming.load(),
      builder: (context, snap) {
        final near = snap.data?.near(lat, lon) ?? const <NearProject>[];
        if (near.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(Icons.construction_outlined, size: 18, color: theme.colorScheme.primary),
                const SizedBox(width: 6),
                Text('Upcoming nearby', style: theme.textTheme.labelLarge),
              ]),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final n in near)
                    ActionChip(
                      avatar: Icon(n.project.icon, size: 16),
                      label: Text('${n.label} · ${n.project.expected}'),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => showProjectSheet(context, n.project),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Every project on the list, with status and expected year.
class UpcomingPage extends StatelessWidget {
  const UpcomingPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Scaffold(
      appBar: AppBar(title: const Text('Upcoming projects')),
      body: FutureBuilder<Upcoming>(
        future: Upcoming.load(),
        builder: (context, snap) {
          final up = snap.data;
          if (up == null) return const Center(child: CircularProgressIndicator());
          return ListView(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                child: Text(
                  'Metro and suburban rail being built, the Business Corridor and planned townships. '
                  'Turn on "Upcoming" on the map to see them; places near one show it on their card.',
                  style: muted,
                ),
              ),
              for (final p in up.projects)
                Card(
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  child: ListTile(
                    leading: Icon(p.icon, color: theme.colorScheme.primary),
                    title: Text(p.name),
                    subtitle: Text(p.status, style: muted),
                    trailing: Text(p.expected, style: theme.textTheme.labelLarge),
                    onTap: () => showProjectSheet(context, p),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
