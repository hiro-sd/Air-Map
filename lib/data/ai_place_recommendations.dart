import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:ticket_app/functions/recommend_places.dart';
import 'package:ticket_app/model/saved_place.dart';
import 'package:ticket_app/model/travel_place.dart';

const aiRecommendationUrl = String.fromEnvironment('AI_RECOMMENDATION_URL');

class AiPlaceRecommendation {
  const AiPlaceRecommendation(this.place, this.reason);
  final TravelPlace place;
  final String reason;
}

class AiRecommendationException implements Exception {
  const AiRecommendationException(this.message);
  final String message;
}

/// メモと緯度経度は送らず、保存状態・重み・場所の特徴だけを送る。
Map<String, Object> buildAiRecommendationRequest({
  required List<TravelPlace> candidates,
  required List<TravelPlace> catalog,
  required Map<String, SavedPlace> savedPlaces,
}) {
  final catalogById = {for (final place in catalog) place.id: place};
  final saved = savedPlaces.values.where((place) {
    return recommendationWeight(place) > 0;
  }).toList()
    ..sort((a, b) {
      final weight = recommendationWeight(b).compareTo(recommendationWeight(a));
      return weight == 0 ? a.id.compareTo(b.id) : weight;
    });
  return {
    'saved': [
      for (final place in saved.take(20))
        {
          // 自分で地図に追加した場所の名前は個人的な情報の可能性がある。
          'name': place.isCustom ? '個人登録地点' : _short(place.title, 100),
          'theme':
              (catalogById[place.id]?.theme ?? place.theme)?.name ?? 'unknown',
          'status': place.status.name,
          'favorite': place.isFavorite,
          'weight': recommendationWeight(place),
          if (!place.isCustom)
            'description': _short(
                catalogById[place.id]?.teaserJa ?? place.description ?? ''),
        },
    ],
    'candidates': [
      for (final place in candidates)
        {
          'id': place.id,
          'name': place.nameJa,
          'prefecture': place.region.nameJa,
          'theme': place.theme.name,
          'description': _short(place.teaserJa),
        },
    ],
    'limit': candidates.length < 5 ? candidates.length : 5,
  };
}

String _short(String text, [int maxLength = 120]) =>
    text.length <= maxLength ? text : text.substring(0, maxLength);

class AiPlaceRecommendationsRepository {
  const AiPlaceRecommendationsRepository();

  Future<List<AiPlaceRecommendation>> recommend({
    required List<TravelPlace> candidates,
    required List<TravelPlace> catalog,
    required Map<String, SavedPlace> savedPlaces,
    http.Client? client,
    String endpoint = aiRecommendationUrl,
  }) async {
    if (endpoint.isEmpty) {
      throw const AiRecommendationException('AI endpoint is not configured');
    }
    if (candidates.isEmpty) return const [];
    final uri = Uri.tryParse(endpoint);
    if (uri == null || !uri.hasScheme || !uri.hasAuthority) {
      throw const AiRecommendationException('Invalid AI endpoint');
    }
    final httpClient = client ?? http.Client();
    try {
      final response = await httpClient
          .post(uri,
              headers: const {'Content-Type': 'application/json'},
              body: jsonEncode(buildAiRecommendationRequest(
                candidates: candidates,
                catalog: catalog,
                savedPlaces: savedPlaces,
              )))
          .timeout(const Duration(seconds: 35));
      if (response.statusCode != 200) {
        throw AiRecommendationException(
            'AI request failed: ${response.statusCode}');
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map || decoded['recommendations'] is! List) {
        throw const AiRecommendationException('Invalid AI response');
      }
      final byId = {for (final place in candidates) place.id: place};
      final picked = <AiPlaceRecommendation>[];
      final seen = <String>{};
      final rawList = decoded['recommendations'] as List;
      final expectedCount = candidates.length < 5 ? candidates.length : 5;
      if (rawList.length != expectedCount) {
        throw const AiRecommendationException('Invalid recommendation count');
      }
      for (final raw in rawList) {
        if (raw is! Map || raw['id'] is! String || raw['reason'] is! String) {
          throw const AiRecommendationException('Invalid recommendation item');
        }
        final id = raw['id'] as String;
        final reason = (raw['reason'] as String).trim();
        final place = byId[id];
        if (place == null ||
            !seen.add(id) ||
            reason.isEmpty ||
            reason.length > 160) {
          throw const AiRecommendationException('Unverified AI recommendation');
        }
        picked.add(AiPlaceRecommendation(place, reason));
      }
      return picked;
    } finally {
      if (client == null) httpClient.close();
    }
  }
}
