import 'dart:convert';

import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;
import 'package:ticket_app/data/japan_region_index.dart';
import 'package:ticket_app/model/travel_place.dart';

class ExternalPlacesResult {
  const ExternalPlacesResult({
    required this.places,
    required this.rawCount,
    required this.successfulSearches,
    required this.totalSearches,
  });

  final List<TravelPlace> places;
  final int rawCount;
  final int successfulSearches;
  final int totalSearches;
}

class ExternalPlacesException implements Exception {
  const ExternalPlacesException();
}

class OutsideJapanException implements Exception {
  const OutsideJapanException();
}

class MapTooWideException implements Exception {
  const MapTooWideException();
}

/// 現在の地図付近の位置情報付き記事を取得する。国内判定には都道府県境界を使う。
class JapanExternalPlacesRepository {
  const JapanExternalPlacesRepository();

  Future<ExternalPlacesResult> fetch({
    required LatLng center,
    required LatLngBounds bounds,
    http.Client? client,
    JapanRegionIndex? regionIndex,
    Set<String> excludedNames = const {},
  }) async {
    final spanLat = bounds.northeast.latitude - bounds.southwest.latitude;
    final spanLon = bounds.northeast.longitude - bounds.southwest.longitude;
    if (spanLat > 0.8 || spanLon <= 0 || spanLon > 0.8) {
      throw const MapTooWideException();
    }
    final regions = regionIndex ?? await JapanRegionIndex.load();
    if (regions.prefectureAt(center) == null) {
      throw const OutsideJapanException();
    }
    final anchors = <LatLng>[
      center,
      LatLng(center.latitude + spanLat * .25, center.longitude - spanLon * .25),
      LatLng(center.latitude - spanLat * .25, center.longitude + spanLon * .25),
    ].where((point) => regions.prefectureAt(point) != null).toList();
    return _fetchAt(anchors, regions, client, excludedNames);
  }

  /// 推薦用の検索地点は表示中の地図に依存しない。
  Future<ExternalPlacesResult> fetchNear(
    LatLng center, {
    http.Client? client,
  }) async {
    final regions = await JapanRegionIndex.load();
    if (regions.prefectureAt(center) == null) {
      throw const OutsideJapanException();
    }
    return _fetchAt([center], regions, client, const {});
  }

  Future<ExternalPlacesResult> _fetchAt(
    List<LatLng> anchors,
    JapanRegionIndex regions,
    http.Client? client,
    Set<String> excludedNames,
  ) async {
    final httpClient = client ?? http.Client();
    final pages = <int, _Candidate>{};
    var rawCount = 0;
    var successfulSearches = 0;
    try {
      for (final anchor in anchors) {
        try {
          final response = await httpClient
              .get(_searchUri(anchor), headers: _headers)
              .timeout(const Duration(seconds: 12));
          if (response.statusCode != 200) continue;
          final decoded = jsonDecode(utf8.decode(response.bodyBytes));
          if (decoded is! Map || decoded['query'] is! Map) continue;
          final rawPages = (decoded['query'] as Map)['geosearch'];
          if (rawPages is! List) continue;
          successfulSearches++;
          rawCount += rawPages.length;
          for (final raw in rawPages) {
            final candidate = _parseCandidate(raw, regions);
            if (candidate != null && !excludedNames.contains(candidate.title)) {
              pages.putIfAbsent(candidate.id, () => candidate);
            }
          }
        } catch (_) {
          // 一つの検索地点だけが失敗した場合は取得できた候補を使う。
        }
      }
      if (successfulSearches == 0) throw const ExternalPlacesException();
      final details = await _fetchDetails(httpClient, pages.keys.toList());
      final candidates = pages.values.toList()
        ..sort((a, b) =>
            (details[b.id]?.length ?? 0).compareTo(details[a.id]?.length ?? 0));
      final places = <TravelPlace>[];
      for (final candidate in candidates) {
        if (places.length >= 30) break;
        final detail = details[candidate.id];
        final summary = detail?.description.trim() ?? '';
        if (_excludedDescription.hasMatch(summary)) continue;
        places.add(_toPlace(candidate, summary));
      }
      return ExternalPlacesResult(
        places: places,
        rawCount: rawCount,
        successfulSearches: successfulSearches,
        totalSearches: anchors.length,
      );
    } finally {
      if (client == null) httpClient.close();
    }
  }
}

const _headers = {
  'User-Agent':
      'AirMapTravelDiscovery/0.2 (https://github.com/hiro-sd/Air-Map)',
  'Accept': 'application/json',
};

Uri _searchUri(LatLng center) => Uri.https('ja.wikipedia.org', '/w/api.php', {
      'action': 'query',
      'list': 'geosearch',
      'gscoord': '${center.latitude}|${center.longitude}',
      'gsradius': '10000',
      'gslimit': '50',
      'format': 'json',
      'formatversion': '2',
    });

