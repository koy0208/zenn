---
title: "AI-Readyなデータエンジニアリング：dbtのテストで組むハーネス"
emoji: "🧪"
type: "tech" # tech: 技術記事 / idea: アイデア
topics: [dbt, dataengineering, ai, tdd, test]
published: false
published_at: 2026-12-14 08:00
publication_name: finatext
---

<!--
タイトル別案：AI-Readyなデータエンジニアリング：ソフトウェア開発のTDDから紐解く「3層ハーネス」設計論
旧タイトル：AIに伝わり、AIを導くデータ基盤：dbtで組む「検証」と「仕様理解」のハーネス
-->

<!-- TODO: アドベントカレンダーの記事なら、ここに案内の1行を入れる -->

## はじめに
ナウキャストでは日々AI活用の幅を広げており、データエンジニアリングの領域でも取り入れる場面が増えてきました。
AIに自律的に動いてもらうためにはハーネス（AIの動きを方向づけ、結果を確かめる仕組み）が不可欠となりますが、
データエンジニアリングの領域においての開発プラクティスはまだ発展途上だと感じています。

特に弊社では、データ自体がクライアントへ見えるプロダクトとして提供されているため、データの質を担保することが欠かせません。
今回は、ソフトウェア開発におけるTDD（テスト駆動開発）の考え方をヒントに、AIが自律的に開発を進められるデータ基盤「AI-Readyなデータエンジニアリング」について考えてみます。

## 30秒まとめ
- Why（なぜやるか）
  - AIにデータエンジニアリングを任せて、品質は人間同等かそれ以上を担保したい。

- What（なにをやるか）
  - dbtのテスト（Unit Tests / Data Tests）に、「品質を守る（検証）」と「AIに仕様を教える（仕様理解）」の役割を担わせる。

- How（どうやるか）
  - Unit Tests で、SQLの計算ロジックを入力と出力の例で固定する。
  - Data Tests で、本番データの健全性を確かめる。同時に、粒度やコード値をYAMLに明文化する。
  - ルール定義（CLAUDE.md など）と、hook や権限による強制で、全体をオーケストレーションする。

## ソフトウェアエンジニアリングのTDDからデータエンジニアリングへ

TDDは、コードを書く前に仕様を明確にし、テストとして仕様をコードに変換する、そして、テストを仕様書として実装することで、
AIが自律的に開発していくなかでの品質担保として有用で、弊社のソフトウェア開発にも取り入れています。

とはいえ、データエンジニアリングにそのまま取り入れようとすると、いくつかの課題がありました。
- SQLの変換ロジックが正しくても、実データに想定していないバグがあれば、エラーになる、最悪の場合間違ったデータが外に出る。
- テーブルの粒度やカラムの値がSQL単体からは読み取りにくく、AIが推測してテストを実装しがち。
- テーブル間の依存やカラム数が多いデータモデリングでは、すべてのモデルにTDDを回すのは過剰になりやすい。


上記課題を解決するためにデータエンジニアリングにおけるTDDを以下のように再考しました。
各層が検証と仕様理解の両面を担っています。

| 層 | dbtの仕組み | 検証（守る） | 仕様理解（教える） |
| --- | --- | --- | --- |
| ロジック | Unit Tests | SQLの計算ロジックをモックで高速に検証する | 入出力の具体例から、モデルが満たすべき変換仕様（ビジネスルール）を伝える |
| 実データ | Data Tests | `unique` / `not_null` / 業務ルールで本番データの品質を守る | `unique` で粒度、`accepted_values` でコード値、`relationships` でJOINキーを伝える |
| 制御 | ルール定義（CLAUDE.md など）+ hook・権限 | AIの作業手順を規定し、守られないと困るルールは hook や権限で強制する | テスト実行手順や規約を伝え、YAMLを最新の仕様書に保つ |

ロジックと実データの層は、AIにとってのデータの仕様書（コンテキスト）です。そして制御の層は、そのコンテキストを正しく作らせ、最新状態に保ち続けるための仕組みになります。



