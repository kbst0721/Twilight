# Twilight

Mac が今どこへ通信しているかを、ドット絵の世界地図の上にリアルタイムで描く macOS アプリです。

通信先の場所を地図上に点と弧で表示し、下のパネルには通信先の一覧（場所・IP アドレス・ホスト名・使用しているアプリ・通信速度）と、接続数／国／アプリの概要が並びます。

A macOS app that draws where your Mac is talking to, live, on a dotted world map.

## 機能

- `nettop` の出力を読み、自分の接続を通信先 IP ごとに集計して地図と一覧に表示
- 通信先の場所は ip-api.com のバッチ API で推定し、ホスト名は逆引きで解決
- 通信量の多い順に一覧を並べ替え、検索・国／アプリでの絞り込みに対応
- 地図のズーム／パン、「この Mac へ移動」「世界全体を表示」
- 「すべての接続を表示」では Touch ID（またはパスワード）で認証し、同じバイナリを root ヘルパー（`--scan-helper`）として起動して全プロセスの接続を表示。起動時には何も求めません
- 地図の陸地は Natural Earth 50m（パブリックドメイン）をビルド時に取得。取得できない場合は内蔵の粗い地図にフォールバック
- 日本語／英語のローカライズ内蔵（システム設定に追従）

## 動作環境

- macOS 26 以降
- ビルドには Xcode 26 以降（Swift 6 ツールチェイン）

## ビルド

```bash
./Build_app.sh            # dist/Twilight.app を生成
./Build_app.sh --install  # /Applications にもコピー
./Build_app.sh --run      # ビルドして起動
```

## プライバシーについて

- 場所の推定のため、通信先の IP アドレスを ip-api.com に送信します（無料エンドポイントのため HTTP を使用し、Info.plist に例外ドメインとして宣言しています）。
- それ以外の外部送信はありません。地図データの取得はビルド時のみで、アプリ自体は地図データをダウンロードしません。

## 構成

| ファイル | 役割 |
| --- | --- |
| `TwilightApp.swift` | アプリ本体・メインウィンドウ |
| `MapView.swift` / `MapEngine.swift` / `WorldMapData.swift` | ドット地図の描画と投影 |
| `DestinationsPanel.swift` / `DestinationsModel.swift` | 通信先リストと集計 |
| `PortScanner.swift` | `nettop` 出力のパース |
| `Privileged.swift` | root ヘルパーの起動（Authorization）と送受信 |
| `GeoLocator.swift` | ip-api.com での場所推定とホスト名解決 |
| `Tools/make_icon.swift` | アプリアイコンの生成 |
| `Tools/fetch_land.sh` | Natural Earth の陸地データ取得 |
