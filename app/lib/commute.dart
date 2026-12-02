import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:maplibre_gl/maplibre_gl.dart' show LatLng;
import 'package:shared_preferences/shared_preferences.dart';

import 'i18n.dart';
import 'location_picker.dart';
import 'ui.dart';

/// The place you travel to every day (office, school), kept on this device.
class CommutePlace {
  const CommutePlace(this.name, this.lat, this.lon);

  final String name;
  final double lat;
  final double lon;

  static const _prefKey = 'commute_place';
  static final ValueNotifier<CommutePlace?> current = ValueNotifier<CommutePlace?>(null);

  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final s = prefs.getString(_prefKey);
      if (s == null) return;
      final j = jsonDecode(s) as Map<String, dynamic>;
      current.value = CommutePlace(j['name'] as String, (j['lat'] as num).toDouble(), (j['lon'] as num).toDouble());
    } catch (_) {}
  }

  static Future<void> save(CommutePlace? place) async {
    current.value = place;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (place == null) {
        await prefs.remove(_prefKey);
      } else {
        await prefs.setString(_prefKey, jsonEncode({'name': place.name, 'lat': place.lat, 'lon': place.lon}));
      }
    } catch (_) {}
  }
}

/// Asks for the commute place on a map, then a name for it. Saves and returns it.
Future<CommutePlace?> pickCommutePlace(BuildContext context) async {
  final old = CommutePlace.current.value;
  final point = await Navigator.of(context).push<LatLng>(MaterialPageRoute(
    builder: (_) => LocationPickerPage(
      title: t('Where do you travel to daily?'),
      initial: old == null ? null : LatLng(old.lat, old.lon),
    ),
  ));
  if (point == null || !context.mounted) return null;
  final controller = TextEditingController(text: old?.name ?? t('Office'));
  final name = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Name this place'),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: InputDecoration(hintText: t('e.g. Office, School')),
        onSubmitted: (v) => Navigator.of(context).pop(v),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.of(context).pop(controller.text), child: const Text('Save')),
      ],
    ),
  );
  if (name == null) return null;
  final place = CommutePlace(name.trim().isEmpty ? t('Office') : name.trim(), point.latitude, point.longitude);
  await CommutePlace.save(place);
  return place;
}

/// A drive: minutes and km by road, with traffic flowing freely.
class Drive {
  const Drive(this.minutes, this.km);

  final double minutes;
  final double km;

  String get label {
    final m = minutes.round();
    final time = m < 60 ? t('{m} min', {'m': '$m'}) : t('{h} h {m} min', {'h': '${m ~/ 60}', 'm': '${m % 60}'});
    return '$time, ${km.toStringAsFixed(km < 10 ? 1 : 0)} km';
  }
}