class _Candidate {
  const _Candidate(
      this.id, this.title, this.position, this.prefecture, this.theme);

  final int id;
  final String title;
  final LatLng position;
  final String prefecture;
  final PlaceTheme theme;
}

_Candidate? _parseCandidate(dynamic raw, JapanRegionIndex regions) {
  if (raw is! Map) return null;
  final id = raw['pageid'];
  final title = raw['title'];
  final latitude = raw['lat'];
  final longitude = raw['lon'];
  if (id is! int ||
      id <= 0 ||
      title is! String ||
      title.trim().isEmpty ||
      title.length > 100 ||
      latitude is! num ||
      longitude is! num ||
      !latitude.isFinite ||
      !longitude.isFinite) {
    return null;
  }
  final theme = _classifyTitle(title);
  if (theme == null) return null;
  final point = LatLng(latitude.toDouble(), longitude.toDouble());
  final prefecture = regions.prefectureAt(point);
  return prefecture == null
      ? null
      : _Candidate(id, title, point, prefecture, theme);
}

class _ArticleDetail {
  const _ArticleDetail(this.length, this.description);
  final int length;
  final String description;
}

Future<Map<int, _ArticleDetail>> _fetchDetails(
    http.Client client, List<int> ids) async {
  final details = <int, _ArticleDetail>{};
  for (var start = 0; start < ids.length; start += 50) {
    final batch = ids.skip(start).take(50).join('|');
    try {
      final response = await client
          .get(
            Uri.https('ja.wikipedia.org', '/w/api.php', {
              'action': 'query',
              'prop': 'info|pageterms',
              'wbptterms': 'description',
              'pageids': batch,
              'format': 'json',
              'formatversion': '2',
            }),
            headers: _headers,
          )
          .timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) continue;
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      final pages = (decoded as Map)['query']?['pages'];
      if (pages is! List) continue;
      for (final raw in pages) {
        if (raw is! Map || raw['pageid'] is! int) continue;
        final descriptions = (raw['terms'] as Map?)?['description'];
        details[raw['pageid'] as int] = _ArticleDetail(
          raw['length'] is int ? raw['length'] as int : 0,
          descriptions is List &&
                  descriptions.isNotEmpty &&
                  descriptions.first is String
              ? descriptions.first as String
              : '',
        );
      }
    } catch (_) {
      // 説明が取得できなくても場所候補の出典は残す。
    }
  }
  return details;
}

final _excludedDescription =
    RegExp(r'^(日本の)?(企業|学校|大学|病院|鉄道駅|道路|トンネル|都道府県|行政区画|地方公共団体)');

TravelPlace _toPlace(_Candidate candidate, String description) {
  final teaser = description.isEmpty ? '記事の説明はありません' : description;
  return TravelPlace(
    id: 'wikipedia-ja-${candidate.id}',
    region: TravelRegion(
      id: 'jp-${candidate.prefecture}',
      countryCode: 'JP',
      nameJa: candidate.prefecture,
      nameEn: candidate.prefecture,
    ),
    position: candidate.position,
    nameJa: candidate.title,
    nameEn: candidate.title,
    teaserJa: teaser,
    teaserEn: description.isEmpty ? 'No article description' : description,
    descriptionJa:
        '$teaser\nWikipediaの位置情報付き記事から見つけた候補です。訪問前に出典で内容や公開状況をご確認ください。',
    descriptionEn:
        '$teaser\nFound through a geotagged Wikipedia article. Check the source before visiting.',
    theme: candidate.theme,
    isUnexpected: false,
    sourceName: 'Wikipedia / Wikidata',
    sourceUrl: 'https://ja.wikipedia.org/?curid=${candidate.id}',
    reviewedOn: 'API取得時',
    isExternal: true,
  );
}

PlaceTheme? _classifyTitle(String title) {
  if (RegExp(r'駅|学校|大学|病院|ホテル|事件|企業|協会|警察|消防|トンネル|映画館|区役所|市役所|年表|空港|^北海道$|[都府県郡区市]$')
      .hasMatch(title)) {
    return null;
  }
  if (RegExp(r'美術館|博物館|資料館|記念館|能楽堂|歌舞練場|劇場').hasMatch(title)) {
    return PlaceTheme.art;
  }
  if (RegExp(r'公園|庭園|植物園|山$|池$|滝|森$|竹林|パーク|温泉').hasMatch(title)) {
    return PlaceTheme.nature;
  }
  if (RegExp(r'神社|寺|院|宮|城|御所|史跡|古墳|教会|大社').hasMatch(title)) {
    return PlaceTheme.culture;
  }
  if (RegExp(r'町|通|坂|橋|市場|小路|門|街|祇園').hasMatch(title)) {
    return PlaceTheme.town;
  }
  return null;
}
