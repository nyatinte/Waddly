<div align="center">

  <img src="assets/waddly-app-icon-rounded.png" alt="Waddlyのアプリアイコン" width="192" height="192">

  <h1>Waddly</h1>

</div>

<p align="center">自分のペットをデスクトップに表示し、キー入力に合わせて動かせるmacOSアプリです。</p>

<p align="center"><a href="https://github.com/nyatinte/Waddly/releases/latest">DMGをダウンロード</a> · <a href="#homebrewでインストール">Homebrew</a> · macOS 14+ / Apple Silicon</p>

<p align="center"><a href="README.md">English README</a></p>

<p align="center">

  <img src="assets/waddly-demo.gif" alt="Waddlyがキー入力に反応して動く様子" width="900">

</p>

## Waddlyでできること

- 自分のペットの画像を登録できます。
- キー入力に合わせてペットが動きます。入力した文字やキーコードは保存しません。
- 待機中は呼吸やまばたきをし、時間がたつと眠ります。
- ペットはデスクトップ上でドラッグでき、好きな位置に配置できます。
- ペットはすべてのデスクトップ（Space）に表示され、通常のアプリのウインドウより手前に表示されます。アプリやSpaceを切り替えるたびに前面へ戻るため、他のアプリのフローティングパネルに覆われ続けることはありません。フルスクリーンアプリの上には表示されず、メニューバーやSpotlightはペットより手前に表示されます。
- ペットを右クリックして「ペットをシェア」を選ぶと、動くペットの動画や画像をコピーしてSNSやチャットに貼り付けられます。

## はじめる

### Homebrewでインストール

```sh
brew tap nyatinte/waddly
brew install --cask nyatinte/waddly/waddly
```

更新するには `brew upgrade --cask waddly` を実行します。

### GitHub Releasesからインストール

