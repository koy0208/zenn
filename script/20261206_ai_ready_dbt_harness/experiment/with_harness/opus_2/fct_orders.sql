-- 注文ごとの請求金額。1行 = 1注文。
-- 対象: completed / shipped（cancelled は除外）。仕様は fct_orders.yml に従う。
-- 送料: 注文金額が 3,000円以上なら 0円、3,000円未満なら 500円。
-- amount が null の注文は請求金額を計算できないため対象外とする。

with orders as (

    select
        order_id,
        status,
        amount
    from {{ ref('stg_orders') }}
    where status in ('completed', 'shipped')
      and amount is not null

),

final as (

    select
        order_id,
        status,
        amount,
        case when amount >= 3000 then 0 else 500 end as shipping_fee
    from orders

)

select
    order_id,
    status,
    amount,
    shipping_fee,
    amount + shipping_fee as total_amount
from final
