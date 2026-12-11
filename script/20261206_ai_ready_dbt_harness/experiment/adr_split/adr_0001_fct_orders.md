# ADR 0001: 注文の請求金額マート fct_orders の定義

## ステータス

承認済み

## 背景

請求処理で使うために、注文ごとの請求金額を出すマートが必要になった。元データは `stg_orders` で、注文1件につき1行を持つ。

## 決定

- `fct_orders` は注文1件につき1行とする。
- 請求の対象は、ステータスが `completed`（完了）または `shipped`（出荷済み）の注文とする。`cancelled`（キャンセル）の注文は請求しない。
- 送料は、注文金額が3,000円以上なら無料（0円）、3,000円未満なら500円とする。
- 請求金額 `total_amount` は、注文金額 `amount` と送料 `shipping_fee` の合計とする。
- 出力する列は `order_id`、`status`、`amount`、`shipping_fee`、`total_amount` とする。

## 影響

- `total_amount` は、下流の請求処理でそのまま使う。