<!-- TODO: 3層の関係を示す図を1枚 -->
## 具体的にどうやるか？
では、ここからは、「注文のデータ（`stg_orders`）から、注文のファクトテーブル（`fct_orders`）をつくる」を例にして、TDDの流れをおってみます。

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
まずはテストやYAMLの定義を一切置かず、先ほどのプロンプトだけをAIに渡して `fct_orders.sql` を作ってもらうケースです。
たとえば、次のようなSQLができたとします。

```sql
-- fct_orders.sql（ケースA：起こりうる誤りを再現した例）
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
このSQLで `dbt run` を実行すると、構文エラーはないため成功します。
しかし、出力されたテーブルの中身を見てみると、次のように3箇所とも想定とは異なる結果です。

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

ハーネスがない状態だと、人間が出力を手作業で確認することになり、AIに自律的に開発を任せるのは難しくなってしまいます。

### ケースB：ハーネスあり
次に、ハーネスを整えた状態で同じプロンプトをAIに渡してみます。

1. 要件定義：上流のYAMLから仕様を言語化する（実データの層：仕様理解）

いきなりSQLを書かず、`stg_orders.yml` を読み込んで仕様を整理します。

```yaml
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

`accepted_values` から、`status` が4種類あることがわかります。このうち `paid` と `cancelled` を対象外にすること、`total_amount` は NULL を許容しないことを人間とすり合わせます。

- 確定した仕様
  - 抽出条件：`completed` / `shipped` を売上対象とし、`paid` / `cancelled` は除外
  - 計算ロジック：`amount < 3000` は送料 500、`amount >= 3000` は 0
  - 品質要件：`order_id` は `unique` / `not_null`、`total_amount` は `not_null`

1. テストを先に書く

仕様が固まったら、SQLより先にテストを書かせます。
これが、コード品質を担保するとともに、今後使われるモデルのコンテキストにもなります。

```yaml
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

1. SQLを実装する

続いて `fct_orders.sql` を実装し、Unit Test を実行します。
仮にAIが `amount > 3000` と境界値を間違えたり、採用する `status` が漏れていたりするとテストが FAIL するため、AIが自律的に修正できます。

```sql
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

1. 仕様にないエラーを検知し、人間に確認する

最後に `dbt build` で実データを流すと、`total_amount` の `not_null` テストが FAIL します。
AIはこれを勝手に握りつぶさず、人間へ方針を確認します。

AIからの確認（例）

> `total_amount` の `not_null` テストが失敗しました。`order_id = 5`（`completed`）の `amount` が NULL です。除外・0円扱い・上流修正のどれで対応しますか？

人間が方針を決めれば、そのルールを Unit Test にも反映して仕様と実装をアップデートできます。
ハーネスがあることで、「仕様のすり合わせ → 自律的なバグ修正 → 実データ異常の検知」までが一貫して回るようになります。

TDDで実装することで、人間が開発ループに介在するタイミングを最小限にすることができます。

| 軸 | ケースA：ハーネスなし | ケースB：ハーネスあり |
| --- | --- | --- |
| 仕様の理解 | プロンプトから推測する（`paid` が混ざる） | 上流のYAMLを読み、人間とすり合わせる |
| ロジックの検証 | なし（`dbt run` は成功する） | Unit Test が FAIL し、AIが自律的に修正する |
| 実データの異常 | 気づかない（`total_amount` が NULL のまま） | `not_null` が検知し、人間に方針を確認する |
| 人間の役割 | 出力を手作業で確認する | 仕様のすり合わせと、異常時の判断 |

なお、どこまでをAIに任せるかは、組織やチームによって変わります。ここではAIが自分でテストを流す形で説明しましたが、弊社ではAIに `dbt build` などの実行権限を与えていません。人間がビルドを実行し、その結果をAIに渡すことで、人間をループに入れています。

