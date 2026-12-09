# 国内の外部候補とAI選定

## マイマップに合わせた自動更新

「見つける」は、保存履歴がないときに同梱カタログから国内の定番スポットを表示する。「行きたい」「行った」「お気に入り」の保存状態が変わると、地図の表示位置に関係なく国内の最大2地域を自動で検索する。主な検索先は、優先度の高い保存場所の周辺と、好みのテーマに合う別の地域。検索地域には主な街の中心点を使用し、個人登録地点の座標は近くの街を選ぶために端末内だけで使う。提案するスポットはWikipediaから取得する。カタログは最初の定番表示と、カタログから保存した場所の紹介・出典・テーマの参照に使う。

各地域の未保存のWikipedia候補から最大15件を集める。AI接続時は最大5件を選んで理由を表示する。AI未接続やAI通信エラーのときは、取得した候補をアプリ内で並べる。メモだけを変えても再検索は始まらない。保存状態を続けて変更した場合は、最後の状態を使う。

## 地図で地域を選んで探す

「見つける」で日本国内の街を表示し、「この地域から見つける」を押す。地図の中心と周辺2地点から日本語版Wikipediaの位置情報付き記事を検索する。都道府県GeoJSONで国内の陸地にある記事だけを残し、記事名から観光向け候補を仮分類する。`prop=info|pageterms` で記事の長さとWikidataの短い説明を取得し、最大30件を候補にする。説明が取れない記事には「記事の説明はありません」と表示する。

「既存ルール」は現在の重み付き推薦を最大5件表示する。「AI選定」を押した時点で、同じ未保存候補から最大5件をAIに選ばせ、理由を表示する。AIに渡すマイマップ情報は名前（個人登録地点は伏せる）、テーマ、行きたい・行った・お気に入り、重み、短い説明に限る。**メモと座標は送らない。** 状態の重みは「行きたい」3、「行った」1、「お気に入り」ならさらに4。候補はID、名前、都道府県、テーマ、短い説明を渡す。

AIは候補IDだけを返す。サーバーのJSON Schemaには候補IDの列挙を指定し、サーバーとアプリの両方で候補外ID、重複、空の理由を拒否する。理由の事実性は自動で保証できないため、出典リンクを表示する。タイトルからの分類は暫定的で、Wikipedia記事が観光地・営業中・訪問可能である保証もない。検索は最大半径10kmの3地点で、街の表示まで拡大する必要がある。地図の全表示範囲を網羅する検索ではない。

## AI接続

OpenAI PlatformでAPI利用枠を確認し、利用するプロジェクトのキーを発行する。キーはローカルサーバーを起動するターミナルの環境変数に設定する。 [APIの利用枠と請求](https://platform.openai.com/settings/organization/billing/overview)・[APIキー](https://platform.openai.com/api-keys)

プロジェクトのディレクトリで以下を実行する。macOSのzshでは、`read` の後にキーを貼り付けてEnterを押す。入力は画面に表示されない。以下のコマンドでは `gpt-6.2-sol` を指定する。 [GPT-6.2 SolのAPI仕様](https://developers.openai.com/api/docs/models/gpt-6.2-sol)

```sh
read -rs 'OPENAI_API_KEY?OpenAI API key: '
export OPENAI_API_KEY
OPENAI_MODEL=gpt-6.2-sol node tool/ai_recommendation_server.mjs
```

サーバーを起動したまま、別のターミナルでシミュレータ向けにアプリを起動する。`flutter devices` で確認した端末IDを指定する。

```sh
flutter run -d YOUR_SIMULATOR_ID --dart-define=AI_RECOMMENDATION_URL=http://127.0.0.1:8787/recommend
```

サーバーは127.0.0.1だけで待ち受ける。iOSシミュレータのlocalhostは開発機のlocalhostを指す。実機やAndroidエミュレータで使う場合は接続先と通信保護を別途設定する。サーバーはOpenAI Responses APIへ`store:false`で送る。API利用料は設定したアカウントに発生する。

## 確認手順

1. 「見つける」で定番スポットを開いて「行きたい」か「お気に入り」を保存する。
2. 詳細を閉じると「見つける」の候補が自動で更新される。AI接続時は「AIのおすすめ」と出る。接続前は、外部候補をアプリ内で並べた結果で動作を確認できる。
3. 「マイマップ」で保存状態を変えて「見つける」に戻る。更新された候補や理由から詳細を開き、出典と保存動作を確認する。
4. 地図上で選んだ地域の結果を比べたい場合は「この地域から見つける」で「既存ルール」と「AI選定」を切り替える。

テスト: `flutter test test/japan_external_places_test.dart test/ai_place_recommendations_test.dart` と `node --test tool/ai_recommendation_server.test.mjs`。

データ源: [MediaWiki Geosearch](https://www.mediawiki.org/wiki/API:Geosearch/en)、[MediaWiki Page terms](https://www.mediawiki.org/wiki/API:Page_info_in_search_results)、[OpenAI Responses API](https://developers.openai.com/api/reference/resources/responses/methods/create)。
