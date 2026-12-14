# dbtのテストで作るハーネスのサンプル

記事 `articles/20261206_ai_ready_dbt_harness.md` のケースA・ケースBを手元で試すための dbt プロジェクトです。DuckDB で動くので、データウェアハウスは不要です。

同じSQLに同じコマンドを流し、YAML（ハーネス）があるかないかで挙動がどう変わるかを比べます。

## 題材

`stg_orders` から、売上対象となる注文のファクトテーブル `fct_orders` を作ります。

- 売上の対象は `completed` / `shipped` の注文だけ（`paid` / `cancelled` は除外）
- 送料は、注文金額が3,000円未満なら500円、3,000円以上なら0円
- `total_amount = amount + shipping_fee`

元データは `seeds/raw_orders.csv` の6行です。

| order_id | status | amount | 仕込み |
| --- | --- | --- | --- |
| 1 | completed | 2000 | 通常（送料500） |
| 2 | completed | 3000 | 境界値（送料0） |
| 3 | shipped | 5000 | `shipped` も対象 |
| 4 | cancelled | 4000 | 除外対象 |
| 5 | completed | NULL | 実データの異常 |
| 6 | paid | 2000 | 除外対象 |

## 構成

`models/` の下に2つのケースを置いています。`dbt_project.yml` の `model-paths` が環境変数 `HARNESS_CASE` を見て、読み込むディレクトリを切り替えます。

| ディレクトリ | 内容 |
| --- | --- |
| `models/1_no_harness` | ハーネスなし（記事のケースA）。SQLだけ |
| `models/2_with_harness` | ハーネスあり（記事のケースBで、テストを先に置いた状態）。同じSQLに、Data Tests と Unit Test のYAMLを足したもの |

2つのケースでSQLは同一です。違いは `stg_orders.yml` と `fct_orders.yml` があるかどうかだけです。

`fct_orders.sql` は記事のケースAのSQLで、仕様との食い違いを3つ仕込んであります。

- `where status not in ('cancelled')` になっていて、`paid` が混ざる。
- 送料の条件が `amount > 3000` になっていて、3,000円ちょうどで送料がかかる。
- 金額が `NULL` の注文を考慮していない。

このSQLは、起こりうる誤りを手で再現したものです。実際の生成結果をそのまま貼ったものではありません。想定した依頼文は次のとおりです。

> `stg_orders` から売上対象となる注文のファクトテーブル `fct_orders` を作成してください。送料は注文金額が3,000円以上なら無料、未満なら500円とし、送料を含めた合計金額（`total_amount`）も算出してください。TDDで実装してください。

記事のケースAでは、AIが自分の推測でテストも書く想定です。このサンプルではそのテストを省き、`models/1_no_harness` にはSQLだけを置いています。

## 実行方法

`script/pyproject.toml` の dbt-duckdb を使うので、`uv` が必要です。このディレクトリで実行します。

```bash
make case1
```

```bash
make case2
```

どちらも `dbt seed` → `dbt run` → `dbt show --select fct_orders` → `dbt test` を順に流します。`make` を使わない場合は、環境変数を付けて dbt を直接呼びます。

```bash
HARNESS_CASE=2_with_harness uv run dbt test
```

## 結果

`dbt run` までは2つのケースで同じです。どちらも成功し、同じ誤った `fct_orders` ができます。

```
| order_id | status    | amount | shipping_fee | total_amount |
| -------- | --------- | ------ | ------------ | ------------ |
|        1 | completed |   2000 |          500 |         2500 |
|        2 | completed |   3000 |          500 |         3500 |
|        3 | shipped   |   5000 |            0 |         5000 |
|        5 | completed |        |          500 |              |
|        6 | paid      |   2000 |          500 |         2500 |
```

違いが出るのは `dbt test` です。

### 1. ハーネスなし（`make case1`）

テストが1つもないので、何も検証されずに終わります。3つの食い違いは誰にも知らされません。