/// Road travel times from the public OSRM demo router (OpenStreetMap roads;
/// free, no sign-up, about one request a second). Times assume no traffic.
class RoadRouter {
  static const _base = 'https://router.project-osrm.org';
  static final http.Client _client = http.Client();
  static final Map<String, Drive?> _cache = {};
  static DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);

  static String _key(double a, double b, double c, double d) =>
      '${a.toStringAsFixed(4)},${b.toStringAsFixed(4)}>${c.toStringAsFixed(4)},${d.toStringAsFixed(4)}';

  /// Keeps to the demo server's limit of about one request a second.
  static Future<void> _pace() async {
    final wait = const Duration(milliseconds: 1100) - DateTime.now().difference(_last);
    if (wait > Duration.zero) await Future<void>.delayed(wait);
    _last = DateTime.now();
  }

  /// Drive from one point to another, or null if the router couldn't say.
  static Future<Drive?> drive(double fromLat, double fromLon, double toLat, double toLon) async {
    final key = _key(fromLat, fromLon, toLat, toLon);
    if (_cache.containsKey(key)) return _cache[key];
    await _pace();
    try {
      final uri = Uri.parse('$_base/route/v1/driving/$fromLon,$fromLat;$toLon,$toLat?overview=false');
      final res = await _client.get(uri).timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return null;
      final j = jsonDecode(res.body) as Map<String, dynamic>;
      final routes = j['routes'] as List?;
      if (j['code'] != 'Ok' || routes == null || routes.isEmpty) return _cache[key] = null;
      final r = routes.first as Map<String, dynamic>;
      return _cache[key] = Drive((r['duration'] as num) / 60, (r['distance'] as num) / 1000);
    } catch (_) {
      return null;
    }
  }

  /// Drives from many points to one destination, in batches; missing where
  /// the router couldn't say. [onProgress] gets the share done, 0–1.
  static Future<Map<int, Drive>> drivesTo(
    double toLat,
    double toLon,
    Map<int, (double, double)> from, {
    void Function(double)? onProgress,
  }) async {
    const batch = 80;
    final out = <int, Drive>{};
    final todo = <int, (double, double)>{};
    for (final MapEntry(key: id, value: (lat, lon)) in from.entries) {
      final c = _cache[_key(lat, lon, toLat, toLon)];
      if (c != null) {
        out[id] = c;
      } else {
        todo[id] = (lat, lon);
      }
    }
    final ids = todo.keys.toList();
    for (var i = 0; i < ids.length; i += batch) {
      final chunk = ids.sublist(i, i + batch > ids.length ? ids.length : i + batch);
      final coords = [
        '$toLon,$toLat',
        for (final id in chunk) '${todo[id]!.$2},${todo[id]!.$1}',
      ].join(';');
      await _pace();
      try {
        final uri = Uri.parse('$_base/table/v1/driving/$coords?destinations=0&annotations=duration,distance');
        final res = await _client.get(uri).timeout(const Duration(seconds: 25));
        if (res.statusCode == 200) {
          final j = jsonDecode(res.body) as Map<String, dynamic>;
          final durations = j['durations'] as List?;
          final distances = j['distances'] as List?;
          if (j['code'] == 'Ok' && durations != null && distances != null) {
            for (var k = 0; k < chunk.length; k++) {
              // row 0 is the destination itself; row k+1 is chunk[k]
              final d = (durations[k + 1] as List).first as num?;
              final m = (distances[k + 1] as List).first as num?;
              if (d == null || m == null) continue;
              final (lat, lon) = todo[chunk[k]]!;
              out[chunk[k]] = _cache[_key(lat, lon, toLat, toLon)] = Drive(d / 60, m / 1000);
            }
          }
        }
      } catch (_) {}
      onProgress?.call((i + chunk.length) / ids.length);
    }
    return out;
  }
}

/// "Drive to Office: 38 min, 21 km (no traffic)" for a place's rate card.
class CommuteLine extends StatelessWidget {
  const CommuteLine({super.key, required this.lat, required this.lon});

  final double lat, lon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return ValueListenableBuilder<CommutePlace?>(
      valueListenable: CommutePlace.current,
      builder: (context, place, _) {
        if (place == null) {
          return Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
              onPressed: () => pickCommutePlace(context),
              icon: const Icon(Icons.directions_car_outlined, size: 18),
              label: const Text('Set your office to see drive times'),
            ),
          );
        }
        return FutureBuilder<Drive?>(
          future: RoadRouter.drive(lat, lon, place.lat, place.lon),
          builder: (context, snap) {
            final text = snap.connectionState != ConnectionState.done
                ? t('Drive to {place}: working it out…', {'place': place.name})
                : snap.data == null
                    ? t("Drive to {place}: couldn't get a route right now", {'place': place.name})
                    : '${t('Drive to {place}', {'place': place.name})}: ${snap.data!.label} '
                        '(${t('no traffic; peak hours take longer')})';
            return Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.directions_car_outlined, size: 18, color: theme.colorScheme.primary),
                  const SizedBox(width: 6),
                  Expanded(child: Text(text, style: muted)),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
