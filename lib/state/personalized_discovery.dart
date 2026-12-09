import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:ticket_app/data/ai_place_recommendations.dart';
import 'package:ticket_app/data/japan_external_places.dart';
import 'package:ticket_app/data/japan_region_index.dart';
import 'package:ticket_app/data/travel_catalog.dart';
import 'package:ticket_app/functions/recommend_places.dart';
import 'package:ticket_app/model/saved_place.dart';
import 'package:ticket_app/model/travel_place.dart';
import 'package:ticket_app/state/saved_places_controller.dart';

class PersonalizedDiscovery {
  const PersonalizedDiscovery(this.ranked,
      {this.ai = const [], this.aiFailed = false});

  final List<PlaceRecommendation> ranked;
  final List<AiPlaceRecommendation> ai;
  final bool aiFailed;
}

final discoveryAreaLookupProvider =
    Provider<Future<List<TravelPlace>> Function(LatLng)>((ref) {
  final cache = <LatLng, Future<List<TravelPlace>>>{};
  return (center) {
    final cached = cache.remove(center);
    if (cached != null) {
      cache[center] = cached;
      return cached;
    }
    final request = const JapanExternalPlacesRepository()
        .fetchNear(center)
        .then((result) => result.places);
    cache[center] = request;
    if (cache.length > 12) cache.remove(cache.keys.first);
    return request.onError((error, stack) {
      if (identical(cache[center], request)) cache.remove(center);
      Error.throwWithStackTrace(error!, stack);
    });
  };
});

final discoveryAiEndpointProvider =
    Provider<String>((ref) => aiRecommendationUrl);
final discoveryAiRepositoryProvider =
    Provider<AiPlaceRecommendationsRepository>(
        (ref) => const AiPlaceRecommendationsRepository());

Map<String, SavedPlace> _preferencePlaces(Map<String, SavedPlace> saved) => {
      for (final entry in saved.entries)
        if (recommendationWeight(entry.value) > 0) entry.key: entry.value,
    };

/// A note edit must not refresh network recommendations.
String discoveryPreferenceKey(Map<String, SavedPlace> saved) {
  final active = _preferencePlaces(saved).values.toList()
    ..sort((a, b) => a.id.compareTo(b.id));
  if (active.isEmpty) return '';
  return jsonEncode([
    for (final place in active)
      [
        place.id,
        if (!place.isCustom) place.title,
        place.position.latitude,
        place.position.longitude,
        place.status.name,
        place.isFavorite,
        place.isCustom,
        place.theme?.name,
        place.sourceUrl,
        if (!place.isCustom) place.description,
      ],
  ]);
}

final personalizedDiscoveryProvider =
    FutureProvider.autoDispose<PersonalizedDiscovery?>((ref) async {
  final key = ref.watch(savedPlacesProvider.select(discoveryPreferenceKey));
  if (key.isEmpty) return null;

  final saved = _preferencePlaces(ref.read(savedPlacesProvider));
  final catalog = ref.watch(travelCatalogProvider);
  final savedCatalogMetadata =
      saved.keys.map(catalog.byId).whereType<TravelPlace>().toList();
  final lookup = ref.watch(discoveryAreaLookupProvider);
  final endpoint = ref.watch(discoveryAiEndpointProvider);
  final aiRepository = ref.watch(discoveryAiRepositoryProvider);
  var superseded = false;
  ref.onDispose(() => superseded = true);

  // 連続して保存状態を変えたときは、最後の状態で問い合わせる。
  await Future<void>.delayed(const Duration(milliseconds: 500));
  if (superseded) return null;
  final regions = await JapanRegionIndex.load();
  final centers = _searchCenters(savedCatalogMetadata, saved, regions);
  if (superseded || centers.isEmpty) return null;
  final results = await Future.wait(centers.map((center) async {
    try {
      return await lookup(center);
    } on ExternalPlacesException {
      return null;
    }
  }));
  if (superseded) return null;
  if (results.every((result) => result == null)) {
    throw const ExternalPlacesException();
  }

  final excludedNames = {
    for (final place in saved.values)
      if (!place.isCustom) place.title,
  };
  final candidates = <String, TravelPlace>{};
  for (final result in results.whereType<List<TravelPlace>>()) {
    final eligible = result.where((place) =>
        !saved.containsKey(place.id) && !excludedNames.contains(place.nameJa));
    for (final place in eligible.take(15)) {
      candidates.putIfAbsent(place.id, () => place);
    }
  }
  final pool = candidates.values.toList();
  final ranked = recommendPlaces(
    catalog: pool,
    preferenceCatalog: savedCatalogMetadata,
    savedPlaces: saved,
    limit: 5,
  );
  if (endpoint.isEmpty || pool.isEmpty) return PersonalizedDiscovery(ranked);
  try {
    final ai = await aiRepository.recommend(
      candidates: pool,
      catalog: savedCatalogMetadata,
      savedPlaces: saved,
      endpoint: endpoint,
    );
    return PersonalizedDiscovery(ranked, ai: ai);
  } catch (_) {
    return PersonalizedDiscovery(ranked, aiFailed: true);
  }
});