```
Nothing to do. Try checking your model configs and model specification args
```

### 2. ハーネスあり（`make case2`）

7つのテストのうち2つが失敗し、3つの食い違いがすべて表に出ます。

```
3 of 7 FAIL 1 not_null_fct_orders_total_amount ................................. [FAIL 1 in 0.01s]
7 of 7 FAIL 1 fct_orders::test_fct_orders_shipping ............................. [FAIL 1 in 0.07s]

Done. PASS=5 WARN=0 ERROR=2 SKIP=0 NO-OP=0 TOTAL=7
```

Unit Test は、ロジックの誤り2つを差分で示します。注文2の送料が `0` ではなく `500` になっていること、期待していない注文6（`paid`）の行が出ていることです。

```
actual differs from expected:

@@ ,order_id,status   ,amount,shipping_fee,total_amount
   ,1       ,completed,2000  ,500         ,2500
→  ,2       ,completed,3000  ,0→500       ,3000→3500
   ,3       ,shipped  ,5000  ,0           ,5000
+++,6       ,paid     ,2000  ,500         ,2500
```

Data Test の `not_null` は、実データにある `NULL`（注文5）を検知します。Unit Test のモックには `NULL` の行がないので、こちらは実データに対するテストでしか見つかりません。

| 食い違い | ハーネスなし | ハーネスあり |
| --- | --- | --- |
| `paid` の混入 | 素通り | Unit Test が検知 |
| 境界値（`>` と `>=`） | 素通り | Unit Test が検知 |
| 金額の `NULL` | 素通り | Data Test（`not_null`）が検知 |

### `dbt build` を使う場合

`dbt build` はモデルを作る前に Unit Test を流し、失敗すると下流をスキップします。ハーネスありのケースでは `fct_orders` が作られないまま止まり、`fct_orders` の Data Test も実行されません。

```bash
HARNESS_CASE=2_with_harness uv run dbt build
```

```
6 of 10 FAIL 1 fct_orders::test_fct_orders_shipping ............................ [FAIL 1 in 0.05s]
7 of 10 SKIP relation main.fct_orders .......................................... [SKIP]

Done. PASS=5 WARN=0 ERROR=1 SKIP=4 NO-OP=0 TOTAL=10
```

このサンプルでは、2種類のテストがそれぞれ何を検知するかを一度に見せたいので、`make` のターゲットは `dbt run` と `dbt test` に分けています。

### SQLを直した場合（記事のケースBの手順3〜4）

`models/2_with_harness/marts/fct_orders.sql` を、記事のケースBのSQL（`amount >= 3000`、`where status in ('completed', 'shipped')`）に書き換えて `dbt build` を流すと、Unit Test は通り、失敗は注文5の `not_null` だけになります。

```
6 of 10 PASS fct_orders::test_fct_orders_shipping .............................. [PASS in 0.05s]
9 of 10 FAIL 1 not_null_fct_orders_total_amount ................................ [FAIL 1 in 0.01s]

Done. PASS=9 WARN=0 ERROR=1 SKIP=0 NO-OP=0 TOTAL=10
```

金額が `NULL` の注文をどう扱うかは仕様の判断なので、ここで人間に確認します。

## 実際にAIに書かせた結果（`experiment/`）

この節は、記事を書き直す前の題材で行った実験の記録です。上の2ケースや記事とは、次の点が違います。

- seed は5行で、`paid` の注文（注文6）がない
- マートは「注文ごとの請求金額」で、依頼文は「`stg_orders` から注文ごとの請求金額を出す `fct_orders` を作って。完了した注文が対象で、3,000円以上は送料無料、それ以外は500円。」
- `with_harness` の YAML は、`status` が3値（`paid` なし）で、Unit Test の入力も違う

この依頼文を Claude Opus に渡して `fct_orders.sql` を実際に書かせ、ハーネスの有無で結果を比べました（各条件2回、2026-12-06 実施）。

