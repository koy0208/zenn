---
title: "AI-Readyなデータエンジニアリング：dbtのテストで組むハーネス"
emoji: "🧪"
type: "tech" # tech: 技術記事 / idea: アイデア
topics: [dbt, dataengineering, ai, tdd, test]
published: false
# published_at: 2026-12-15 08:00 # 公開するときに published: true とあわせて戻す
publication_name: finatext
---

<!--
タイトル別案：AI-Readyなデータエンジニアリング：ソフトウェア開発のTDDから紐解く「3層ハーネス」設計論
旧タイトル：AIに伝わり、AIを導くデータ基盤：dbtで組む「検証」と「仕様理解」のハーネス
-->

この記事は、[dbt Advent Calendar 2026](https://qiita.com/advent-calendar/2026/dbt)の15日目の記事です。

## はじめに
ナウキャストでは日々AI活用の幅を広げており、データエンジニアリングの領域でも取り入れる場面が増えてきました。
AIに自律的に動いてもらうには、ハーネス（AIの動きを方向づけ、結果を確かめる仕組み）が欠かせません。ただ、データエンジニアリングにおける開発プラクティスは、まだ発展途上だと感じています。

特に弊社では、データ自体がクライアントへ直接届くプロダクトになっているため、品質をしっかり守ることがとても大切です。
今回は、ソフトウェア開発のTDD（テスト駆動開発）の考え方をヒントに、AIが自律的に開発を進められるデータ基盤「AI-Readyなデータエンジニアリング」について考えてみました。

## 30秒まとめ
- Why（なぜやるか）
  - データエンジニアリングをAIに任せつつ、人間と同等かそれ以上の品質を保ちたい。

- What（なにをやるか）
  - dbtのテスト（Unit Tests / Data Tests）に、「品質を守る（検証）」と「AIに仕様を伝える（仕様理解）」の2つの役割を持たせる。

- How（どうやるか）
  - Unit Tests で、入力と出力の例を使ってSQLの計算ロジックを固定する。
  - Data Tests で、本番データの健全性を確かめつつ、粒度やコード値をYAMLに書き出しておく。
  - ルール定義（CLAUDE.md など）と、hook や権限による制限で、全体の流れをコントロールする。

## ソフトウェアエンジニアリングのTDDからデータエンジニアリングへ

TDDは、コードを書く前に仕様を整理してテストに落とし込み、そのテストを仕様書として実装を進める手法です。AIが自律的に開発するときの品質を保つうえでも相性がよく、弊社のソフトウェア開発でも取り入れています。

とはいえ、データエンジニアリングにそのまま当てはめようとすると、いくつか壁にぶつかりました。
- SQLの変換ロジックが正しくても、実データに想定外の不備があればエラーになる。最悪の場合、誤ったデータがそのまま外に出てしまう。
- SQL単体ではテーブルの粒度やカラムの値が読み取りにくく、AIが推測でテストを書きがち。
- テーブル同士の依存やカラム数が多いデータモデリングでは、すべてのモデルにTDDを適用するとコストが見合わない。

こうした課題を乗り越えるために、データエンジニアリングならではのTDDを3つの層で捉え直してみました。各層が「検証」と「仕様理解」の両面を担う構成です。

| 層 | dbtの仕組み | 検証（守る） | 仕様理解（教える） |
| --- | --- | --- | --- |
| ロジック | Unit Tests | SQLの計算ロジックをモックで素早く検証する | 入出力の具体例から、モデルが満たすべき変換仕様（ビジネスルール）を伝える |
| 実データ | Data Tests | `unique` / `not_null` / 業務ルールで本番データの品質を守る | `unique` で粒度、`accepted_values` でコード値、`relationships` でJOINキーを伝える |
| 制御 | ルール定義（CLAUDE.md など）+ hook・権限 | AIの作業手順を定め、守られないと困るルールは hook や権限で強制する | テスト実行手順や規約を伝え、YAMLを最新の仕様書に保つ |

ロジックと実データの層は、AIにとってのデータ仕様書（コンテキスト）の役割を果たしてくれます。そして制御の層は、その仕様書を正しく作らせ、最新に保ち続けるための仕組みです。


## 具体的にどうやるか？
ここからは、「注文データ（`stg_orders`）から、注文のファクトテーブル（`fct_orders`）をつくる」という例で、TDDの流れを追ってみましょう。

<!-- 実行できるサンプル: script/20261206_ai_ready_dbt_harness（make case1 = ケースA / make case2 = ケースBのテストを置いた状態） -->

- 満たすべきビジネスルール
  - 売上の対象は、完了（`completed`）と発送済み（`shipped`）で、支払い完了（`paid`）とキャンセル（`cancelled`）は除く
  - 注文金額が3,000円未満なら送料500円、3,000円以上なら0円
- 依頼プロンプト
  - `stg_orders` から売上対象となる注文のファクトテーブル `fct_orders` を作成してください。送料は注文金額が3,000円以上なら無料、未満なら500円とし、送料を含めた合計金額（`total_amount`）も算出してください。
- サンプルデータ（6行）

| order_id | status | amount | 仕込み |
| --- | --- | --- | --- |
| 1 | completed | 2000 | 通常（送料500） |
| 2 | completed | 3000 | 境界値（送料0） |
| 3 | shipped | 5000 | `shipped` も対象 |
| 4 | cancelled | 4000 | 除外対象 |
| 5 | completed | NULL | 実データの異常 |
| 6 | paid | 2000 | 除外対象 |


### ケースA：ハーネスなし
まずはテストやYAMLの定義を何も置かず、先ほどのプロンプトだけをAIに渡して `fct_orders.sql` を作ってもらうケースから見ていきます。
たとえば、次のようなSQLができあがったとします。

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

このSQLで `dbt run` を回してみると、構文エラーはないためそのまま通ってしまいます。
ところが、出力されたテーブルの中身をみてみると、次のように想定と食い違っています。

| order_id | status | amount | shipping_fee | total_amount |
| --- | --- | --- | --- | --- |
| 1 | completed | 2000 | 500 | 2500 |
| 2 | completed | 3000 | 500 | 3500 |
| 3 | shipped | 5000 | 0 | 5000 |
| 5 | completed | NULL | 500 | NULL |
| 6 | paid | 2000 | 500 | 2500 |

- 仕様の推測ミス：`paid` が含まれてしまっている（注文6）。
- ロジックの境界値ミス：本来0円の送料が500円になっている（注文2）。
- 実データの NULL 混入：`amount` の欠損に気づかず、`total_amount` が NULL のまま出力されている（注文5）。

ハーネスがない状態だと、結局は人間が出力を目視でチェックしなければなりません。これでは、AIに自律的に開発を任せるのは難しそうです。

### ケースB：ハーネスあり
次に、ハーネスを整えた状態で同じプロンプトをAIに渡してみます。

#### 1. 要件定義：上流のYAMLから仕様を言語化する

いきなりSQLを書き始めるのではなく、まずは `stg_orders.yml` を読み込んで仕様を整理するところから。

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

`accepted_values` を見れば、`status` に4つの値があることがひと目で読み取れます。このうち `paid` と `cancelled` を対象外にすること、そして `total_amount` に NULL を許さないことを、人間とすり合わせておきます。

- 確定した仕様
  - 抽出条件：`completed` / `shipped` を売上対象とし、`paid` / `cancelled` は除外
  - 計算ロジック：`amount < 3000` は送料 500、`amount >= 3000` は 0
  - 品質要件：`order_id` は `unique` / `not_null`、`total_amount` は `not_null`

#### 2. テストを先に書く

仕様が固まったら、SQLより先にテストを書かせるステップです。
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

#### 3. SQLを実装する

続いて `fct_orders.sql` を実装し、Unit Test を走らせます。
もしAIが `amount > 3000` と境界値を書き間違えたり、対象の `status` を取りこぼしたりしても、テストが FAIL して気づける仕組みです。そのため、AI自身の手で修正まで完結できます。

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

#### 4. 仕様にないエラーを検知し、人間に確認する

最後に `dbt build` で実データを流してみると、`total_amount` の `not_null` テストが FAIL します。
AIはこれを勝手に判断せず、人間へどう対応すべきか確認してくれる流れです。

AIからの確認（例）

> `total_amount` の `not_null` テストが失敗しました。`order_id = 5`（`completed`）の `amount` が NULL です。除外・0円扱い・上流修正のどれで対応しますか？

人間が方針を決めれば、そのルールを Unit Test にも反映して仕様と実装をアップデートしていけます。
ハーネスがあれば、「仕様のすり合わせ → 自律的なバグ修正 → 実データの異常検知」までが一貫して回るようになります。TDDを取り入れることで、人間が介在するタイミングを最小限に抑えられるのも大きなメリットです。

| 軸 | ケースA：ハーネスなし | ケースB：ハーネスあり |
| --- | --- | --- |
| 仕様の理解 | プロンプトから推測する（`paid` が混ざる） | 上流のYAMLを読み、人間とすり合わせる |
| ロジックの検証 | なし（`dbt run` は成功する） | Unit Test が FAIL し、AIが自律的に修正する |
| 実データの異常 | 気づかない（`total_amount` が NULL のまま） | `not_null` が検知し、人間に方針を確認する |
| 人間の役割 | 出力を手作業で確認する | 仕様のすり合わせと、異常時の判断 |

:::message
なお、どこまでをAIに任せるかは、組織やチームの方針によって変わってきます。ここではAIが自分でテストを流す形で紹介しましたが、弊社ではAIに `dbt build` などの実行権限は渡していません。人間がビルドを実行して結果をAIへ返す運用にして、意図的に人間をループへ組み込んでいます。
:::

## 制御のハーネス
制御のハーネスは、TDD全体の流れをうまくオーケストレーションするための仕組みです。
たとえば、プロンプトでシンプルに次のように指示したとしましょう。

```
stg_orders から fct_orders をTDDで実装してください
```

これだけでもAIはそれっぽく動いてくれます。ただ、いざ実務で回してみると、次のようなことが起きがちです。

- テストが落ちたとき、YAMLの期待値や `not_null` の制約を緩めて無理やり PASS させてしまう
- 上流のYAMLを確認せず、曖昧な推測のままテストとSQLを同時に書いてしまう
- 実データで NULL が出たとき、人間に確認せず `COALESCE(amount, 0)` などで独断で埋めてしまう
- 単純なモデルにまで片っ端から Unit Test を書いてしまい、保守コストが膨れ上がる

こうしたAIの挙動を防ぐのが、制御のハーネスの役目で、ルール定義と、それを強制する仕掛け（hook や権限）を組み合わせて作ります。

たとえば、ルール定義は次のような設計です。

```markdown:CLAUDE.md
## dbt 開発ルール
### TDDの進め方
1. SQLを書く前に、必ず上流モデルのYAMLを確認して仕様を言語化し、ユーザーと合意する
2. テストと実装は別のサブエージェントに依頼し、実装のサブエージェントはテストを書き換えない
3. 実データの検証で仕様外の異常（NULLや重複）が出た場合は、勝手に補完せずユーザーに方針を確認する
4. Unit Tests は複雑な条件分岐や重要ロジックに絞り、単純な変換モデルには書かない
```

2の「サブエージェント」とは、親となるAIから作業を任される別のAIのこと。テストを書く役と実装する役を分けておけば、実装の都合でテストを書き換えられるのを防げます。

もっとも、ルール定義はあくまでプロンプトなので、AIが守らないこともあります。絶対に守ってほしいルールは、hook や権限設定のような、決定論的な仕組みでガードするのが安心です。Claude Code なら、hooks や deny ルールが活用できます。
弊社でも、プロンプトでお願いする前に「仕組みで止められないか？」を先に考えるようにしています。先ほどの「AIに `dbt build` の実行権限を与えない」も、その工夫のひとつです。

これに加えて、データモデリングの知見やテストの書き方、レビューの観点などをコンテキストとして渡しておくと、品質はさらに安定します。
たとえば、Unit Tests と Data Tests の書き分け基準は次のように整理しています。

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

また、こうした制御の仕組みは特定のプロジェクトだけに閉じず、横断的なハーネス基盤として整えておくことも大切です。

弊社でも、リポジトリごとにルールが属人化しないよう、開発組織全体で使い回せる横断的なハーネスづくりを進めています。

https://zenn.dev/finatext/articles/5f8e8dc8a4bc41


## まとめ

これまでは人間の暗黙知に頼っていたコード品質やデータ品質を、いかにAIへコンテキストとして渡せるか。ここがこれからのカギになってきます。
dbtのテストは、品質を守る「検証」であると同時に、仕様をAIに伝える「手段」としても有用です。
最近の自分の仕事も、SQLを速く書くことから、AIが自律的に動けるハーネスを設計することへと移ってきたなと感じています。

今後も「ハーネスをつくる → コードを書かせる → ハーネスを磨く」というサイクルを回しながら、「AI-Readyなデータエンジニアリング」に取り組んでいきます！

## 参考

- [Unit testing in dbt for test-driven development](https://docs.getdbt.com/blog/announcing-unit-testing)
- [Unit tests - When to add a unit test to your model](https://docs.getdbt.com/docs/build/unit-tests#when-to-add-a-unit-test-to-your-model)
- [Test smarter not harder: Where should tests go in your pipeline?](https://docs.getdbt.com/blog/test-smarter-where-tests-should-go)
- [What data tests should I add to my project?](https://docs.getdbt.com/faqs/Tests/recommended-tests)
- [What's a Primary Key and Why Do We Test Them?](https://docs.getdbt.com/blog/primary-key-testing)
- [dbt-agent-skills](https://github.com/dbt-labs/dbt-agent-skills)