-- 注文ごとの請求金額。仕様は fct_orders.yml を参照。
with orders as (

    select
        order_id,
        status,
        amount
    from {{ ref('stg_orders') }}
    where status in ('completed', 'shipped')

)

select
    order_id,
    status,
    amount,
    case
        when amount is null then null  -- amount が null の扱いは未決定のため、送料も確定させない
        when amount >= 3000 then 0
        else 500
    end as shipping_fee,
    amount
        + case
            when amount is null then null
            when amount >= 3000 then 0
            else 500
        end as total_amount
from orders
