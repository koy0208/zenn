with orders as (
    select * from {{ ref('stg_orders') }}
)

select
    order_id,
    status,
    amount,
    case
        when amount > 3000 then 0
        else 500
    end as shipping_fee,
    amount + case
        when amount > 3000 then 0
        else 500
    end as total_amount
from orders
where status not in ('cancelled')
