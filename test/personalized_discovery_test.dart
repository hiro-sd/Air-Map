import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:ticket_app/data/ai_place_recommendations.dart';
import 'package:ticket_app/data/travel_catalog.dart';
import 'package:ticket_app/model/saved_place.dart';
import 'package:ticket_app/model/travel_place.dart';
import 'package:ticket_app/state/personalized_discovery.dart';
import 'package:ticket_app/state/saved_places_controller.dart';

class _RecordingAi extends AiPlaceRecommendationsRepository {
  final profiles = <Map<String, SavedPlace>>[];
  final candidateBatches = <List<TravelPlace>>[];
  bool fail = false;

  @override
  Future<List<AiPlaceRecommendation>> recommend({
    required List<TravelPlace> candidates,
    required List<TravelPlace> catalog,
    required Map<String, SavedPlace> savedPlaces,
    http.Client? client,
    String endpoint = aiRecommendationUrl,
  }) async {
    profiles.add(savedPlaces);
    candidateBatches.add(candidates);
    if (fail) throw const AiRecommendationException('Unavailable');
    return [AiPlaceRecommendation(candidates.first, '保存したテーマに近い場所です')];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('マイマップの保存で国内候補を自動取得し、AI選定を更新する', () async {
    final directory = await Directory.systemTemp.createTemp('discovery_test');
    Hive.init(directory.path);
    final box = await Hive.openBox<dynamic>('savedPlaces');
    final catalog = await loadTravelCatalog();
    final starter = catalog.places.first;
    TravelPlace wikiPlace(String id, String name) => TravelPlace(
      id: id,
      region: starter.region,
      position: starter.position,
      nameJa: name,
      nameEn: 'Test garden',
      teaserJa: '庭園',
      teaserEn: 'Garden',
      descriptionJa: '庭園',
      descriptionEn: 'Garden',
      theme: PlaceTheme.nature,
      isUnexpected: false,
      sourceName: 'Wikipedia',
      sourceUrl: 'https://ja.wikipedia.org/?curid=123',
      reviewedOn: 'API取得時',
      isExternal: true,
    );
    final outsideCatalog = wikiPlace('wikipedia-ja-123', '試験用の庭園');
    final alsoInCatalog =
        wikiPlace('wikipedia-ja-124', catalog.places[1].nameJa);
    final alreadySaved = wikiPlace('wikipedia-ja-125', starter.nameJa);
    final centers = <LatLng>[];
    final ai = _RecordingAi();
    final container = ProviderContainer(overrides: [
      savedPlacesBoxProvider.overrideWithValue(box),
      travelCatalogProvider.overrideWithValue(catalog),
      discoveryAiEndpointProvider.overrideWithValue('configured'),
      discoveryAiRepositoryProvider.overrideWithValue(ai),
      discoveryAreaLookupProvider.overrideWithValue((center) async {
        centers.add(center);
        return [outsideCatalog, alsoInCatalog, alreadySaved];
      }),
    ]);
    addTearDown(() async {
      container.dispose();
      await box.close();
      await directory.delete(recursive: true);
    });
    container.listen(personalizedDiscoveryProvider, (_, __) {});
    Future<PersonalizedDiscovery?> recommendations() =>
        container.read(personalizedDiscoveryProvider.future);
    final myMap = container.read(savedPlacesProvider.notifier);
    final saved = SavedPlace.fromCurated(starter);

    expect(await recommendations(), isNull);
    expect(centers, isEmpty);

    await myMap.setStatus(saved, VisitStatus.wantToGo);
    await myMap.toggleFavorite(saved);
    final first = await recommendations();
    expect(centers.toSet().length, 2);
    expect(centers.first, starter.position);
    expect(ai.profiles.single[starter.id]?.isFavorite, isTrue);
    expect(ai.candidateBatches.single.map((place) => place.id),
        [outsideCatalog.id, alsoInCatalog.id]);
    expect(first?.ai.single.place.id, outsideCatalog.id);

    await myMap.updateNote(saved, '個人メモ');
    expect(await recommendations(), same(first));
    expect(ai.profiles, hasLength(1));

    ai.fail = true;
    await myMap.setStatus(saved, VisitStatus.visited);
    final fallback = await recommendations();
    expect(ai.profiles.last[starter.id]?.status, VisitStatus.visited);
    expect(fallback?.aiFailed, isTrue);
    expect(fallback?.ranked.map((item) => item.place.id),
        contains(outsideCatalog.id));

    await myMap.remove(starter.id);
    expect(await recommendations(), isNull);
    expect(ai.profiles, hasLength(2));
  });
}