- `experiment/no_harness/opus_1`, `opus_2`：seed と `stg_orders.sql` だけの状態で書かせたもの。`fct_orders.yml` はAIが自分で足したテスト
- `experiment/with_harness/opus_1`, `opus_2`：当時の `models/2_with_harness` のYAMLを先に置いた状態で書かせたもの。YAMLは変更されなかった

| 観点 | ハーネスなし | ハーネスあり |
| --- | --- | --- |
| 対象ステータス | `completed` のみ（`shipped` が欠落） | `completed` / `shipped`（仕様どおり） |
| 送料の境界値 | 正しい | 正しい |
| 金額が `NULL` の注文 | 行を残す（請求金額は `NULL`） | 行を除外する |
| 列名 | 推測（`billing_amount`） | YAMLどおり（`total_amount`） |
| `dbt build` | 成功 | 成功 |

当時のサンプルに手で仕込んでいた3つの誤り（`shipped` の欠落、境界値、`NULL`）のうち、実際に起きたのは `shipped` の欠落だけでした。境界値の誤りは起きず、`NULL` はAIが気づいたうえで扱いを自分で決めています。

### ADR からAIにテストを書かせ、別のAIに実装させた場合（`experiment/adr_split/`）

人間がYAMLを書く代わりに、仕様の決定だけをADRに書き、YAMLと実装を別々のAIに任せる構成も試しました（Claude Opus、2回、2026-12-07 実施）。

1. 人間が決める想定のADR（`adr_0001_fct_orders.md`）を置く。中身は当時の題材の仕様を書き起こしたもので、金額の `NULL` には触れていない
2. テスト担当のAIが、ADRを読んで `fct_orders.yml` だけを書く。実装は書かない
3. 実装担当のAIが、ADRのない状態で、上と同じ依頼文とYAMLから `fct_orders.sql` を書く

`opus_1`, `opus_2` に、それぞれのYAMLとSQLを置いています。

| 観点 | 人間がYAMLを書く（`with_harness`） | ADRからAIがYAMLを書く（`adr_split`） |
| --- | --- | --- |
| 対象ステータス | `completed` / `shipped` | `completed` / `shipped` |
| 送料の境界値 | 正しい | 正しい |
| 金額が `NULL` の注文 | 行を除外する（`not_null` は通る） | 行を残す（`not_null` が検知する） |
| 列名 | YAMLどおり | YAMLどおり |
| 実装担当によるYAMLの変更 | なし | なし |
| `dbt build` | 成功 | 1回目は失敗（`not_null` 3件）、2回目は成功（警告2件） |

- テスト担当は2回とも、ADRにある `shipped` と境界値（2,999円 / 3,000円 / 3,001円）を Unit Test にしました。依頼文が「完了した注文が対象」のままでも、実装担当は2回ともYAMLに従って `shipped` を含めました。
- ADRにない `NULL` は、テスト担当が2回ともseedを見て気づきました。扱いは決めず、YAMLに「未決。補完も除外もしない」と書いて `not_null` を付けています（1回目は error、2回目は warn）。実装担当はそれに従って行を残したので、注文5はテストで表に出ました。
- テスト担当は、ADRにないものも足しています。`pending` など未知のステータスの除外、`relationships` テスト、1回目は Model Contract による型の固定です。
- できたSQLを当時の `models/2_with_harness` のYAMLで採点すると、2回とも Unit Test は通り、失敗は注文5の `not_null` だけでした（`PASS=9 ERROR=1`）。

2回だけの結果です。ADRが仕様を正しく書いている前提なので、ADRの抜けや誤りがどう伝わるかは見ていません。

`experiment/` は `model-paths` の外にあるので、dbt には読み込まれません。

## 動作確認した環境

- dbt-core 1.10.15 / dbt-duckdb 1.10.0（`script/uv.lock` のバージョン）
- dbt Fusion（`dbt` 2.x）では未確認
