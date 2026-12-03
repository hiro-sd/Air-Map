# 国内の外部候補とAI選定

「見つける」で日本国内の街を表示し、「この地域から見つける」を押す。地図の中心と周辺2地点から日本語版Wikipediaの位置情報付き記事を検索する。都道府県GeoJSONで国内の陸地にある記事だけを残し、記事名から観光向け候補を仮分類する。`prop=info|pageterms` で記事の長さとWikidataの短い説明を取得し、最大30件を候補にする。説明が取れない記事には「記事の説明はありません」と表示する。

「既存ルール」は現在の重み付き推薦を最大5件表示する。「AI選定」を押した時点で、同じ未保存候補から最大5件をAIに選ばせ、理由を表示する。AIに渡すマイマップ情報は名前（個人登録地点は伏せる）、テーマ、行きたい・行った・お気に入り、重み、短い説明に限る。**メモと座標は送らない。** 状態の重みは「行きたい」3、「行った」1、「お気に入り」ならさらに4。候補はID、名前、都道府県、テーマ、短い説明を渡す。

AIは候補IDだけを返す。サーバーのJSON Schemaには候補IDの列挙を指定し、サーバーとアプリの両方で候補外ID、重複、空の理由を拒否する。理由の事実性は自動で保証できないため、出典リンクを表示する。タイトルからの分類は暫定的で、Wikipedia記事が観光地・営業中・訪問可能である保証もない。検索は最大半径10kmの3地点で、街の表示まで拡大する必要がある。地図の全表示範囲を網羅する検索ではない。

## AI接続

APIキーはFlutterアプリにも`.env`にも入れず、開発機で起動するローカルサーバーの環境変数に置く。現時点でキーがない場合、AIタブには「未接続」と表示し、既存ルールの候補だけ確認できる。テストはAPI呼び出しを模擬し、入出力と候補ID検証を確認する。実際のAI選定はキー取得後に確認する。

```sh
OPENAI_API_KEY='取得したキー' OPENAI_MODEL='利用可能なモデル名' node tool/ai_recommendation_server.mjs
flutter run -d <iOSシミュレータID> --dart-define=AI_RECOMMENDATION_URL=http://127.0.0.1:8787/recommend
```

サーバーは127.0.0.1だけで待ち受ける。iOSシミュレータのlocalhostは開発機のlocalhostを指す。実機やAndroidエミュレータで使う場合は接続先と通信保護を別途設定する。サーバーはOpenAI Responses APIへ`store:false`で送る。API利用料は設定したアカウントに発生する。

## 確認手順

1. 京都、東京など国内の街へ地図を移動して「この地域から見つける」を押す。Wikipedia記事に由来する候補、短い説明、出典を確認する。
2. マイマップに「行きたい」「お気に入り」を登録して同じ地域を再検索する。既存ルールの変化を確認する。
3. AI接続後、同じ画面で「既存ルール」と「AI選定」を切り替え、候補と理由を比べる。候補を保存してマイマップに出典が残ることを確認する。
4. 海外の地点、海上、広すぎる地図では案内が出て外部検索されないことを確認する。

テスト: `flutter test test/japan_external_places_test.dart test/ai_place_recommendations_test.dart` と `node --test tool/ai_recommendation_server.test.mjs`。

データ源: [MediaWiki Geosearch](https://www.mediawiki.org/wiki/API:Geosearch/en)、[MediaWiki Page terms](https://www.mediawiki.org/wiki/API:Page_info_in_search_results)、[OpenAI Responses API](https://developers.openai.com/api/reference/resources/responses/methods/create)。