List<LatLng> _searchCenters(
  List<TravelPlace> savedCatalogMetadata,
  Map<String, SavedPlace> saved,
  JapanRegionIndex regions,
) {
  final metadata = {
    for (final place in savedCatalogMetadata) place.id: place,
  };
  final interests = saved.values
      .where((place) => regions.prefectureAt(place.position) != null)
      .toList()
    ..sort((a, b) {
      final weight = recommendationWeight(b).compareTo(recommendationWeight(a));
      return weight == 0 ? a.id.compareTo(b.id) : weight;
    });
  final strongest = interests.firstOrNull;
  final themeWeights = <PlaceTheme, int>{};
  for (final place in saved.values) {
    final theme = metadata[place.id]?.theme ?? place.theme;
    if (theme != null) {
      themeWeights.update(theme, (value) => value + recommendationWeight(place),
          ifAbsent: () => recommendationWeight(place));
    }
  }
  final areas = _searchAreas
      .where((area) => regions.prefectureAt(area.center) != null)
      .toList();
  if (areas.isEmpty) return const [];
  final publicPosition = strongest == null || strongest.isCustom
      ? null
      : metadata[strongest.id]?.position ??
          (strongest.id.startsWith('wikipedia-ja-') &&
                  strongest.sourceUrl ==
                      'https://ja.wikipedia.org/?curid=${strongest.id.substring('wikipedia-ja-'.length)}'
              ? strongest.position
              : null);
  if (strongest != null) {
    areas.sort((a, b) => placeDistanceKm(a.center, strongest.position)
        .compareTo(placeDistanceKm(b.center, strongest.position)));
  }
  final primary = publicPosition ?? areas.first.center;
  var bestScore = -1;
  LatLng? other;
  for (final area in areas) {
    if (placeDistanceKm(area.center, primary) < 70) continue;
    final score =
        area.themes.fold(0, (sum, theme) => sum + (themeWeights[theme] ?? 0));
    if (score > bestScore) {
      bestScore = score;
      other = area.center;
    }
  }
  return [primary, if (other != null) other];
}

// 観光地の候補とは別に、検索に使う街の中心点だけを持つ。
const _searchAreas = [
  (
    center: LatLng(35.6895, 139.6917),
    themes: {PlaceTheme.art, PlaceTheme.town}
  ),
  (
    center: LatLng(43.0618, 141.3545),
    themes: {PlaceTheme.nature, PlaceTheme.town}
  ),
  (
    center: LatLng(38.2682, 140.8694),
    themes: {PlaceTheme.nature, PlaceTheme.culture}
  ),
  (
    center: LatLng(36.5613, 136.6562),
    themes: {PlaceTheme.nature, PlaceTheme.art, PlaceTheme.culture}
  ),
  (
    center: LatLng(36.2380, 137.9721),
    themes: {PlaceTheme.nature, PlaceTheme.culture}
  ),
  (
    center: LatLng(35.1815, 136.9066),
    themes: {PlaceTheme.art, PlaceTheme.town}
  ),
  (
    center: LatLng(35.0116, 135.7681),
    themes: {PlaceTheme.culture, PlaceTheme.nature}
  ),
  (
    center: LatLng(34.6937, 135.5023),
    themes: {PlaceTheme.town, PlaceTheme.art}
  ),
  (
    center: LatLng(34.3853, 132.4553),
    themes: {PlaceTheme.culture, PlaceTheme.town}
  ),
  (
    center: LatLng(34.3428, 134.0466),
    themes: {PlaceTheme.nature, PlaceTheme.art}
  ),
  (
    center: LatLng(33.5904, 130.4017),
    themes: {PlaceTheme.town, PlaceTheme.culture}
  ),
  (
    center: LatLng(32.8031, 130.7079),
    themes: {PlaceTheme.culture, PlaceTheme.nature}
  ),
  (
    center: LatLng(26.2124, 127.6809),
    themes: {PlaceTheme.culture, PlaceTheme.town}
  ),
];
