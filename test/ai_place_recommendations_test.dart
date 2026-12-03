import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ticket_app/data/ai_place_recommendations.dart';
import 'package:ticket_app/model/saved_place.dart';
import 'package:ticket_app/model/travel_place.dart';

const region = TravelRegion(
  id: 'jp-東京',
  countryCode: 'JP',
  nameJa: '東京都',
  nameEn: 'Tokyo',
);

TravelPlace _place(String id, String name) => TravelPlace(
      id: id,
      region: region,
      position: const LatLng(35.68, 139.75),
      nameJa: name,
      nameEn: name,
      teaserJa: '静かな庭園',
      teaserEn: 'A quiet garden',
      descriptionJa: '庭園',
      descriptionEn: 'Garden',
      theme: PlaceTheme.nature,
      isUnexpected: false,
      sourceName: 'Wikipedia',
      sourceUrl: 'https://ja.wikipedia.org/',
      reviewedOn: 'API取得時',
      isExternal: true,
    );

void main() {
  test('AI入力に保存状態と重みを含め、非公開メモは送らない', () {
    const saved = SavedPlace(
      id: 'custom_1',
      title: '自宅の秘密の場所',
      position: LatLng(35.0, 139.0),
      status: VisitStatus.wantToGo,
      isFavorite: true,
      isCustom: true,
      note: '絶対に送らない',
      theme: PlaceTheme.nature,
    );
    final payload = buildAiRecommendationRequest(
      candidates: [_place('wikipedia-ja-1', '庭園')],
      catalog: const [],
      savedPlaces: {'custom_1': saved},
    );
    final text = jsonEncode(payload);
    expect(text, contains('"weight":7'));
    expect(text, contains('"theme":"nature"'));
    expect(text, isNot(contains('絶対に送らない')));
    expect(text, isNot(contains('自宅の秘密の場所')));
    expect(text, isNot(contains('35.0')));
  });

  test('AIの候補外IDと重複を拒否し、実候補の理由だけ採用する', () async {
    final candidates = [
      _place('wikipedia-ja-1', '庭園'),
      _place('wikipedia-ja-2', '公園'),
    ];
    const repo = AiPlaceRecommendationsRepository();
    Future<List<AiPlaceRecommendation>> call(List<Map<String, String>> items) {
      final client = MockClient((request) async {
        expect(request.url.path, '/recommend');
        return http.Response.bytes(
            utf8.encode(jsonEncode({'recommendations': items})), 200);
      });
      return repo.recommend(
        candidates: candidates,
        catalog: const [],
        savedPlaces: const {},
        client: client,
        endpoint: 'http://127.0.0.1:8787/recommend',
      );
    }

    final valid = await call([
      {'id': 'wikipedia-ja-2', 'reason': '自然を好む記録に合うため'},
      {'id': 'wikipedia-ja-1', 'reason': '庭園も楽しめる'},
    ]);
    expect(valid.first.place.id, 'wikipedia-ja-2');
    expect(
      () => call([
        {'id': 'wikipedia-ja-999', 'reason': '架空の候補'},
        {'id': 'wikipedia-ja-1', 'reason': '実在候補'},
      ]),
      throwsA(isA<AiRecommendationException>()),
    );
    expect(
      () => call([
        {'id': 'wikipedia-ja-1', 'reason': '候補'},
        {'id': 'wikipedia-ja-1', 'reason': '重複'},
      ]),
      throwsA(isA<AiRecommendationException>()),
    );
  });
}