[最新リリース](https://github.com/nyatinte/Waddly/releases/latest)から `Waddly-<バージョン>-macos-arm64.dmg` をダウンロードして開き、Waddlyをアプリケーションフォルダへドラッグします。同じリリースにある `.sha256` でチェックサムを確認できます。

配布アプリはad-hoc署名で公証されていないため、初回起動時にGatekeeperが止めることがあります。macOSが初回起動を止めた場合は、「システム設定」→「プライバシーとセキュリティ」を開き、セキュリティまでスクロールして「このまま開く」をクリックしてください。macOS 15以降ではControlキーを押しながらの「開く」では解除できません。

ソースから試す場合は、開発者向けの[ビルド手順](CONTRIBUTING.md)を参照してください。

### キー入力への反応を有効にする

「設定をはじめる」を選ぶと、「システム設定 → プライバシーとセキュリティ → 入力監視」が開き、横に小さな案内ウィンドウが表示されます。Waddlyが一覧にない場合は、実際のアプリアイコンを一覧へドラッグします。ドラッグできない場合は＋ボタンから追加してください。一覧にあるWaddlyのスイッチをオンにします。案内のアニメーションは操作例で、権限の付与やシステム上のドラッグは行いません。確認が出たら「終了して再度開く」を選びます。

案内ウィンドウは邪魔にならない場所へ移動できます。クリックしてから⌘Wを押すと閉じられます。

![Waddlyを入力監視の一覧へドラッグする様子](assets/examples/input-monitoring-guide.gif)

## 自分のペットを使う

### 画風を選んでキャラクターを作る

Waddlyには、画風を選んで生成用プロンプトを用意する専用の「キャラクターを作成」ウィンドウがあります。セットアップガイドの「別のキャラクターを作る」カードの「キャラクター生成を開く…」から、または登録後に「キャラクターを変更…」→「キャラクター生成を開く…」から開きます。ウィンドウは1040 × 720で開き、サイズを変更できます。

1. 「1. 画風を選ぶ」で、下の6つの画風から1つを選びます。「プレビュー」にはその画風の同梱サンプルが表示されます。画風カードかプレビューにポインタを合わせると9ポーズのショーケースが再生され、9コマの帯からは1コマを選べます。Reduce Motion（視差効果を減らす）が有効なときは静止したままです。
2. 「2. 作成方法」で「テキストで説明」「参考画像」「画像＋テキスト」のどれかを選びます。これは画面の案内が変わるだけで、どの画風も9コマの構成は同じです。
3. 「キャラクターの説明」に、作りたいキャラクターを500文字までで書きます。
4. 「生成プロンプト」で合成後のプロンプトを確認します。共通契約の後ろに、選んだ画風の `[Art style]` ブロックが付きます。Waddlyは `{{character}}` を入力した説明で置き換え、空欄のときは既定の行（＜ここに書き換える＞）を残します。
5. 「プロンプトをコピー」（クリップボードのみ）または「ChatGPTで開く」（プロンプトをページのURLに含めてchatgpt.comを開く）を押し、画像生成サービスに貼り付けます。
6. 3×3の透過PNGを生成し、Waddlyに取り込みます。取り込んだ画像は、ほかのシートと同じプレビュー・フレーム調整・適用の流れになります。

画風の選択、説明の入力、プロンプトのコピーで、現在のペットや取り込み中の画像が変わることはありません。Waddlyがテキストや画像を画像生成サービスへ送信することもありません。

| 画風 | 見た目 | サンプル | プロンプト |
| --- | --- | --- | --- |
| ピクセルアート | 限定パレットと硬いエッジの16-bit機風ピクセルアート。 | [pixel-art.png](assets/character-styles/pixel-art.png) | [プロンプト](prompts/pixel-art-ja.md) |
| 手描き | 有機的で少し揺らぐ線に、フラットな塗りとステッカー風の仕上げ。 | [hand-drawn.png](assets/character-styles/hand-drawn.png) | [プロンプト](prompts/hand-drawn-ja.md) |
| ミニマル | 太く単純化したシルエット、一定の線幅、フラットな塗り。 | [iconic.png](assets/character-styles/iconic.png) | [プロンプト](prompts/iconic-ja.md) |
| レトロカートゥーン | 太いインク線、丸みのある形、パイカット眼、落ち着いた配色。 | [retro-cartoon.png](assets/character-styles/retro-cartoon.png) | [プロンプト](prompts/retro-cartoon-ja.md) |
| アニメ | セルシェーディング、先細りの線、重なった瞳のハイライト。 | [anime.png](assets/character-styles/anime.png) | [プロンプト](prompts/anime-ja.md) |
| 切り絵 | 多角形の紙片の重なり、紙の繊維感、内側の縁。 | [paper-cutout.png](assets/character-styles/paper-cutout.png) | [プロンプト](prompts/paper-cutout-ja.md) |

6つのサンプルを明るい背景と暗い背景で並べたものです。

<img src="assets/character-styles/contact-sheet.png" alt="6つの画風を明るい背景と暗い背景で並べた画像" width="900">

サンプルの出典・正規化・既知の制限は [assets/character-styles/README.md](assets/character-styles/README.md) を参照してください。

### 画像を用意する

ペットの写真を用意して、Waddlyの「ChatGPTで開く」を選びます。ChatGPTに写真を添付して画像を作り、Waddlyに戻ってPNGを取り込んでください。他の画像生成サービスを使う場合は「プロンプトをコピー」を選びます。[生成用プロンプトと画像の確認方法](prompts/ja.md)も参照できます。

スプライトシートは手作業で作成することもできます。

| 参照画像                                                    | 3×3スプライトシート                                                         |
| ------------------------------------------------------- | ------------------------------------------------------------------- |
| ![参照用のnyatinte-bot画像](assets/examples/nyatinte-bot.png) | ![nyatinte-botの3×3透過スプライトシート](assets/examples/nyatinte-bot-3x3.png) |

### 便利な機能とデータの保存先

- 透過PNGで、縦横が同じ長さの画像
- 縦横のピクセル数が3で割り切れること
- ファイルサイズは20 MB以下、各辺4096 px以下

- 反応しない場合は、案内の「動作しない場合」からWaddlyを再起動するか、システム設定で入力監視を確認してください。
- 新しいキャラクターを作るときは、「キャラクターを変更…」で表示言語に合った生成用プロンプトをChatGPTで開いたり、コピーしたり、完成したPNGをその画面から取り込んだりできます。ChatGPTを開くとプロンプトがページのURLに含まれるため、ブラウザの履歴にも残ります。「プロンプトをコピー」なら履歴に残りません。
- ペットのサイズ・動作・表示言語・表示先・ログイン時起動・入力監視は、ペットの右クリックメニューまたはメニューバーから変更できます。
- 取り込んだ画像や調整内容はMac内に保存され、元の画像ファイルはそのまま残ります。Waddlyが自分から外部へ画像やプロンプトを送信することはありません。

## プライバシー

キー入力はペットのアニメーションにだけ使い、保存・記録・送信はしません。画像やシェア用の動画・画像はMac上で処理し、自動ではアップロードしません。「Xでポストする」は「#ShareMyWaddly」入りの投稿画面を開くだけで、「ChatGPTで開く」のときだけ同梱のプロンプトがChatGPTに渡ります。

## コントリビュート

開発への参加方法は[CONTRIBUTING.md](CONTRIBUTING.md)を参照してください。

## アンインストール

Homebrewで入れた場合は、次を実行します。

```sh
brew uninstall --cask waddly
```

あわせて「システム設定 → プライバシーとセキュリティ → 入力監視」の一覧から Waddly を削除してください。

DMGで入れた場合は、Waddlyを終了してアプリケーションフォルダのWaddly.appをゴミ箱に入れてください。

## シェアとフィードバック

ペットの様子は X で [#ShareMyWaddly](https://x.com/hashtag/ShareMyWaddly) を付けてシェアしてください。不具合報告や機能要望は [GitHub Issues](https://github.com/nyatinte/Waddly/issues) へ。気に入ったらリポジトリに Star を付けてもらえると嬉しいです。

## ライセンス

ソフトウェアは[MIT License](LICENSE)で公開し、ライセンス文をアプリにも同梱しています。
