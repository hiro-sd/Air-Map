import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ticket_app/data/japan_external_places.dart';
import 'package:ticket_app/data/japan_region_index.dart';
import 'package:ticket_app/data/saved_places_backup.dart';
import 'package:ticket_app/functions/recommend_places.dart';
import 'package:ticket_app/model/saved_place.dart';
import 'package:ticket_app/model/travel_place.dart';

const center = LatLng(35.68, 139.75);
final bounds = LatLngBounds(
  southwest: const LatLng(35.60, 139.65),
  northeast: const LatLng(35.76, 139.85),
);

http.Response _response(List<Map<String, Object>> pages) => http.Response.bytes(
      utf8.encode(jsonEncode({
        'query': {'geosearch': pages}
      })),
      200,
    );

Map<String, Object> _page(int id, String title, double lat, double lon) => {
      'pageid': id,
      'title': title,
      'lat': lat,
      'lon': lon,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('都道府県境界で国内だけを判定する', () async {
    final index = await JapanRegionIndex.load();
    expect(index.prefectureAt(center), '東京都');
    expect(index.prefectureAt(const LatLng(35.0116, 135.7681)), '京都府');
    expect(index.prefectureAt(const LatLng(37.55, 126.98)), isNull);
  });

  test('地図付近の候補を日本の都道府県で絞り、記事説明を付ける', () async {
    final client = MockClient((request) async {
      if (request.url.queryParameters['prop'] == 'info|pageterms') {
        return http.Response.bytes(
            utf8.encode(jsonEncode({
              'query': {
                'pages': [
                  {
                    'pageid': 1,
                    'length': 2000,
                    'terms': {
                      'description': ['東京都にある庭園']
                    }
                  },
                  {
                    'pageid': 2,
                    'length': 6000,
                    'terms': {
                      'description': ['東京都の歴史的な神社']
                    }
                  }
                ],
              }
            })),
            200);
      }
      expect(request.url.queryParameters['list'], 'geosearch');
      return _response([
        _page(1, '旧芝離宮恩賜庭園', 35.655, 139.758),
        _page(2, '日枝神社', 35.674, 139.739),
        _page(3, '東京駅', 35.681, 139.767),
        _page(4, '大沼公園', 42.0, 140.0),
        _page(5, '宮城県', 35.68, 139.75),
      ]);
    });
    final result = await const JapanExternalPlacesRepository().fetch(
      center: center,
      bounds: bounds,
      client: client,
    );
    expect(result.successfulSearches, 3);
    expect(result.rawCount, 15);
    expect(result.places.map((p) => p.nameJa), ['日枝神社', '旧芝離宮恩賜庭園']);
    expect(result.places.first.region.nameJa, '東京都');
    expect(result.places.first.teaserJa, '東京都の歴史的な神社');
    expect(result.places.first.sourceUrl, 'https://ja.wikipedia.org/?curid=2');
  });

  test('日本以外と広すぎる地図は検索しない', () async {
    final client = MockClient((_) async => throw StateError('should not call'));
    expect(
      () => const JapanExternalPlacesRepository().fetch(
        center: const LatLng(37.55, 126.98),
        bounds: bounds,
        client: client,
      ),
      throwsA(isA<OutsideJapanException>()),
    );
    expect(
      () => const JapanExternalPlacesRepository().fetch(
        center: center,
        bounds: LatLngBounds(
          southwest: const LatLng(34.0, 139.0),
          northeast: const LatLng(36.0, 140.0),
        ),
        client: client,
      ),
      throwsA(isA<MapTooWideException>()),
    );
  });

  test('外部候補の出典とテーマは保存・バックアップ・推薦に残る', () async {
    final client = MockClient((request) async {
      if (request.url.queryParameters['prop'] != null) {
        return http.Response.bytes(
            utf8.encode(jsonEncode({
              'query': {'pages': []}
            })),
            200);
      }
      return _response([
        _page(10, '日比谷公園', 35.674, 139.756),
        _page(11, '芝公園', 35.655, 139.748),
      ]);
    });
    final result = await const JapanExternalPlacesRepository()
        .fetch(center: center, bounds: bounds, client: client);
    final saved = SavedPlace.fromCurated(result.places.first)
        .copyWith(status: VisitStatus.wantToGo, isFavorite: true);
    final restored = decodeSavedPlacesBackup(
      encodeSavedPlacesBackup([saved], DateTime.utc(2026, 11, 15)),
    ).places.single;
    expect(restored.sourceUrl, saved.sourceUrl);
    expect(restored.theme, PlaceTheme.nature);
    final ranked = recommendPlaces(
      catalog: result.places,
      savedPlaces: {restored.id: restored},
      limit: 1,
    );
    expect(ranked.single.place.id, result.places.last.id);
  });
}
