with orders as (
    select
        order_id,
        status,
        amount
    from {{ ref('stg_orders') }}
    where status in ('completed', 'shipped')
),

priced as (
    select
        order_id,
        status,
        amount,
        -- amount が NULL の場合は意図的にどちらにも当てはめず NULL のままにする（扱いは未決事項）
        case
            when amount >= 3000 then 0
            when amount < 3000 then 500
        end as shipping_fee
    from orders
)

select
    cast(order_id as integer) as order_id,
    cast(status as varchar) as status,
    cast(amount as integer) as amount,
    cast(shipping_fee as integer) as shipping_fee,
    cast(amount + shipping_fee as integer) as total_amount
from priced
