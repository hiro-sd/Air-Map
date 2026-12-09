import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:hive/hive.dart';
import 'package:ticket_app/data/travel_catalog.dart';
import 'package:ticket_app/l10n/app_localizations.dart';
import 'package:ticket_app/screen/external_recommendations_screen.dart';
import 'package:ticket_app/state/saved_places_controller.dart';

class _EmptySavedPlacesBox extends Fake implements Box<dynamic> {
  @override
  Iterable<dynamic> get keys => const [];
}

void main() {
  testWidgets('検索範囲が広すぎるときは再試行せず地図へ戻れる', (tester) async {
    final catalog = TravelCatalog.fromJsonString(
      '{"schemaVersion":1,"regions":[],"places":[]}',
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [
        travelCatalogProvider.overrideWithValue(catalog),
        savedPlacesBoxProvider.overrideWithValue(_EmptySavedPlacesBox()),
      ],
      child: MaterialApp(
        locale: const Locale('ja'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(builder: (context) {
            return TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ExternalRecommendationsScreen(
                    center: const LatLng(35.7, 139.7),
                    bounds: LatLngBounds(
                      southwest: const LatLng(34.0, 138.0),
                      northeast: const LatLng(37.0, 141.0),
                    ),
                  ),
                ),
              ),
              child: const Text('地域検索を開く'),
            );
          }),
        ),
      ),
    ));

    await tester.tap(find.text('地域検索を開く'));
    await tester.pumpAndSettle();
    expect(find.textContaining('検索範囲が広すぎます'), findsOneWidget);
    expect(find.text('再試行'), findsNothing);

    await tester.tap(find.widgetWithText(FilledButton, '閉じる'));
    await tester.pumpAndSettle();
    expect(find.text('地域検索を開く'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
