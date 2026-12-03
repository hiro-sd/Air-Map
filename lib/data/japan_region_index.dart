import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

/// 同梱の都道府県 GeoJSON で国内の陸地と都道府県を確認する。
class JapanRegionIndex {
  JapanRegionIndex._(this._polygons);

  final List<_RegionPolygon> _polygons;
  static Future<JapanRegionIndex>? _cached;

  static Future<JapanRegionIndex> load() => _cached ??= _load();

  static Future<JapanRegionIndex> _load() async {
    final source =
        await rootBundle.loadString('assets/geodata/prefectures.geojson');
    final decoded = await compute(_decodeGeoJson, source);
    final polygons = <_RegionPolygon>[];
    for (final feature in decoded) {
      final name = feature['name'] as String;
      for (final polygon in feature['polygons'] as List) {
        final rings = <List<LatLng>>[];
        for (final ring in polygon as List) {
          rings.add([
            for (final point in ring as List)
              LatLng(((point as List)[1] as num).toDouble(),
                  (point[0] as num).toDouble()),
          ]);
        }
        if (rings.isNotEmpty) polygons.add(_RegionPolygon(name, rings));
      }
    }
    return JapanRegionIndex._(polygons);
  }

  String? prefectureAt(LatLng point) {
    if (point.latitude < 20 ||
        point.latitude > 46 ||
        point.longitude < 122 ||
        point.longitude > 154) {
      return null;
    }
    for (final polygon in _polygons) {
      if (polygon.contains(point)) return polygon.name;
    }
    return null;
  }
}

List<Map<String, Object>> _decodeGeoJson(String source) {
  final data = jsonDecode(source) as Map<String, dynamic>;
  return [
    for (final feature in data['features'] as List)
      if (feature is Map && feature['geometry'] is Map)
        {
          'name': (feature['properties'] as Map)['name'] as String,
          'polygons': (feature['geometry'] as Map)['coordinates'] as List,
        },
  ];
}

class _RegionPolygon {
  _RegionPolygon(this.name, this.rings)
      : minLat =
            rings.first.map((p) => p.latitude).reduce((a, b) => a < b ? a : b),
        maxLat =
            rings.first.map((p) => p.latitude).reduce((a, b) => a > b ? a : b),
        minLon =
            rings.first.map((p) => p.longitude).reduce((a, b) => a < b ? a : b),
        maxLon =
            rings.first.map((p) => p.longitude).reduce((a, b) => a > b ? a : b);

  final String name;
  final List<List<LatLng>> rings;
  final double minLat, maxLat, minLon, maxLon;

  bool contains(LatLng point) {
    if (point.latitude < minLat ||
        point.latitude > maxLat ||
        point.longitude < minLon ||
        point.longitude > maxLon ||
        !_inRing(point, rings.first)) {
      return false;
    }
    return !rings.skip(1).any((hole) => _inRing(point, hole));
  }
}

bool _inRing(LatLng point, List<LatLng> ring) {
  var inside = false;
  for (var i = 0, j = ring.length - 1; i < ring.length; j = i++) {
    final a = ring[i], b = ring[j];
    if ((a.latitude > point.latitude) != (b.latitude > point.latitude) &&
        point.longitude <
            (b.longitude - a.longitude) *
                    (point.latitude - a.latitude) /
                    (b.latitude - a.latitude) +
                a.longitude) {
      inside = !inside;
    }
  }
  return inside;
}