## 制御のハーネス
制御のハーネスは、TDD全体をオーケストレーションするために使います。
例えば、単にプロンプトで、以下のように指示したとしましょう。

```
stg_orders から fct_orders をTDDで実装してください
```
これだけでもAIはそれっぽく動いてくれますが、実務で回してみると次のような問題が起きがちです。

- テストが落ちたとき、YAMLの期待値や `not_null` の制約を緩めて無理やり PASS させてしまう
- 上流のYAMLを確認せず、曖昧な推測のままテストとSQLを同時に書いてしまう
- 実データで NULL が出たとき、人間に確認せず `COALESCE(amount, 0)` などで独断で埋めてしまう
- 単純なモデルにまで片っ端から Unit Test を書いてしまい、保守コストが膨れ上がる

こうしたAIのズル・独断・やりすぎを防ぐのが、制御のハーネスです。ルール定義と、それを強制する仕組み（hook や権限）で組みます。

例えば、ルール定義は以下のような設計です。

```markdown
## dbt 開発ルール
### TDDの進め方
1. SQLを書く前に、必ず上流モデルのYAMLを確認して仕様を言語化し、ユーザーと合意する
2. テストと実装は別のサブエージェントに依頼し、実装のサブエージェントはテストを書き換えない
3. 実データの検証で仕様外の異常（NULLや重複）が出た場合は、勝手に補完せずユーザーに方針を確認する
4. Unit Tests は複雑な条件分岐や重要ロジックに絞り、単純な変換モデルには書かない
```

2のサブエージェントは、親のAIから作業を任される別のAIです。テストを書く役と実装する役を分けておくと、実装の都合でテストが書き換えられるのを防げます。

ただし、ルール定義はプロンプトなので、AIが守らないこともあります。守られないと困るルールは、hook（AIがコマンドを実行する前後に差し込む処理）や権限のような、決定論的な仕組みで強制します。Claude Code なら、hooks や deny ルールが使えます。
弊社では、プロンプトで頼む前に、決定論的な仕組みで止められないかを先に考えるようにしています。先ほどの「AIに `dbt build` の実行権限を与えない」も、その1つです。

上記にくわえて、データモデリングの知識や、テストの書き方、レビューの観点などをコンテキストにあたえることで、さらに品質が担保できます。
例えば、Unit Tests と Data Tests を書く基準については以下のようになります。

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

また、こうした制御の仕組みはプロジェクトに依存しない横断的なハーネス基盤として整備しておくことも重要です。

弊社でも、個別のリポジトリごとにルールが属人化しないよう、開発組織全体で活用できる横断的なハーネスの仕組みづくりを進めています。

https://zenn.dev/finatext/articles/5f8e8dc8a4bc41


## まとめ

今までは、人間の暗黙知によって担保されていたコード品質、データ品質をいかにAIにコンテキストとして渡せるか？が重要になってきます。
dbtのテストは、品質を守る検証であると同時に、その仕様をAIに伝える手段にもなります。
最近の仕事も、SQLを速く書くことから、AIが自律的に動けるハーネスを設計することへ移ってきたと感じています。

今後も、ハーネスをつくる→コードをかかせる→ハーネスを修正するというPDCAを繰り返しながら、「AI-Readyなデータエンジニアリング」に取り組んでいきます！

## 参考

- [Unit testing in dbt for test-driven development](https://docs.getdbt.com/blog/announcing-unit-testing)
- [Unit tests - When to add a unit test to your model](https://docs.getdbt.com/docs/build/unit-tests#when-to-add-a-unit-test-to-your-model)
- [Test smarter not harder: Where should tests go in your pipeline?](https://docs.getdbt.com/blog/test-smarter-where-tests-should-go)
- [What data tests should I add to my project?](https://docs.getdbt.com/faqs/Tests/recommended-tests)
- [What's a Primary Key and Why Do We Test Them?](https://docs.getdbt.com/blog/primary-key-testing)
- [dbt-agent-skills](https://github.com/dbt-labs/dbt-agent-skills)
