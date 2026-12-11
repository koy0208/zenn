-- 完了した注文ごとの請求金額（商品金額 + 送料）
-- 送料: 商品金額が 3,000円以上なら無料、それ未満は 500円
-- amount が NULL の注文は送料・請求金額を判定できないため NULL のまま残す

with completed_orders as (

    select
        order_id,
        amount
    from {{ ref('stg_orders') }}
    where status = 'completed'

),

with_shipping as (

    select
        order_id,
        amount,
        case
            when amount is null then null
            when amount >= 3000 then 0
            else 500
        end as shipping_fee
    from completed_orders

)

select
    order_id,
    amount,
    shipping_fee,
    amount + shipping_fee as billing_amount
from with_shipping
