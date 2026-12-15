---
title: "AI-Readyなデータエンジニアリング：dbtのテストで組むハーネス"
emoji: "🧪"
type: "tech" # tech: 技術記事 / idea: アイデア
topics: [dbt, dataengineering, ai, tdd, test]
published: false
# published_at: 2026-12-15 08:00 # 公開するときに published: true とあわせて戻す
publication_name: finatext
---

この記事は、[dbt Advent Calendar 2026](https://qiita.com/advent-calendar/2026/dbt)の15日目の記事です。

## はじめに
こんにちは！ナウキャストアナリティクスエンジニアの山本です。

ナウキャストでは日々AI活用の幅を広げており、データエンジニアリングの領域でも取り入れる場面が増えてきました。
AIの自律的な開発には、ハーネスの仕組みが欠かせませんが、データエンジニアリングにおける開発プラクティスは、まだ発展途上だと感じています。

特に弊社では、データ自体がクライアントへ直接届くプロダクトになっているため、開発の中でデータの品質を担保することが重要になってきます。
今回は、ソフトウェア開発の**TDD**（テスト駆動開発）の考え方をヒントに、AIが自律的に開発を進められるデータ基盤「AI-Readyなデータエンジニアリング」について考えてみました。

## 30秒まとめ
- Why（なぜやるか）
  - データエンジニアリングをAIに任せつつ、人間と同等かそれ以上の品質を保ちたい。

- What（なにをやるか）
  - dbtのテストに、「AIに仕様を伝える（仕様理解）」と「品質を守る（検証）」の2つの役割を持たせる。

- How（どうやるか）
  - Unit Tests で、入力と出力の例を使ってSQLの計算ロジックを固定する。
  - Data Tests で、本番データの健全性を確かめつつ、粒度やコード値をYAMLに書き出しておく。
  - ルール定義（AGENTS.md など）と、hook や権限による制限で、全体の流れをコントロールする。

## ソフトウェアエンジニアリングのTDDからデータエンジニアリングへ

TDDは、**コードを書く前にテストを書き、そのテストを仕様書として実装を進める手法**です。AI開発のハーネスとしても相性がよく、弊社のソフトウェア開発でも取り入れています。
とはいえ、データエンジニアリングにそのまま当てはめようとすると、いくつかの課題がありました。
ここでは「注文データ（`stg_orders`）から、注文のファクトテーブル（`fct_orders`）をつくる」という例で、ハーネスがない場合とある場合の挙動を比べてみます。

### 題材
- 満たすべきビジネスルール
  - 売上の対象は、完了（`completed`）と発送済み（`shipped`）で、支払い完了（`paid`）とキャンセル（`cancelled`）は除く
  - 注文金額が3,000円未満なら送料500円、3,000円以上なら0円
- 依頼プロンプト
>`stg_orders` から売上対象となる注文のファクトテーブル `fct_orders` を作成してください。送料は注文金額が3,000円以上なら無料、未満なら500円とし、送料を含めた合計金額（`total_amount`）も算出してください。TDDで実装してください。
- サンプルデータ（6行）

| order_id | status | amount | 仕込み |
| --- | --- | --- | --- |
| 1 | completed | 2000 | 通常（送料500） |
| 2 | completed | 3000 | 境界値（送料0） |
| 3 | shipped | 5000 | `shipped` も対象 |
| 4 | cancelled | 4000 | 除外対象 |
| 5 | completed | NULL | 実データの異常 |
| 6 | paid | 2000 | 除外対象 |

:::message
今回の題材はかなり単純にしています。
この程度なら、最近のモデルが間違えることはほぼありませんし、単純なロジックなので Unit Test を書かない場合もあります。
複雑なビジネスルールやSQLで起きる誤りを、わかりやすい形に置き換えた例として読んでください。
:::

## ケースA：ハーネスなし
まずは、テストやYAML、ルール定義を何も置かず、先ほどのプロンプトだけをAIに渡すケースから見ていきます。
「TDDで」と頼んでいるので、AIはテストも一緒に書いてくれます。たとえば、次のようなSQLとテストができあがったとします。

```sql:fct_orders.sql
-- ケースA：起こりうる誤りを再現した例
with orders as (
    select * from {{ ref('stg_orders') }}
)

select
    order_id,
    status,
    amount,
    -- 境界値ミス: 3,000円「以上」を `>` と書いてしまい、3,000円ちょうどに送料500円がつく
    -- さらに amount が NULL の行も else 500 に落ちてしまう
    case
        when amount > 3000 then 0
        else 500
    end as shipping_fee,
    -- NULL混入: amount が NULL のまま加算され、total_amount も NULL になる
    amount + case
        when amount > 3000 then 0
        else 500
    end as total_amount
from orders
-- 仕様の推測ミス: 売上対象の status がわからず、cancelled だけを除外して paid が混ざる
where status not in ('cancelled')
```

```yaml:fct_orders.yml
# ケースA：AIが自分で書いたテスト
unit_tests:
  - name: test_fct_orders_shipping
    model: fct_orders
    given:
      - input: ref('stg_orders')
        rows:
          - { order_id: 1, status: 'completed', amount: 2000 }
          - { order_id: 2, status: 'completed', amount: 3000 }
          - { order_id: 4, status: 'cancelled', amount: 4000 }
          - { order_id: 6, status: 'paid',      amount: 2000 }
    expect:
      rows:
        - { order_id: 1, status: 'completed', amount: 2000, shipping_fee: 500, total_amount: 2500 }
        # テストを緩める: 最初は送料0円と書いていたが、FAIL したので実装に合わせて500円に書き換える
        - { order_id: 2, status: 'completed', amount: 3000, shipping_fee: 500, total_amount: 3500 }
        # 推測のまま書く: 仕様を確かめず、paid を売上対象として期待値に入れる
        - { order_id: 6, status: 'paid',      amount: 2000, shipping_fee: 500, total_amount: 2500 }
```

`dbt build` を回してみると、テストはすべて PASS します。
しかし、出力されたテーブルの中身をみてみると、次のように想定と食い違っています。

| order_id | status | amount | shipping_fee | total_amount |
| --- | --- | --- | --- | --- |
| 1 | completed | 2000 | 500 | 2500 |
| 2 | completed | 3000 | 500 | 3500 |
| 3 | shipped | 5000 | 0 | 5000 |
| 5 | completed | NULL | 500 | NULL |
| 6 | paid | 2000 | 500 | 2500 |

対象外のはずの `paid` の注文が売上に混ざり（注文6）、3,000円ちょうどの注文には、本来かからない送料が500円ついています（注文2）。`amount` が欠損した注文は、`total_amount` が NULL のまま出力されています（注文5）。
また、AIはテストが PASS するように、`paid` を売上対象として期待値に書き、送料のテストが落ちたときには、期待値のほうを実装に合わせて500円に書き換えています。

テストが通っていても、結局は人間が出力を目視でチェックしなければなりません。これでは、AIに自律的に開発を任せるのは難しそうです。



## dbtのテストで組む3層のハーネス
ケースAの例から、ソフトウェア開発のTDDをデータエンジニアリングにそのまま当てはめたときの課題がみえてきます。

- SQLが正しくても、実データに想定外の不備があれば、誤ったデータがそのまま外に出る（注文5の NULL）。
- テーブルの粒度やカラムの値がコードから読み取りにくく、AIが推測でテストを書いてしまう（`paid` の混入）。
- すべてのモデルにTDDを適用すると、テストが膨大になる（今回の例は1モデルですが、モデルが増えるほど顕著です）。

データエンジニアリングでは、ロジックの正しさに加え、実データそのものの検証と、データの仕様をAIに伝える手段、そして、どこにテストを書くかも含めて、TDDの流れをAIに守らせる仕組みが必要になります。

こうした課題を乗り越えるために、データエンジニアリングのTDDとして3つの層で整理してみました。各層が「仕様理解」と「検証」の両面を担う構成です。

| 層 | dbtの仕組み | 仕様理解（教える） | 検証（守る） |
| --- | --- | --- | --- |
| ロジック | Unit Tests | 入出力の具体例から、モデルが満たすべき変換仕様（ビジネスルール）を伝える | SQLの計算ロジックを検証する |
| 実データ | Data Tests | `unique` で粒度、`accepted_values` でコード値、`relationships` でJOINキーを伝える | `unique` / `not_null` / 業務ルールで本番データの品質を守る |
| 制御 | ルール定義（AGENTS.md など）+ hook・権限 | テスト実行手順や規約を伝え、YAMLを仕様書として保つ | AIの作業手順を定め、守られないと困るルールは hook や権限で強制する |

ロジックの層と実データの層は、お互いを補い合う関係です。
Unit Tests は自分で用意した入力で動かすので、実データに不備があっても気づけません。逆に Data Tests は、実データの状態は確かめられても、計算ロジックの正しさまでは保証してくれません。

また、ケースAで見たように、プロンプトで頼むだけでもAIはTDDをそれっぽく進めてくれますが、テストを緩めたり、推測のまま書き進めたりします。
これを防ぐための仕組みが制御の層のルール定義です。

ルール定義とは、AGENTS.md や、Claude Code でいう CLAUDE.md・rules のことで、各セッションに自動で読み込まれます。
これがあることで、仮に人間がTDDなどを知らなかったとしても、AIは常に同じ手順で開発を進められるため、人間の技術力を問わず開発の品質を担保できます。

## ケースB：ハーネスあり
ハーネスを整えた状態で同じプロンプトをAIに渡してみましょう。

### 0. 事前準備：制御の層のルール定義を置く
あらかじめ用意しておくのは、ルール定義と、上流モデル `stg_orders` の Data Tests です。
たとえば、ルール定義は次のような設計です。

```markdown
## dbt 開発ルール
### TDDの進め方
1. SQLを書く前に、必ず上流モデルのYAMLを確認して仕様を言語化し、ユーザーと合意する
2. テストと実装は別のサブエージェントに依頼し、実装のサブエージェントはテストを書き換えない
3. 実データの検証で仕様外の異常（NULLや重複）が出た場合は、勝手に補完せずユーザーに方針を確認する
4. Unit Tests は複雑な条件分岐や重要ロジックに絞り、単純な変換モデルには書かない
```

### 1. 要件定義：上流のYAMLから仕様を言語化する
プロンプトを受け取ったAIは、ルール1にしたがって、いきなりSQLを書き始めず、まず `stg_orders.yml` を読み込んで仕様を整理します。

```yaml:stg_orders.yml
models:
  - name: stg_orders
    columns:
      - name: order_id
        data_tests: [unique, not_null]
      - name: status
        data_tests:
          - accepted_values:
              arguments:
                values: ["completed", "shipped", "paid", "cancelled"]
```

`accepted_values` を見れば、`status` に4つの値があることがひと目で読み取れます。このうち `paid` と `cancelled` を対象外にすること、そして `total_amount` に NULL を許さないことを、人間とすり合わせます。

- 確定した仕様
  - 抽出条件：`completed` / `shipped` を売上対象とし、`paid` / `cancelled` は除外
  - 計算ロジック：`amount < 3000` は送料 500、`amount >= 3000` は 0
  - 品質要件：`order_id` は `unique` / `not_null`、`total_amount` は `not_null`

### 2. テストを先に書く

仕様が固まったら、先にテストを書きます。ルール2にしたがって、ここはテスト担当のサブエージェントの仕事です。
このテストはコード品質を守るだけでなく、この先モデルが参照されるときのコンテキストにもなってくれます。

```yaml:fct_orders.yml
models:
  - name: fct_orders
    columns:
      - name: order_id
        data_tests: [unique, not_null]
      - name: total_amount
        data_tests: [not_null]

unit_tests:
  - name: test_fct_orders_shipping
    model: fct_orders
    given:
      - input: ref('stg_orders')
        rows:
          - { order_id: 1, status: 'completed', amount: 2000 }
          - { order_id: 2, status: 'completed', amount: 3000 }
          - { order_id: 3, status: 'shipped',   amount: 5000 }
          - { order_id: 4, status: 'cancelled', amount: 4000 }
          - { order_id: 6, status: 'paid',      amount: 2000 }
    expect:
      rows:
        - { order_id: 1, status: 'completed', amount: 2000, shipping_fee: 500, total_amount: 2500 }
        - { order_id: 2, status: 'completed', amount: 3000, shipping_fee: 0,   total_amount: 3000 }
        - { order_id: 3, status: 'shipped',   amount: 5000, shipping_fee: 0,   total_amount: 5000 }
```

### 3. SQLを実装する

続いて、実装担当のサブエージェントが `fct_orders.sql` を実装し、Unit Test を走らせます。
もしAIが `amount > 3000` と境界値を書き間違えたり、対象の `status` を取りこぼしたりしても、テストが FAIL します。実装担当はテストを書き換えられないので、SQLの側を直すことになり、AI自身の手で修正まで完結できます。

```sql:fct_orders.sql
with orders as (
    select * from {{ ref('stg_orders') }}
)

select
    order_id,
    status,
    amount,
    case when amount >= 3000 then 0 else 500 end as shipping_fee,
    amount + case when amount >= 3000 then 0 else 500 end as total_amount
from orders
where status in ('completed', 'shipped')
```

### 4. 仕様で決めていなかった異常を検知し、人間に確認する

最後に `dbt build` で実データを流してみると、`total_amount` の `not_null` テストが FAIL します。
AIはこれを勝手に判断せず、ルール3にしたがって、人間へどう対応すべきか確認してくれる流れです。

AIからの確認（例）

> `total_amount` の `not_null` テストが失敗しました。`order_id = 5`（`completed`）の `amount` が NULL です。除外・0円扱い・上流修正のどれで対応しますか？

人間が方針を決めれば、そのルールを Unit Test にも反映して仕様と実装をアップデートしていけます。

## ケースAとケースBの比較
2つのケースを並べると、次のようになります。

| 軸 | ケースA：ハーネスなし | ケースB：ハーネスあり |
| --- | --- | --- |
| 仕様の理解 | プロンプトから推測する（`paid` が混ざる） | 上流のYAMLを読み、人間とすり合わせる |
| ロジックの検証 | テストを実装に合わせて書き換える（誤りごと PASS する） | Unit Test が FAIL し、AIが自律的に修正する |
| 実データの異常 | 気づかない（`total_amount` が NULL のまま） | `not_null` が検知し、人間に方針を確認する |
| 人間の役割 | 出力を手作業で確認する | 仕様のすり合わせと、異常時の判断 |


## 制御の層をさらに進化させる
### 守ってほしいルールは、決定論的な仕組みで強制する
ルール定義はあくまでプロンプトなので、AIが守らないこともあります。
守ってほしいルールは、AIの判断に左右されない決定論的な仕組みでガードできないかを、優先的に考えることが大切です。

dbtのテストもその一つで、AIが何を書いても同じ基準で PASS / FAIL を返してくれるので、決定論的なハーネスと考えることもできます。
また、hook や権限設定もこれにあたります。たとえば、TDDの流れを守らせるには、次のようなガードが考えられます。

- テストのYAMLがまだないモデルのSQLを書こうとしたら、hook でブロックする
- 実装担当のサブエージェントがテストのYAMLを編集しようとしたら、hook でブロックする

上記の他にも、AIにあたえる権限で、実行できる動作を制限することも決定論的な仕組みです。
たとえば、AIが自分でテストを流すには `dbt build` などの実行権限が必要ですが、権限を広く渡してしまうと、想定しないデータが勝手に作られたり、本番データが壊れたりすることが起こりえます。
これをプロンプトや hook で防ぐのではなく、その手前の、AIに渡す権限の段階で、`dbt build` できる範囲や環境をしぼっておくわけです。
AIエージェントに渡す権限については、次の記事も参考にしてください。

https://zenn.dev/finatext/articles/snowflake-agent-identity-introduction

### 知見をコンテキストとして渡す
データモデリングの知見やテストの書き方、レビューの観点などをコンテキストとして渡しておくと、品質はさらに安定します。
たとえば、ルール4を具体化した Unit Tests と Data Tests の書き分け基準は以下の通りです。

```markdown
## Unit Tests
- 書くべきケース
  - 複雑なロジック：正規表現、日付計算、ウィンドウ関数、分岐の多い `case when`、切り捨て
  - 入力データを加工する独自のロジック
  - 過去にバグが報告されたロジック
  - 実データにまだ現れていないエッジケース
  - リファクタリングする前の変換ロジック
- 書かなくてよいケース
  - `min()` のような標準の関数だけで済む変換（ウェアハウス側でテスト済みのため）
- レイヤーごとの判断
  - Staging：基本は書かない
  - Intermediate / Marts：複雑なビジネスロジックや重要KPIに集中させる

## Data Tests
- 書くべきケース
  - 主キー（`unique` / `not_null`）。SQLに `DISTINCT` や `IS NOT NULL` があっても書く（粒度の宣言になり、AIが読む仕様になるため）
  - 下流が強く依存する重要カラムの `accepted_values`
  - 業務上の品質要件（NULL を許容しない金額など）
- 書かなくてよいケース
  - Source でテスト済みの内容の繰り返し
- レイヤーごとの判断
  - Staging：主キーと、重要カラムの `accepted_values`
  - Intermediate / Marts：主キーと、業務上の品質要件
```

### 必要なときに、必要な分だけ読ませる
こうした知見をすべてルール定義に書くと、毎回のセッションで読み込まれるコンテキストが膨らんでしまいます。
弊社では、開発の流れそのものは skills として定義しています。ルール定義に書くのは、「データエンジニアリングの開発ではこのスキルを使う」「開発、レビューするときは設計ドキュメントを読む」といった入口だけです。
詳細は必要になったときにだけ読み込まれる、いわゆる progressive disclosure の構成にしています。

こうした制御の仕組みは特定のプロジェクトだけに閉じず、横断的なハーネス基盤として整えておくことも大切です。

弊社でも、リポジトリごとにルールが属人化しないよう、開発組織全体で使い回せる横断的なハーネスづくりを進めています。

https://zenn.dev/finatext/articles/5f8e8dc8a4bc41


## まとめ

これまでは人間の暗黙知に頼っていたコード品質やデータ品質を、いかにAIへコンテキストとして渡せるか。ここがこれからのカギになってきます。
dbtのテストは、AIに仕様を伝える「仕様理解」と、品質を守る「検証」の両方を担ってくれます。
最近の自分の仕事も、SQLを速く書くことから、AIが自律的に動けるハーネスを設計することへと移ってきたなと感じています。

今後も「ハーネスをつくる → コードを書かせる → ハーネスを磨く」というサイクルを回しながら、「AI-Readyなデータエンジニアリング」に取り組んでいきます！

## 参考

- [Unit testing in dbt for test-driven development](https://docs.getdbt.com/blog/announcing-unit-testing)
- [Unit tests - When to add a unit test to your model](https://docs.getdbt.com/docs/build/unit-tests#when-to-add-a-unit-test-to-your-model)
- [Test smarter not harder: Where should tests go in your pipeline?](https://docs.getdbt.com/blog/test-smarter-where-tests-should-go)
- [What data tests should I add to my project?](https://docs.getdbt.com/faqs/Tests/recommended-tests)
- [What's a Primary Key and Why Do We Test Them?](https://docs.getdbt.com/blog/primary-key-testing)
