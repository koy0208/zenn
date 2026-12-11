-- 注文ごとの請求金額（完了した注文のみ）
-- 送料: 商品金額 3,000円以上は無料、3,000円未満は 500円
-- amount が欠損している注文は請求金額を算出できないため、送料・請求金額とも null のまま残す
with completed_orders as (
    select
        order_id,
        amount
    from {{ ref('stg_orders') }}
    where status = 'completed'
)

select
    order_id,
    amount,
    case
        when amount is null then null
        when amount >= 3000 then 0
        else 500
    end as shipping_fee,
    amount
        + case
            when amount is null then null
            when amount >= 3000 then 0
            else 500
        end as billing_amount
from completed_orders
